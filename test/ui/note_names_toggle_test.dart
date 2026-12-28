import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/core/model/pitch.dart';
import 'package:stavelight/core/model/score.dart';
import 'package:stavelight/core/model/session.dart';
import 'package:stavelight/core/practice/practice_engine.dart';
import 'package:stavelight/core/practice/practice_prefs.dart';
import 'package:stavelight/data/settings_repository.dart';
import 'package:stavelight/ui/practice/practice_launcher.dart';
import 'package:stavelight/ui/practice/practice_screen.dart';
import 'package:stavelight/ui/render/staff_view.dart';
import 'package:stavelight/ui/theme.dart';

Score _score() => Score(
      title: 'Note Names',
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
      ],
    );

Future<AppState> _state(WidgetTester tester, Directory dir) async {
  return (await tester.runAsync(() async {
    final state = await AppState.create(dir);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return state;
  }))!;
}

void main() {
  testWidgets('practice setup shows the sheet note-name switch and persists it', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('sl_note_names_setup');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final state = await _state(tester, dir);
    addTearDown(state.midi.dispose);
    const pieceId = 'pc-note-names';
    await tester.runAsync(
      () => state.savePracticePrefs(pieceId, const PracticePrefs(display: PracticeDisplay.sheet)),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: PracticeSetupSheet(
              score: _score(),
              pieceId: pieceId,
              resumeMeasure: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final tile = find.widgetWithText(SwitchListTile, '音符内音名（CDEFG）');
    expect(tile, findsOneWidget);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);

    await tester.runAsync(() async {
      await tester.tap(tile);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(state.settings.noteNames, isFalse);
    final persisted = await tester.runAsync(() => SettingsRepository(dir).load());
    expect(persisted!.noteNames, isFalse);
  });

  testWidgets('more options switch hides staff note names during practice', (tester) async {
    tester.view
      ..physicalSize = const Size(1000, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('sl_note_names_practice');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final state = await _state(tester, dir);
    addTearDown(state.midi.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: PracticeScreen(
            pieceId: 'pc-note-names',
            score: _score(),
            request: PracticeRequest(
              PracticeConfig(countInBeats: 0, metronome: false),
              InputKind.none,
              PracticeDisplay.sheet,
              0,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<StaffView>(find.byType(StaffView)).noteNames, isTrue);

    await tester.tap(find.byTooltip('更多选项'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tile = find.widgetWithText(SwitchListTile, '音符内音名（CDEFG）');
    expect(tile, findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(tile);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(state.settings.noteNames, isFalse);
    expect(tester.widget<StaffView>(find.byType(StaffView)).noteNames, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
