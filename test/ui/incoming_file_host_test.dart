import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/core/import/import_types.dart';
import 'package:stavelight/services/open_file_service.dart';
import 'package:stavelight/ui/import/incoming_file_host.dart';
import 'package:stavelight/ui/import/track_select_screen.dart';
import 'package:stavelight/ui/review/review_screen.dart';
import 'package:stavelight/ui/theme.dart';

const _twoStaffXml = '''<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <work><work-title>外部琴谱</work-title></work>
  <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
  <part id="P1"><measure number="1">
    <attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time><staves>2</staves>
      <clef><sign>G</sign><line>2</line></clef><clef number="2"><sign>F</sign><line>4</line></clef>
    </attributes>
    <note><pitch><step>C</step><octave>5</octave></pitch><duration>4</duration><voice>1</voice><type>whole</type><staff>1</staff></note>
    <backup><duration>4</duration></backup>
    <note><pitch><step>C</step><octave>3</octave></pitch><duration>4</duration><voice>2</voice><type>whole</type><staff>2</staff></note>
  </measure></part>
</score-partwise>''';

Uint8List _singleTrackMidi() {
  final events = <int>[
    0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,
    0x00, 0x90, 60, 90,
    0x83, 0x60, 0x80, 60, 0,
    0x00, 0xFF, 0x2F, 0x00,
  ];
  return Uint8List.fromList([
    ...'MThd'.codeUnits, 0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0,
    ...'MTrk'.codeUnits, 0, 0, (events.length >> 8) & 0xFF, events.length & 0xFF,
    ...events,
  ]);
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 120 && !condition(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

Future<AppState> _createState(WidgetTester tester, Directory dir) async {
  return (await tester.runAsync(() async {
    final state = await AppState.create(dir);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return state;
  }))!;
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sl_incoming_host');
  });

  tearDown(() async {
    for (var i = 0; i < 20 && dir.existsSync(); i++) {
      try {
        await dir.delete(recursive: true);
        break;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  testWidgets('auto imports a MusicXML opened from another app', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final channel = const MethodChannel('test/incoming_xml');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return [
          {'name': '外部琴谱.musicxml', 'bytes': Uint8List.fromList(utf8.encode(_twoStaffXml))},
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await tester.runAsync(service.init);
    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: IncomingFileHost(
            service: service,
            child: const Scaffold(body: Center(child: Text('曲库首页'))),
          ),
        ),
      ),
    );

    await _waitFor(tester, () => state.library.pieces.isNotEmpty);
    expect(state.library.pieces, hasLength(1));
    expect(state.library.pieces.single.title, '外部琴谱');
    expect(state.library.pieces.single.format, ImportFormat.musicxml);

    await _waitFor(tester, () => find.byType(ReviewScreen).evaluate().isNotEmpty);
    expect(find.byType(ReviewScreen), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('a MIDI opened externally enters the normal MIDI import flow', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final channel = const MethodChannel('test/incoming_midi');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return [
          {'name': '微信发来的.mid', 'bytes': _singleTrackMidi()},
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await tester.runAsync(service.init);
    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: IncomingFileHost(
            service: service,
            child: const Scaffold(body: Text('曲库首页')),
          ),
        ),
      ),
    );

    await _waitFor(tester, () => find.byType(TrackSelectScreen).evaluate().isNotEmpty);
    expect(find.byType(TrackSelectScreen), findsOneWidget);
    await tester.tap(find.text('继续'));
    await tester.pump();

    await _waitFor(tester, () => state.library.pieces.isNotEmpty);
    expect(state.library.pieces, hasLength(1));
    expect(state.library.pieces.single.format, ImportFormat.midi);
    await _waitFor(tester, () => find.byType(ReviewScreen).evaluate().isNotEmpty);
    expect(find.byType(ReviewScreen), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('a damaged external file shows an import error', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final channel = const MethodChannel('test/incoming_bad');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return [
          {'name': 'broken.mid', 'bytes': [1, 2, 3]},
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = OpenFileService(channel: channel);
    await tester.runAsync(service.init);
    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: IncomingFileHost(
            service: service,
            child: const Scaffold(body: Text('曲库首页')),
          ),
        ),
      ),
    );

    await _waitFor(tester, () => find.text('导入失败').evaluate().isNotEmpty);
    expect(find.text('导入失败'), findsOneWidget);
    expect(state.library.pieces, isEmpty);

    await tester.tap(find.text('确定'));
    await tester.pump();
    await _dispose(tester);
  });
}
