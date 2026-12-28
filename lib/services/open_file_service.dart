import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class OpenedFile {
  final String name;
  final Uint8List? bytes;
  final String? error;

  const OpenedFile({required this.name, this.bytes, this.error});
}

/// Receives files that Android sends to Stavelight via "Open with" or "Share".
class OpenFileService {
  static const MethodChannel defaultChannel = MethodChannel('app.stavelight/open_file');
  static final OpenFileService instance = OpenFileService();

  final MethodChannel _channel;
  final StreamController<List<OpenedFile>> _incoming = StreamController<List<OpenedFile>>.broadcast();
  final List<OpenedFile> _pending = [];
  bool _initialized = false;

  OpenFileService({MethodChannel? channel}) : _channel = channel ?? defaultChannel;

  Stream<List<OpenedFile>> get incoming => _incoming.stream;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleCall);
    try {
      final initial = await _channel.invokeMethod<dynamic>('ready');
      _enqueue(_decode(initial));
    } on MissingPluginException {
      _channel.setMethodCallHandler(null);
    } on PlatformException catch (e) {
      debugPrint('OpenFileService ready failed: ${e.message}');
    }
  }

  Future<dynamic> _handleCall(MethodCall call) async {
    if (call.method == 'openFiles') {
      _enqueue(_decode(call.arguments));
    }
    return null;
  }

  List<OpenedFile> _decode(dynamic raw) {
    if (raw is! List) return const [];
    final files = <OpenedFile>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = item.cast<Object?, Object?>();
      final name = (map['name'] as String?)?.trim();
      final error = map['error'] as String?;
      final rawBytes = map['bytes'];
      Uint8List? bytes;
      if (rawBytes is Uint8List) {
        bytes = rawBytes;
      } else if (rawBytes is List) {
        try {
          bytes = Uint8List.fromList(rawBytes.cast<int>());
        } catch (_) {
          bytes = null;
        }
      }
      final fileName = name == null || name.isEmpty ? '未命名文件' : name;
      files.add(OpenedFile(
        name: fileName,
        bytes: bytes,
        error: error ?? (bytes == null ? '无法读取文件内容。' : null),
      ));
    }
    return files;
  }

  void _enqueue(List<OpenedFile> files) {
    if (files.isEmpty) return;
    _pending.addAll(files);
    _incoming.add(List.unmodifiable(files));
  }

  List<OpenedFile> takePending() {
    final out = List<OpenedFile>.unmodifiable(_pending);
    _pending.clear();
    return out;
  }
}
