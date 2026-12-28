import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/import/import_types.dart';
import '../../data/import_archive.dart';
import '../../services/open_file_service.dart';
import '../practice/practice_launcher.dart';
import '../review/review_screen.dart';
import 'import_flow.dart';

/// Watches for files opened from other apps and sends them through the normal import flow.
class IncomingFileHost extends StatefulWidget {
  final Widget child;
  final OpenFileService? service;

  const IncomingFileHost({super.key, required this.child, this.service});

  @override
  State<IncomingFileHost> createState() => _IncomingFileHostState();
}

class _IncomingFileHostState extends State<IncomingFileHost> {
  late final OpenFileService _service;
  StreamSubscription<List<OpenedFile>>? _subscription;
  bool _scheduled = false;
  bool _draining = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? OpenFileService.instance;
    _subscription = _service.incoming.listen((_) => _scheduleDrain());
    _scheduleDrain();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _scheduleDrain() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    if (_draining || !mounted) return;
    _draining = true;
    try {
      while (mounted) {
        final batch = _service.takePending();
        if (batch.isEmpty) break;
        await _handle(batch);
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _handle(List<OpenedFile> files) async {
    if (!mounted) return;
    final input = <(String, Uint8List)>[];
    final errors = <String>[];
    for (final file in files) {
      final bytes = file.bytes;
      if (file.error != null || bytes == null) {
        errors.add('“${file.name}”：${file.error ?? '无法读取文件内容。'}');
      } else {
        input.add((file.name, bytes));
      }
    }

    if (errors.isNotEmpty) {
      if (!mounted) return;
      await showImportError(
        Navigator.of(context, rootNavigator: true).context,
        '无法打开文件',
        errors.join('\n'),
      );
    }
    if (input.isEmpty || !mounted) return;

    List<(String, Uint8List)> expanded;
    try {
      expanded = expandImportBundle(input);
    } on ImportException catch (e) {
      if (!mounted) return;
      await showImportError(Navigator.of(context, rootNavigator: true).context, '无法导入压缩包', e.message);
      return;
    }

    if (!mounted) return;
    final ids = await importFiles(Navigator.of(context, rootNavigator: true).context, expanded);
    if (!mounted || ids == null || ids.isEmpty) return;
    context.read<AppState>().libraryChanged();

    if (ids.length == 1) {
      await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
        builder: (c) => ReviewScreen(pieceId: ids.single, onPractice: () => launchPractice(c, ids.single)),
      ));
    } else {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline),
          title: Text('已自动导入 ${ids.length} 首曲目'),
          content: const Text('所有文件均已加入曲库。'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('确定'))],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
