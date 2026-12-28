import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/core/import/import_types.dart';
import 'package:stavelight/core/model/pitch.dart';
import 'package:stavelight/core/model/score.dart';
import 'package:stavelight/ui/library/library_screen.dart';
import 'package:stavelight/ui/library/version_group_sheet.dart';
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
      ],
    );

Future<AppState> _createState(WidgetTester tester, Directory dir) async {
  return (await tester.runAsync(() async {
    final state = await AppState.create(dir);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return state;
  }))!;
}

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
    dir = Directory.systemTemp.createTempSync('sl_version_grouping');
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

  testWidgets('version sheet merges two standalone songs and labels each version', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);
    late String easyId;
    await tester.runAsync(() async {
      easyId = (await state.library.addPiece(
        originals: [('easy.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（简单版）'),
      ))
          .id;
      await state.library.addPiece(
        originals: [('orig.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（原版）'),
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
                  onPressed: () => showVersionGroupSheet(context, easyId),
                  child: const Text('管理版本'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('管理版本'));
    await tester.pumpAndSettle();
    expect(find.text('同一首歌的版本'), findsOneWidget);
    expect(find.text('小星星（简单版）'), findsWidgets);
    expect(find.text('小星星（原版）'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), '小星星');
    await tester.tap(find.text('小星星（原版）'));
    await tester.pump();
    expect(find.byType(TextField), findsNWidgets(3));
    await tester.enterText(find.byType(TextField).at(1), '简单版');
    await tester.enterText(find.byType(TextField).at(2), '原版');
    await tester.tap(find.text('保存'));

    await _waitFor(tester, () => state.library.groupedQuery().length == 1);
    await tester.pumpAndSettle();
    final group = state.library.groupedQuery().single;
    expect(group.title, '小星星');
    expect(group.versions.map((p) => p.versionLabel).toSet(), {'简单版', '原版'});
    await _dispose(tester);
  });

  testWidgets('library card collapses versions and 切换版本 switches the active score', (tester) async {
    tester.view
      ..physicalSize = const Size(1000, 1800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);
    await tester.runAsync(() async {
      final easy = await state.library.addPiece(
        originals: [('easy.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（简单版）'),
      );
      final original = await state.library.addPiece(
        originals: [('orig.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('小星星（原版）'),
      );
      easy
        ..progress = 0.25
        ..lastPracticedAt = DateTime.now().subtract(const Duration(days: 1));
      original
        ..progress = 0.75
        ..lastPracticedAt = DateTime.now();
      await state.library.update(easy);
      await state.library.update(original);
      await state.library.saveVersionGroup(
        title: '小星星',
        labels: {easy.id: '简单版', original.id: '原版'},
      );
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const LibraryScreen()),
      ),
    );
    await _waitFor(tester, () => find.text('切换版本').evaluate().isNotEmpty);

    expect(find.text('小星星'), findsOneWidget);
    expect(find.text('原版'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('切换版本'), findsOneWidget);

    await tester.tap(find.text('切换版本'));
    await tester.pumpAndSettle();
    expect(find.text('选择版本'), findsOneWidget);
    expect(find.text('简单版'), findsOneWidget);
    await tester.tap(find.text('简单版'));
    await tester.pumpAndSettle();

    expect(find.text('简单版'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('切换版本'), findsOneWidget);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('管理版本'), findsOneWidget);
    expect(find.text('移出同一首歌的版本'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('standalone card menu exposes 合并为同一首歌的版本', (tester) async {
    tester.view
      ..physicalSize = const Size(1000, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = await _createState(tester, dir);
    addTearDown(state.midi.dispose);
    await tester.runAsync(() async {
      await state.library.addPiece(
        originals: [('solo.mid', Uint8List(4))],
        format: ImportFormat.midi,
        score: _score('独奏'),
      );
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const LibraryScreen()),
      ),
    );
    await _waitFor(tester, () => find.byTooltip('更多操作').evaluate().isNotEmpty);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('合并为同一首歌的版本'), findsOneWidget);
    await tester.tap(find.text('合并为同一首歌的版本'));
    await tester.pumpAndSettle();
    expect(find.text('同一首歌的版本'), findsOneWidget);
    await _dispose(tester);
  });
}
