import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stavelight/core/import/import_types.dart';
import 'package:stavelight/core/model/pitch.dart';
import 'package:stavelight/core/model/score.dart';
import 'package:stavelight/core/model/session.dart';
import 'package:stavelight/data/library_repository.dart';
import 'package:stavelight/data/settings_repository.dart';

Score score(String title) => Score(
      title: title,
      origin: ScoreOrigin.midi,
      notes: [ScoreNote(id: 'n1', midi: 60, startTick: 0, durationTicks: 480)],
      measures: [Measure(index: 0, startTick: 0, lengthTicks: 1920, number: '1', time: const TimeSignature(4, 4), key: const KeySignature(0))],
    );

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('sl_lib'));
  tearDown(() async => dir.delete(recursive: true));

  test('imported piece survives an app restart (new repository instance)', () async {
    final repo = LibraryRepository(dir);
    await repo.load();
    final original = Uint8List.fromList([0x4D, 0x54, 0x68, 0x64, 1, 2, 3]);
    final p = await repo.addPiece(originals: [('My Song.mid', original)], format: ImportFormat.midi, score: score('My Song'));

    final reopened = LibraryRepository(dir);
    await reopened.load();
    expect(reopened.pieces.map((e) => e.title), ['My Song']);
    final s = await reopened.loadScore(p.id);
    expect(s!.notes.single.midi, 60);
    final orig = await reopened.readOriginals(p.id);
    expect(orig.single.$2, original); // original preserved byte-for-byte for reprocessing
  });

  test('rename, favorite, duplicate, search/sort, delete', () async {
    final repo = LibraryRepository(dir);
    await repo.load();
    final a = await repo.addPiece(originals: [('a.mid', Uint8List(4))], format: ImportFormat.midi, score: score('Alpha'));
    final b = await repo.addPiece(originals: [('b.mid', Uint8List(4))], format: ImportFormat.midi, score: score('Beta'));
    await repo.rename(a.id, 'Zulu', composer: 'Someone');
    await repo.setFavorite(b.id, true);
    final copy = await repo.duplicate(a.id);
    expect(copy!.title, 'Zulu（副本）');
    expect((await repo.loadScore(copy.id))!.title, 'Zulu（副本）');
    expect(repo.query(sort: LibrarySort.title).first.title, 'Beta'); // favorite first
    expect(repo.query(search: 'someone').length, 2);
    await repo.delete(a.id);
    expect(repo.pieces.length, 2);
    expect(Directory('${dir.path}/pieces/${a.id}').existsSync(), isFalse);
  });

  test('sessions update progress; low-quality sessions are ignored', () async {
    final repo = LibraryRepository(dir);
    await repo.load();
    final p = await repo.addPiece(originals: [('a.mid', Uint8List(4))], format: ImportFormat.midi, score: score('A'));
    final s1 = PracticeSession(id: 's1', pieceId: p.id, startedAt: DateTime.now(), durationSec: 60)
      ..perMeasure = {0: MeasureStat()..expected = 4..correct = 3, 1: MeasureStat()..expected = 4..correct = 4};
    await repo.recordSession(s1, measureCount: 2, resumeMeasure: 1);
    expect(repo.byId(p.id)!.progress, closeTo(0.875, 1e-9));
    final noisy = PracticeSession(id: 's2', pieceId: p.id, startedAt: DateTime.now())
      ..lowQuality = true
      ..perMeasure = {0: MeasureStat()..expected = 4..correct = 4};
    await repo.recordSession(noisy, measureCount: 2);
    expect(repo.byId(p.id)!.progress, closeTo(0.875, 1e-9));
    expect((await repo.sessions(p.id)).length, 2);
    expect(repo.byId(p.id)!.resumeMeasure, 1);
  });

  test('backup zip and delete all', () async {
    final repo = LibraryRepository(dir);
    await repo.load();
    await repo.addPiece(originals: [('a.mid', Uint8List(4))], format: ImportFormat.midi, score: score('A'));
    await SettingsRepository(dir).save(AppSettings()..noteNames = false);
    final zip = await repo.exportBackup();
    expect(zip.sublist(0, 2), [0x50, 0x4B]);
    expect((await SettingsRepository(dir).load()).noteNames, isFalse);
    await repo.deleteAll();
    expect(repo.pieces, isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('remembers last MIDI device details and loads old settings', () async {
    final repo = SettingsRepository(dir);
    await repo.save(
      AppSettings()
        ..lastMidiDevice = 'Piano'
        ..lastMidiDeviceId = 'ble-1'
        ..lastMidiDeviceType = 'ble',
    );
    final saved = await repo.load();
    expect(saved.lastMidiDevice, 'Piano');
    expect(saved.lastMidiDeviceId, 'ble-1');
    expect(saved.lastMidiDeviceType, 'ble');

    await File('${dir.path}/settings.json').writeAsString('{"lastMidiDevice":"Old Piano"}');
    final old = await repo.load();
    expect(old.lastMidiDevice, 'Old Piano');
    expect(old.lastMidiDeviceId, isNull);
    expect(old.lastMidiDeviceType, isNull);
  });

  test('remembers per-piece practice settings', () async {
    final repo = SettingsRepository(dir);
    await repo.save(
      AppSettings()
        ..practiceByPiece['pc1'] = {
          'mode': 'wait',
          'hands': 'right',
          'display': 'sheet',
        },
    );
    final saved = await repo.load();
    expect(saved.practiceByPiece['pc1']?['mode'], 'wait');
    expect(saved.practiceByPiece['pc1']?['hands'], 'right');
    expect(saved.practiceByPiece['pc1']?['display'], 'sheet');

    await File('${dir.path}/settings.json').writeAsString('{"lastMidiDevice":"Old Piano"}');
    final old = await repo.load();
    expect(old.practiceByPiece, isEmpty);
  });

  test('groups multiple versions of one song and keeps progress per version', () async {
    final repo = LibraryRepository(dir);
    await repo.load();
    final easy = await repo.addPiece(originals: [('easy.mid', Uint8List(4))], format: ImportFormat.midi, score: score('小星星（简单版）'));
    final original = await repo.addPiece(originals: [('orig.mid', Uint8List(4))], format: ImportFormat.midi, score: score('小星星（原版）'));
    final other = await repo.addPiece(originals: [('other.mid', Uint8List(4))], format: ImportFormat.midi, score: score('Other Song'));

    final gid = await repo.saveVersionGroup(
      title: '小星星',
      labels: {easy.id: '简单版', original.id: '原版'},
    );
    expect(repo.byId(easy.id)!.versionGroupId, gid);
    expect(repo.byId(original.id)!.versionGroupTitle, '小星星');
    expect(repo.byId(original.id)!.versionLabel, '原版');

    final groups = repo.groupedQuery(sort: LibrarySort.title);
    expect(groups, hasLength(2));
    final group = groups.firstWhere((g) => g.title == '小星星');
    expect(group.versions.map((p) => p.versionLabel).toSet(), {'简单版', '原版'});
    expect(repo.versionsOf(easy), hasLength(2));
    expect(repo.versionsOf(other).single.id, other.id);

    final reopened = LibraryRepository(dir);
    await reopened.load();
    expect(reopened.byId(easy.id)!.versionLabel, '简单版');
    expect(reopened.groupedQuery(search: '原版'), hasLength(1));
    expect(reopened.groupedQuery(favoritesOnly: true), isEmpty);

    final copy = await reopened.duplicate(easy.id);
    expect(copy!.versionGroupId, isNull);
    await reopened.leaveVersionGroup(easy.id);
    expect(reopened.byId(easy.id)!.versionGroupId, isNull);
    expect(reopened.byId(original.id)!.versionGroupId, isNull); // singleton group is cleaned up
  });
}
