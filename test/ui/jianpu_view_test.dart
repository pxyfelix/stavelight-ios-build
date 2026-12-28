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
import 'package:stavelight/ui/render/jianpu_view.dart';
import 'package:stavelight/ui/render/staff_view.dart';
import 'package:stavelight/ui/theme.dart';

Score _score({
  required List<ScoreNote> notes,
  List<ScoreRest>? rests,
  KeySignature key = const KeySignature(0),
  int measures = 1,
  int measureTicks = 1920,
}) =>
    Score(
      title: 'Jianpu Test',
      origin: ScoreOrigin.musicxml,
      notes: notes,
      rests: rests,
      measures: [
        for (var i = 0; i < measures; i++)
          Measure(
            index: i,
            startTick: i * measureTicks,
            lengthTicks: measureTicks,
            number: '${i + 1}',
            time: const TimeSignature(4, 4),
            key: key,
          ),
      ],
    );

ScoreNote _n(
  String id,
  int midi,
  int start, {
  int dur = 480,
  int staff = 1,
  int dots = 0,
}) =>
    ScoreNote(
      id: id,
      midi: midi,
      startTick: start,
      durationTicks: dur,
      staff: staff,
      dots: dots,
    );

void main() {
  test('C major degrees and octave dots follow 1=C', () {
    final layout = JianpuLayout(_score(
      measures: 3,
      notes: [
        _n('c4', 60, 0),
        _n('d4', 62, 480),
        _n('e4', 64, 960),
        _n('f4', 65, 1440),
        _n('g4', 67, 1920),
        _n('a4', 69, 2400),
        _n('b4', 71, 2880),
        _n('c5', 72, 3360),
        _n('c3', 48, 3840),
      ],
    ));

    expect([for (final id in ['c4', 'd4', 'e4', 'f4', 'g4', 'a4', 'b4']) layout.byId[id]!.degree],
        [1, 2, 3, 4, 5, 6, 7]);
    expect(layout.byId['c4']!.octaveShift, 0);
    expect(layout.byId['b4']!.octaveShift, 0);
    expect(layout.byId['c5']!.degree, 1);
    expect(layout.byId['c5']!.octaveShift, 1);
    expect(layout.byId['c3']!.degree, 1);
    expect(layout.byId['c3']!.octaveShift, -1);
    expect(JianpuLayout.majorTonicName(0), 'C');
  });

  test('G major uses movable-do degrees and relative register', () {
    final layout = JianpuLayout(_score(
      key: const KeySignature(1),
      measures: 3,
      notes: [
        _n('g4', 67, 0),
        _n('a4', 69, 480),
        _n('b4', 71, 960),
        _n('c5', 72, 1440),
        _n('d5', 74, 1920),
        _n('e5', 76, 2400),
        _n('fs5', 78, 2880),
        _n('g5', 79, 3360),
        _n('f4', 65, 3840),
        _n('fs4', 66, 4320),
      ],
    ));

    expect([for (final id in ['g4', 'a4', 'b4', 'c5', 'd5', 'e5', 'fs5']) layout.byId[id]!.degree],
        [1, 2, 3, 4, 5, 6, 7]);
    expect(layout.byId['g4']!.octaveShift, 0);
    expect(layout.byId['c5']!.octaveShift, 0);
    expect(layout.byId['g5']!.degree, 1);
    expect(layout.byId['g5']!.octaveShift, 1);
    expect((layout.byId['fs5']!.degree, layout.byId['fs5']!.accidental, layout.byId['fs5']!.showAccidental),
        (7, 0, false));
    expect((layout.byId['fs4']!.degree, layout.byId['fs4']!.accidental, layout.byId['fs4']!.octaveShift),
        (7, 0, -1));
    expect((layout.byId['f4']!.degree, layout.byId['f4']!.accidental, layout.byId['f4']!.showAccidental),
        (7, -1, true));
    expect(JianpuLayout.majorTonicName(1), 'G');
  });

  test('chromatic notes use degree-relative accidentals', () {
    final layout = JianpuLayout(_score(
      notes: [_n('fs', 66, 0), _n('cs', 61, 480)],
    ));
    expect((layout.byId['fs']!.degree, layout.byId['fs']!.accidental, layout.byId['fs']!.showAccidental),
        (4, 1, true));
    expect((layout.byId['cs']!.degree, layout.byId['cs']!.accidental, layout.byId['cs']!.showAccidental),
        (1, 1, true));
  });

  test('durations become underlines, dots and extension dashes', () {
    final layout = JianpuLayout(_score(
      measures: 2,
      notes: [
        _n('q', 60, 0, dur: 480),
        _n('e', 62, 480, dur: 240),
        _n('s', 64, 720, dur: 120),
        _n('dq', 65, 840, dur: 720, dots: 1),
        _n('h', 67, 1920, dur: 960),
        _n('w', 72, 2880, dur: 1920),
      ],
    ));

    expect((layout.byId['q']!.base, layout.byId['q']!.underlineCount, layout.byId['q']!.extensionCount), (480, 0, 0));
    expect((layout.byId['e']!.base, layout.byId['e']!.underlineCount), (240, 1));
    expect((layout.byId['s']!.base, layout.byId['s']!.underlineCount), (120, 2));
    expect((layout.byId['dq']!.base, layout.byId['dq']!.dots, layout.byId['dq']!.underlineCount), (480, 1, 0));
    expect((layout.byId['h']!.base, layout.byId['h']!.extensionCount), (960, 1));
    expect((layout.byId['w']!.base, layout.byId['w']!.extensionCount), (1920, 3));
  });

  test('chords stack highest first and separate piano hands into lanes', () {
    final layout = JianpuLayout(_score(
      notes: [
        _n('c', 60, 0),
        _n('e', 64, 0),
        _n('g', 67, 0),
        _n('bass', 48, 0, staff: 2),
      ],
      rests: [ScoreRest(startTick: 480, durationTicks: 960)],
    ));

    expect(layout.twoLanes, isTrue);
    final upper = layout.chords.singleWhere((c) => c.lane == 0);
    expect([for (final n in upper.notes) n.note.midi], [67, 64, 60]);
    expect([for (final n in upper.notes) n.degree], [5, 3, 1]);
    expect(upper.notes.map((n) => n.x).toSet().length, 1);
    expect(upper.notes[0].y, lessThan(upper.notes[2].y));
    expect(layout.byId['bass']!.lane, 1);
    expect(layout.byId['bass']!.degree, 1);
    expect(layout.byId['bass']!.octaveShift, -1);
    expect(layout.rests.single.base, 960);
    expect(layout.rests.single.lane, 0);
  });

  test('measure geometry and tick mapping span the score', () {
    final layout = JianpuLayout(_score(
      measures: 2,
      notes: [
        _n('a', 60, 0),
        _n('b', 62, 480),
        _n('c', 64, 1920),
        _n('d', 65, 2400),
      ],
    ));
    expect(layout.measures, hasLength(2));
    expect(layout.byId['c']!.x, greaterThan(layout.measures[0].right));
    expect(layout.xForTick(480), closeTo(layout.byId['b']!.x, 0.001));
    expect(layout.xForTick(1920), greaterThan(layout.measures[0].right));
    expect(layout.measureIndexAtX(layout.byId['c']!.x), 1);
    expect(layout.width, greaterThan(layout.measures.last.right));
  });

  testWidgets('practice setup offers 简谱 and saves numbered mode', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('sl_jianpu_setup');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final state = (await tester.runAsync(() async {
      final s = await AppState.create(dir);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return s;
    }))!;
    addTearDown(state.midi.dispose);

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
                        score: _score(notes: [_n('n', 60, 0)]),
                        pieceId: 'pc-jianpu',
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

    expect(find.text('简谱'), findsOneWidget);
    await tester.tap(find.text('简谱'));
    await tester.pump();
    expect(
      tester.widget<SegmentedButton<PracticeDisplay>>(find.byType(SegmentedButton<PracticeDisplay>)).selected.single.name,
      'numbered',
    );
    expect(find.widgetWithText(SwitchListTile, '音符内音名（CDEFG）'), findsNothing);

    final start = find.text('开始练习');
    await tester.ensureVisible(start);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(start);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.display.name, 'numbered');
    expect(state.settings.practiceByPiece['pc-jianpu']?['display'], 'numbered');
  });

  testWidgets('practice screen renders and switches away from numbered notation', (tester) async {
    tester.view
      ..physicalSize = const Size(900, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('sl_jianpu_screen');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final state = (await tester.runAsync(() async {
      final s = await AppState.create(dir);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return s;
    }))!;
    addTearDown(state.midi.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: PracticeScreen(
            pieceId: 'pc-jianpu-practice',
            score: _score(notes: [_n('n', 60, 0)]),
            request: PracticeRequest(
              PracticeConfig(countInBeats: 0, metronome: false),
              InputKind.none,
              PracticeDisplay.numbered,
              0,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byType(JianpuView), findsOneWidget);
    expect(find.byType(StaffView), findsNothing);
    expect(find.text('简谱 · 1 = C · 4/4'), findsOneWidget);

    await tester.tap(find.byTooltip('显示方式：简谱 (12345)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final sheetItem = find.byWidgetPredicate(
      (widget) => widget is CheckedPopupMenuItem<PracticeDisplay> && widget.value == PracticeDisplay.sheet,
    );
    expect(sheetItem, findsOneWidget);
    await tester.tap(sheetItem);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(StaffView), findsOneWidget);
    expect(find.byType(JianpuView), findsNothing);
    expect(state.settings.practiceByPiece['pc-jianpu-practice']?['display'], 'sheet');
    String? persistedDisplay;
    for (var attempt = 0; attempt < 20 && persistedDisplay != 'sheet'; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      persistedDisplay = (await tester.runAsync(() => SettingsRepository(dir).load()))
          ?.practiceByPiece['pc-jianpu-practice']?['display'] as String?;
    }
    expect(persistedDisplay, 'sheet');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
