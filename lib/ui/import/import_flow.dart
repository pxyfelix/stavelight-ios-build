import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/import/import_types.dart';
import '../../core/import/midi_parser.dart';
import '../../core/import/musicxml_parser.dart';
import '../../core/import/track_selection.dart';
import '../../core/model/score.dart';
import '../../data/import_archive.dart';
import '../../services/pdf_raster.dart';
import 'omr_run_screen.dart';
import 'page_editor_screen.dart';
import 'isolate_jobs.dart';
import 'track_select_screen.dart';

enum _Source { file, camera, photos }

/// Entry point for importing. Returns the new (or replaced) piece id(s), or null if cancelled/failed.
Future<List<String>?> startImport(BuildContext context, {String? replacePieceId}) async {
  final source = await showModalBottomSheet<_Source>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text(replacePieceId == null ? '导入乐谱' : '用新文件替换', style: Theme.of(c).textTheme.titleMedium),
          subtitle: const Text('支持多选、ZIP 曲包、PDF、图片、MusicXML（.musicxml、.xml、.mxl）和 MIDI（.mid）'),
        ),
        ListTile(leading: const Icon(Icons.folder_open), title: const Text('选择文件'), onTap: () => Navigator.pop(c, _Source.file)),
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('拍摄乐谱页面'),
          subtitle: const Text('使用相机拍摄；可以添加多页'),
          onTap: () => Navigator.pop(c, _Source.camera),
        ),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('选择照片'), onTap: () => Navigator.pop(c, _Source.photos)),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (source == null || !context.mounted) return null;

  List<(String, Uint8List)> files;
  try {
    if (source == _Source.camera) {
      files = await _capturePages(context);
    } else {
      files = source == _Source.file ? await _pickFiles() : await _pickPhotos();
    }
  } on PlatformException catch (e) {
    if (context.mounted) await _permissionOrError(context, e);
    return null;
  }
  if (files.isEmpty || !context.mounted) return null;
  // ignore: use_build_context_synchronously
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  try {
    files = expandImportBundle(files);
  } on ImportException catch (e) {
    await _showRootError(rootContext, '无法导入压缩包', e.message);
    return null;
  }
  // ignore: use_build_context_synchronously
  final imported = await importFiles(rootContext, files, replacePieceId: replacePieceId);
  if (imported != null && imported.length > 1) {
    final completer = Completer<void>();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (completer.isCompleted) return;
      showDialog<void>(
        context: rootContext,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline),
          title: Text('已导入 ${imported.length} 首曲目'),
          content: const Text('所有文件均已加入曲库。'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('确定'))],
        ),
      ).then((_) => completer.complete());
    });
    await completer.future;
  }
  return imported;
}

Future<List<(String, Uint8List)>> _pickFiles() async {
  // FileType.any: extension filters grey out .mid/.mxl in some Android pickers. Content is sniffed instead.
  final picked = await FilePicker.pickFiles(type: FileType.any);
  return [for (final f in picked) (f.name, await f.readAsBytes())];
}

Future<List<(String, Uint8List)>> _pickPhotos() async {
  final picked = await ImagePicker().pickMultiImage(imageQuality: 95);
  return [for (final x in picked) (x.name, await x.readAsBytes())];
}

Future<List<(String, Uint8List)>> _capturePages(BuildContext context) async {
  final out = <(String, Uint8List)>[];
  final picker = ImagePicker();
  while (true) {
    final x = await picker.pickImage(source: ImageSource.camera, imageQuality: 95);
    if (x == null) break;
    out.add(('page_${out.length + 1}.jpg', await x.readAsBytes()));
    if (!context.mounted) break;
    final more = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('已拍摄第 ${out.length} 页'),
        content: const Text('提示：将手机与页面保持平行，在光线充足、整页入镜的情况下拍摄。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('完成')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('再拍一页')),
        ],
      ),
    );
    if (more != true) break;
  }
  return out;
}

Future<void> _permissionOrError(BuildContext context, PlatformException e) async {
  final denied = e.code.contains('access_denied') || e.code.contains('permission');
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(denied ? '相机或照片访问权限已关闭' : '无法打开选择器'),
      content: Text(denied
          ? 'Stavelight 只会在你拍摄页面时使用相机。你可以在系统设置中允许访问，也可以改为导入 PDF 或图片文件。'
          : '出了点问题（${e.message ?? e.code}）。你可以重试，或改为选择文件。'),
      actions: [
        if (denied) TextButton(onPressed: () => openAppSettings(), child: const Text('打开系统设置')),
        FilledButton(onPressed: () => Navigator.pop(c), child: const Text('确定')),
      ],
    ),
  );
}

String _titleFrom(String fileName) {
  final base = fileName.split('/').last;
  final dot = base.lastIndexOf('.');
  final t = (dot > 0 ? base.substring(0, dot) : base).replaceAll(RegExp(r'[_]+'), ' ').trim();
  return t.isEmpty ? '未命名' : t;
}

/// Runs [work] behind a modal progress indicator.
Future<T> withProgress<T>(BuildContext context, String message, Future<T> Function() work) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [const CircularProgressIndicator(), const SizedBox(width: 20), Expanded(child: Text(message))]),
      ),
    ),
  );
  try {
    return await work();
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

Future<void> showImportError(BuildContext context, String title, String message) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.error_outline),
        title: Text(title),
        content: Text(message),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('确定'))],
      ),
    );

/// Import already-read files. Digital formats are parsed; PDFs/images go through page editing and OMR.
Future<List<String>?> importFiles(BuildContext context, List<(String, Uint8List)> files, {String? replacePieceId}) async {
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  if (replacePieceId != null && files.length > 1) {
    await _showRootError(rootContext, '一次只能替换一个文件', '替换曲目时请只选择一个文件。');
    return null;
  }
  final formats = [for (final f in files) sniffFormat(f.$2, fileName: f.$1)];
  if (formats.contains(ImportFormat.unknown)) {
    final bad = files[formats.indexOf(ImportFormat.unknown)].$1;
    await _showRootError(rootContext, '不支持的文件',
        '“$bad”不是 Stavelight 能读取的格式。支持：PDF、JPG/PNG 图片、MusicXML（.musicxml、.xml、.mxl）、MIDI（.mid）和 ZIP 曲包。');
    return null;
  }
  try {
    if (replacePieceId != null) {
      final f = files.single;
      final fmt = formats.single;
      // ignore: use_build_context_synchronously
      final id = fmt == ImportFormat.midi || fmt == ImportFormat.musicxml || fmt == ImportFormat.mxl
          // ignore: use_build_context_synchronously
          ? await _importDigital(context, f, fmt, replacePieceId)
          // ignore: use_build_context_synchronously
          : await _importScan(context, files, formats, replacePieceId);
      return id == null ? null : [id];
    }
    return await _importMulti(context, files, formats);
  } on ImportException catch (e) {
    await _showRootError(rootContext, '导入失败', e.message);
    return null;
  }
}

Future<void> _showRootError(BuildContext context, String title, String message) async {
  final completer = Completer<void>();
  SchedulerBinding.instance.addPostFrameCallback((_) {
    if (completer.isCompleted) return;
    // ignore: use_build_context_synchronously
    showImportError(context, title, message).then((_) => completer.complete());
  });
  await completer.future;
}

Future<List<String>?> _importMulti(BuildContext context, List<(String, Uint8List)> files, List<ImportFormat> formats) async {
  if (files.length == 1) {
    final f = files.single;
    final fmt = formats.single;
    // ignore: use_build_context_synchronously
    final id = fmt == ImportFormat.midi || fmt == ImportFormat.musicxml || fmt == ImportFormat.mxl
        // ignore: use_build_context_synchronously
        ? await _importDigital(context, f, fmt, null)
        // ignore: use_build_context_synchronously
        : await _importScan(context, files, formats, null);
    return id == null ? null : [id];
  }

  final ids = <String>[];
  final errors = <String>[];
  final groups = <List<int>>[];
  for (var i = 0; i < files.length; i++) {
    final fmt = formats[i];
    if (fmt == ImportFormat.midi || fmt == ImportFormat.musicxml || fmt == ImportFormat.mxl) {
      groups.add([i]);
    } else if (groups.isEmpty || !_isScanFormat(formats[groups.last.first]) || groups.last.length > 1) {
      groups.add([i]);
    } else {
      groups.last.add(i);
    }
  }

  for (final group in groups) {
    if (!context.mounted) return ids.isEmpty ? null : ids;
    final groupFiles = [for (final i in group) files[i]];
    final groupFormats = [for (final i in group) formats[i]];
    try {
      if (_isScanFormat(groupFormats.first)) {
        final id = await _importScan(context, groupFiles, groupFormats, null);
        if (id != null) ids.add(id);
      } else {
        final id = await _importDigital(context, groupFiles.single, groupFormats.single, null);
        if (id != null) ids.add(id);
      }
    } on ImportException catch (e) {
      errors.add('“${groupFiles.first.$1}”：${e.message}');
    }
  }

  if (!context.mounted) return ids.isEmpty ? null : ids;
  if (errors.isNotEmpty) {
    final message = errors.length == 1 ? errors.first : '${errors.length} 个文件导入失败：\n${errors.take(5).join('\n')}';
    await _showRootError(context, '部分文件导入失败', message);
  }
  return ids.isEmpty ? null : ids;
}

bool _isScanFormat(ImportFormat format) => format == ImportFormat.pdf || format == ImportFormat.image;

Future<String?> _importDigital(BuildContext context, (String, Uint8List) file, ImportFormat format, String? replaceId) async {
  final title = _titleFrom(file.$1);
  Score score;
  try {
    score = switch (format) {
      ImportFormat.midi => parseMidi(file.$2, title: title),
      ImportFormat.mxl => parseMxl(file.$2, fallbackTitle: title),
      _ => parseMusicXml(utf8.decode(file.$2, allowMalformed: true).replaceFirst('\uFEFF', ''), fallbackTitle: title),
    };
  } on ImportException {
    rethrow;
  } catch (e) {
    throw ImportException('无法读取这个文件。它可能已损坏，或使用了 Stavelight 暂不支持的功能。', '$e');
  }

  final needsChoice = score.tracks.length > 1 || score.notes.any((n) => n.hand == Hand.unassigned);
  if (needsChoice) {
    if (!context.mounted) return null;
    final result = await Navigator.of(context).push<(List<TrackInfo>, int)>(
      MaterialPageRoute(builder: (_) => TrackSelectScreen(score: score)),
    );
    if (result == null) return null;
    score = applyTrackSelection(score, result.$1, split: result.$2);
  }
  if (!context.mounted) return null;
  final app = context.read<AppState>();
  final repo = app.library;
  String id;
  if (replaceId != null) {
    await repo.replace(replaceId, originals: [file], format: format, score: score);
    id = replaceId;
  } else {
    id = (await repo.addPiece(originals: [file], format: format, score: score)).id;
  }
  app.libraryChanged();
  return id;
}

Future<List<img.Image>> _decodeAll(List<(String, Uint8List)> files, List<ImportFormat> formats) async {
  final pages = <img.Image>[];
  for (var i = 0; i < files.length; i++) {
    if (formats[i] == ImportFormat.pdf) {
      pages.addAll(await PdfRaster.render(files[i].$2));
    } else {
      final decoded = await decodeImageBytes(files[i].$2);
      if (decoded == null) {
        throw ImportException('“${files[i].$1}”无法解码。HEIC 照片可能需要先导出为 JPEG。');
      }
      pages.add(decoded);
    }
  }
  return pages;
}

Future<String?> _importScan(BuildContext context, List<(String, Uint8List)> files, List<ImportFormat> formats, String? replaceId) async {
  final pages = await withProgress(context, '正在准备页面…', () => _decodeAll(files, formats));
  if (!context.mounted) return null;
  return _scanPipeline(context, pages, originals: files, format: formats.contains(ImportFormat.pdf) ? ImportFormat.pdf : ImportFormat.image,
      title: _titleFrom(files.first.$1), replaceId: replaceId);
}

Future<String?> _scanPipeline(
  BuildContext context,
  List<img.Image> pages, {
  required List<(String, Uint8List)> originals,
  required ImportFormat format,
  required String title,
  String? replaceId,
}) async {
  var working = pages;
  while (true) {
    if (!context.mounted) return null;
    final edited = await Navigator.of(context).push<List<img.Image>>(
      MaterialPageRoute(builder: (_) => PageEditorScreen(pages: working)),
    );
    if (edited == null || edited.isEmpty || !context.mounted) return null;
    working = edited;
    final outcome = await Navigator.of(context).push<OmrOutcome>(
      MaterialPageRoute(builder: (_) => OmrRunScreen(pages: working, title: title)),
    );
    if (outcome == null || !context.mounted) return null;
    if (outcome.editPages) continue;
    final score = outcome.score!;
    final pngs = await withProgress(context, '正在保存…', () => encodePagePngs(working));
    if (!context.mounted) return null;
    final app = context.read<AppState>();
    String id;
    if (replaceId != null) {
      await app.library.replace(replaceId, originals: originals, format: format, score: score, processedPages: pngs);
      id = replaceId;
    } else {
      id = (await app.library.addPiece(originals: originals, format: format, score: score, processedPages: pngs)).id;
    }
    app.libraryChanged();
    return id;
  }
}

/// Re-run page editing and recognition from the stored original file(s).
Future<String?> reprocessPiece(BuildContext context, String pieceId) async {
  final repo = context.read<AppState>().library;
  final piece = repo.byId(pieceId);
  if (piece == null) return null;
  final originals = await repo.readOriginals(pieceId);
  if (originals.isEmpty || !context.mounted) return null;
  final formats = [for (final o in originals) sniffFormat(o.$2, fileName: o.$1)];
  try {
    final pages = await withProgress(context, '正在准备页面…', () => _decodeAll(originals, formats));
    if (!context.mounted) return null;
    return _scanPipeline(context, pages, originals: originals, format: piece.format, title: piece.title, replaceId: pieceId);
  } on ImportException catch (e) {
    if (context.mounted) await showImportError(context, '重新处理失败', e.message);
    return null;
  }
}

/// An empty score for manual entry when recognition can't be trusted.
Score emptyScore(String title, OmrSettings s, {int measures = 8}) {
  final len = s.time.measureTicks(kPpq);
  return Score(
    title: title,
    origin: ScoreOrigin.manual,
    review: ReviewState.recognized,
    tempos: [TempoEvent(0, s.bpm)],
    measures: [
      for (var i = 0; i < measures; i++)
        Measure(index: i, startTick: i * len, lengthTicks: len, number: '${i + 1}', time: s.time, key: s.key),
    ],
    issues: [ScoreIssue('手动录入音符：选择一个小节并点击“添加音符”。', severity: 'info')],
  );
}
