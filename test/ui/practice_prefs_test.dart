import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/core/model/pitch.dart';
import 'package:stavelight/core/model/score.dart';
import 'package:stavelight/core/model/session.dart';
import 'package:stavelight/core/practice/practice_prefs.dart';
import 'package:stavelight/ui/practice/practice_launcher.dart';
import 'package:stavelight/ui/theme.dart';

Score _score() => Score(
      title: 'Test Song',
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

void main() {
  testWidgets('practice setup restores and saves per-piece settings', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 3200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('sl_practice_prefs');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final state = (await tester.runAsync(() async {
      final s = await AppState.create(dir);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return s;
    }))!;

    const pieceId = 'pc-test';
    final saved = PracticePrefs(
      mode: PracticeMode.wait,
      hands: HandsSelection.right,
      tempoFactor: 0.6,
      transpose: -2,
      metronome: false,
      accentDownbeat: false,
      countInBeats: 2,
      loop: true,
      loopStart: 0,
      loopEnd: 1,
      countInEachLoop: false,
      playOtherHand: true,
      input: InputKind.none,
      display: PracticeDisplay.sheet,
    );
    await tester.runAsync(() => state.savePracticePrefs(pieceId, saved));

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
                        score: _score(),
                        pieceId: pieceId,
                        resumeMeasure: 0,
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

    expect(
      tester.widget<SegmentedButton<PracticeMode>>(find.byType(SegmentedButton<PracticeMode>)).selected,
      {PracticeMode.wait},
    );
    expect(
      tester.widget<SegmentedButton<HandsSelection>>(find.byType(SegmentedButton<HandsSelection>)).selected,
      {HandsSelection.right},
    );
    expect(
      tester.widget<SegmentedButton<PracticeDisplay>>(find.byType(SegmentedButton<PracticeDisplay>)).selected,
      {PracticeDisplay.sheet},
    );
    expect(find.textContaining('60%'), findsWidgets);
    expect(
      tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '请帮我弹另一只手')).value,
      isTrue,
    );

    await tester.tap(find.text('跟随模式'));
    await tester.pump();
    final start = find.text('开始练习');
    await tester.ensureVisible(start);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(start);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(state.settings.practiceByPiece[pieceId]?['mode'], 'follow');
    expect(state.settings.practiceByPiece[pieceId]?['hands'], 'right');
    expect(state.settings.practiceByPiece[pieceId]?['display'], 'sheet');
    state.midi.dispose();
  });
}
