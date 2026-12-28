import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/core/import/import_types.dart';
import 'package:stavelight/core/model/piece.dart';
import 'package:stavelight/core/model/pitch.dart';
import 'package:stavelight/core/model/score.dart';
import 'package:stavelight/ui/practice/practice_launcher.dart';
import 'package:stavelight/ui/theme.dart';

Score _score(String title) => Score(
      title: title,
      origin: ScoreOrigin.midi,
      notes: [ScoreNote(id: 'n1', midi: 60, startTick: 0, durationTicks: 480)],
      measures: [
        Measure(
          index: 0,
          startTick: 0,
          lengthTicks: 1920,
          number: '1',
          time: const TimeSignature(4, 4),
          key: const KeySignature(0),
        ),
        Measure(
          index: 1,
          startTick: 1920,
          lengthTicks: 1920,
          number: '2',
          time: const TimeSignature(4, 4),
          key: const KeySignature(0),
        ),
      ],
    );

Piece _version(String id, String title, String label) => Piece(
      id: id,
      title: title,
      importedAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      format: ImportFormat.midi,
      originals: const ['original_0.mid'],
      sourceName: title,
      versionGroupId: 'vg-twinkle',
      versionGroupTitle: '小星星',
      versionLabel: label,
    );

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 120 && !condition(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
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
    dir = Directory.systemTemp.createTempSync('sl_practice_versions');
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

  testWidgets('practice setup shows 切换版本 and reports the picked version', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 3200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = (await tester.runAsync(() async {
      final s = await AppState.create(dir);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return s;
    }))!;
    addTearDown(state.midi.dispose);

    final original = _version('pc-orig', '小星星（原版）', '原版');
    final easy = _version('pc-easy', '小星星（简单版）', '简单版');
    String? switchedTo;
    PracticeRequest? request;

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    request = await showModalBottomSheet<PracticeRequest>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => PracticeSetupSheet(
                        score: _score('小星星（原版）'),
                        pieceId: original.id,
                        resumeMeasure: 0,
                        versions: [original, easy],
                        onSwitchVersion: (id) => switchedTo = id,
                      ),
                    );
                  },
                  child: const Text('打开设置'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();

    expect(find.text('小星星'), findsOneWidget);
    expect(find.text('原版'), findsOneWidget);
    expect(find.text('切换版本'), findsOneWidget);

    await tester.tap(find.text('切换版本'));
    await tester.pumpAndSettle();
    expect(find.text('选择版本'), findsOneWidget);
    expect(find.text('简单版'), findsOneWidget);
    await tester.tap(find.text('简单版'));
    await tester.pumpAndSettle();

    expect(switchedTo, easy.id);
    expect(request, isNull);
    expect(find.text('开始练习'), findsNothing);
    await _dispose(tester);
  });

  testWidgets('launchPractice switches to the selected version and reopens setup', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 3200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = (await tester.runAsync(() async {
      final s = await AppState.create(dir);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return s;
    }))!;
    addTearDown(state.midi.dispose);

    late String originalId;
    late String easyId;
    await tester.runAsync(() async {
      originalId = (await state.library.addPiece(
        originals: [('orig.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（原版）'),
      ))
          .id;
      easyId = (await state.library.addPiece(
        originals: [('easy.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（简单版）'),
      ))
          .id;
      await state.library.saveVersionGroup(
        title: '小星星',
        labels: {originalId: '原版', easyId: '简单版'},
      );
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => launchPractice(context, originalId),
                  child: const Text('开始练琴'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('开始练琴'));
    await _waitFor(tester, () => find.text('切换版本').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('原版'), findsOneWidget);

    await tester.tap(find.text('切换版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简单版'));
    await _waitFor(
      tester,
      () =>
          find.text('选择版本').evaluate().isEmpty &&
          find.text('切换版本').evaluate().isNotEmpty &&
          find.text('简单版').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(find.text('切换版本'), findsOneWidget);
    expect(find.text('简单版'), findsOneWidget);
    expect(find.text('原版'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _dispose(tester);
  });
}
