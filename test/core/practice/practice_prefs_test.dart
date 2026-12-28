import 'package:flutter_test/flutter_test.dart';
import 'package:stavelight/core/model/session.dart';
import 'package:stavelight/core/practice/practice_engine.dart';
import 'package:stavelight/core/practice/practice_prefs.dart';

void main() {
  test('practice preferences round-trip every practice setting', () {
    final config = PracticeConfig(
      mode: PracticeMode.wait,
      hands: HandsSelection.right,
      tempoFactor: 0.6,
      transpose: -2,
      metronome: false,
      accentDownbeat: false,
      countInBeats: 2,
      loop: true,
      loopStart: 1,
      loopEnd: 3,
      countInEachLoop: false,
      playOtherHand: false,
      waitTimeout: 12,
      autoSkip: true,
    );
    final prefs = PracticePrefs.fromConfig(config, input: InputKind.mic, display: PracticeDisplay.sheet);
    final restored = PracticePrefs.fromJson(prefs.toJson());

    expect(restored.mode, PracticeMode.wait);
    expect(restored.hands, HandsSelection.right);
    expect(restored.tempoFactor, 0.6);
    expect(restored.transpose, -2);
    expect(restored.metronome, isFalse);
    expect(restored.accentDownbeat, isFalse);
    expect(restored.countInBeats, 2);
    expect(restored.loop, isTrue);
    expect(restored.loopStart, 1);
    expect(restored.loopEnd, 3);
    expect(restored.countInEachLoop, isFalse);
    expect(restored.playOtherHand, isFalse);
    expect(restored.waitTimeout, 12);
    expect(restored.autoSkip, isTrue);
    expect(restored.input, InputKind.mic);
    expect(restored.display, PracticeDisplay.sheet);

    final restoredConfig = restored.toConfig();
    expect(restoredConfig.mode, PracticeMode.wait);
    expect(restoredConfig.hands, HandsSelection.right);
    expect(restoredConfig.tempoFactor, 0.6);
    expect(restoredConfig.transpose, -2);
    expect(restoredConfig.metronome, isFalse);
    expect(restoredConfig.accentDownbeat, isFalse);
    expect(restoredConfig.countInBeats, 2);
    expect(restoredConfig.loop, isTrue);
    expect(restoredConfig.loopStart, 1);
    expect(restoredConfig.loopEnd, 3);
    expect(restoredConfig.countInEachLoop, isFalse);
    expect(restoredConfig.playOtherHand, isFalse);
    expect(restoredConfig.waitTimeout, 12);
    expect(restoredConfig.autoSkip, isTrue);
    expect(restoredConfig.demo, isFalse);
  });

  test('invalid practice preferences fall back safely', () {
    final prefs = PracticePrefs.fromJson({
      'mode': 'freePlay',
      'hands': 'sideways',
      'tempoFactor': 99,
      'transpose': -99,
      'countInBeats': 5,
      'loop': true,
      'loopStart': -4,
      'loopEnd': 100,
      'input': 'bluetooth',
      'display': 'hologram',
    });

    expect(prefs.mode, PracticeMode.follow);
    expect(prefs.hands, HandsSelection.both);
    expect(prefs.tempoFactor, 1.5);
    expect(prefs.transpose, -12);
    expect(prefs.countInBeats, 4);
    expect(prefs.loop, isTrue);
    expect(prefs.loopStart, 0);
    expect(prefs.loopEnd, 100);
    expect(prefs.input, InputKind.none);
    expect(prefs.display, PracticeDisplay.falling);
  });

  test('numbered notation display round-trips', () {
    const prefs = PracticePrefs(display: PracticeDisplay.numbered);
    expect(PracticePrefs.fromJson(prefs.toJson()).display, PracticeDisplay.numbered);
  });
}
