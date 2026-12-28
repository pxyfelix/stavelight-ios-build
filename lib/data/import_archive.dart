import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../core/import/import_types.dart';

const _maxEntryBytes = 16 * 1024 * 1024;
const _maxEntries = 200;

/// Expands ZIP bundles and single-song .mxl files into individual import entries.
/// A .zip/.mxl with META-INF/container.xml pointing to a single score is kept as one .mxl;
/// otherwise all supported score/image/PDF entries are returned as separate pieces.
List<(String name, Uint8List bytes)> expandImportBundle(List<(String, Uint8List)> files) {
  final out = <(String, Uint8List)>[];
  for (final file in files) {
    final format = sniffFormat(file.$2, fileName: file.$1);
    if (format == ImportFormat.rar) {
      throw ImportException('暂不支持直接解压 RAR 文件，请先用压缩软件转换为 ZIP，再导入。');
    }
    if (format == ImportFormat.sevenZip) {
      throw ImportException('暂不支持直接解压 7z 文件，请先转换为 ZIP。');
    }
    if (format != ImportFormat.mxl) {
      out.add(file);
      continue;
    }
    final lower = file.$1.toLowerCase();
    if (lower.endsWith('.mxl')) {
      out.add(file);
      continue;
    }
    final expanded = _expandZip(file);
    if (expanded.isEmpty) {
      throw ImportException('压缩包“${file.$1}”里找不到可导入的乐谱文件。');
    }
    out.addAll(expanded);
  }
  return out;
}

List<(String, Uint8List)> _expandZip((String, Uint8List) file) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(file.$2, throwOnError: true);
  } on ArchivePasswordException {
    throw ImportException('压缩包“${file.$1}”有密码保护，请先解密后再导入。');
  } on ArchiveUnsupportedException {
    throw ImportException('压缩包“${file.$1}”使用了不支持的加密或压缩方式，请先重新保存为普通 ZIP。');
  } on ArchiveException catch (e) {
    throw ImportException('无法打开压缩包“${file.$1}”，文件可能已损坏。', '$e');
  }

  final entries = <(String, Uint8List)>[];
  for (final entry in archive.files) {
    if (!entry.isFile || entry.size > _maxEntryBytes) continue;
    final name = entry.name.replaceAll('\\', '/').split('/').last;
    if (name.isEmpty || name.startsWith('.') || name.startsWith('._') || name.contains('/')) continue;
    final ext = name.toLowerCase().split('.').last;
    if (!const {'mid', 'midi', 'musicxml', 'xml', 'mxl', 'pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic', 'gif', 'bmp', 'tif', 'tiff'}.contains(ext)) {
      continue;
    }
    if (entries.length >= _maxEntries) {
      throw ImportException('压缩包“${file.$1}”里乐谱太多，一次最多导入 $_maxEntries 个文件。');
    }
    final bytes = entry.readBytes();
    if (bytes == null) continue;
    entries.add((name, Uint8List.fromList(bytes)));
  }
  return entries;
}
