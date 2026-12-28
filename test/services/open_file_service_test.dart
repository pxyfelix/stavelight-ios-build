import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stavelight/services/open_file_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var serial = 0;
  MethodChannel newChannel() => MethodChannel('test/open_file_${serial++}');

  test('init reads initial files and takePending drains them', () async {
    final channel = newChannel();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'ready');
      return [
        {
          'name': 'twinkle.mid',
          'bytes': Uint8List.fromList([0x4D, 0x54, 0x68, 0x64]),
        },
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await service.init();

    final initial = service.takePending();
    expect(initial, hasLength(1));
    expect(initial.single.name, 'twinkle.mid');
    expect(initial.single.bytes, [0x4D, 0x54, 0x68, 0x64]);
    expect(initial.single.error, isNull);
    expect(service.takePending(), isEmpty);
  });

  test('decodes both byte arrays and file errors', () async {
    final channel = newChannel();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => [
          {'name': 'list.mid', 'bytes': [1, 2, 3]},
          {'name': 'huge.mid', 'error': '文件超过 64 MB'},
        ]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await service.init();
    final files = service.takePending();

    expect(files, hasLength(2));
    expect(files[0].bytes, isA<Uint8List>());
    expect(files[0].bytes, [1, 2, 3]);
    expect(files[1].bytes, isNull);
    expect(files[1].error, contains('64 MB'));
  });

  test('native openFiles notifications enqueue and notify listeners', () async {
    final channel = newChannel();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => const []);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await service.init();
    final received = Completer<List<OpenedFile>>();
    final subscription = service.incoming.listen((files) {
      if (!received.isCompleted) received.complete(files);
    });
    addTearDown(subscription.cancel);

    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('openFiles', [
          {
            'name': 'from-wechat.mid',
            'bytes': Uint8List.fromList([7, 8, 9]),
          },
        ]),
      ),
      (_) {},
    );

    final files = await received.future.timeout(const Duration(seconds: 1));
    expect(files.single.name, 'from-wechat.mid');
    expect(files.single.bytes, [7, 8, 9]);
    expect(service.takePending().single.name, 'from-wechat.mid');
  });

  test('init tolerates platforms without the native open-file channel', () async {
    final channel = newChannel();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await expectLater(service.init(), completes);
    expect(service.takePending(), isEmpty);
  });
}
