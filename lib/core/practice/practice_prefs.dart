import '../model/session.dart';
import 'practice_engine.dart';

enum PracticeDisplay { falling, sheet, numbered }

/// Persisted practice settings for a piece, so reopening it restores the user's setup.
class PracticePrefs {
  final PracticeMode mode;
  final HandsSelection hands;
  final double tempoFactor;
  final int transpose;
  final bool metronome;
  final bool accentDownbeat;
  final int countInBeats;
  final bool loop;
  final int? loopStart;
  final int? loopEnd;
  final bool countInEachLoop;
  final bool playOtherHand;
  final double waitTimeout;
  final bool autoSkip;
  final InputKind input;
  final PracticeDisplay display;

  const PracticePrefs({
    this.mode = PracticeMode.follow,
    this.hands = HandsSelection.both,
    this.tempoFactor = 1,
    this.transpose = 0,
    this.metronome = true,
    this.accentDownbeat = true,
    this.countInBeats = 4,
    this.loop = false,
    this.loopStart,
    this.loopEnd,
    this.countInEachLoop = true,
    this.playOtherHand = true,
    this.waitTimeout = 8,
    this.autoSkip = false,
    this.input = InputKind.none,
    this.display = PracticeDisplay.falling,
  });

  factory PracticePrefs.fromConfig(
    PracticeConfig config, {
    required InputKind input,
    required PracticeDisplay display,
  }) =>
      PracticePrefs(
        mode: config.mode,
        hands: config.hands,
        tempoFactor: config.tempoFactor,
        transpose: config.transpose,
        metronome: config.metronome,
        accentDownbeat: config.accentDownbeat,
        countInBeats: config.countInBeats,
        loop: config.loop,
        loopStart: config.loop ? config.loopStart : null,
        loopEnd: config.loop ? config.loopEnd : null,
        countInEachLoop: config.countInEachLoop,
        playOtherHand: config.playOtherHand,
        waitTimeout: config.waitTimeout,
        autoSkip: config.autoSkip,
        input: input,
        display: display,
      );

  PracticeConfig toConfig() => PracticeConfig(
        mode: mode,
        hands: hands,
        tempoFactor: tempoFactor,
        transpose: transpose,
        metronome: metronome,
        accentDownbeat: accentDownbeat,
        countInBeats: countInBeats,
        loop: loop,
        loopStart: loopStart,
        loopEnd: loopEnd,
        countInEachLoop: countInEachLoop,
        playOtherHand: playOtherHand,
        waitTimeout: waitTimeout,
        autoSkip: autoSkip,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'hands': hands.name,
        'tempoFactor': tempoFactor,
        'transpose': transpose,
        'metronome': metronome,
        'accentDownbeat': accentDownbeat,
        'countInBeats': countInBeats,
        'loop': loop,
        'loopStart': loopStart,
        'loopEnd': loopEnd,
        'countInEachLoop': countInEachLoop,
        'playOtherHand': playOtherHand,
        'waitTimeout': waitTimeout,
        'autoSkip': autoSkip,
        'input': input.name,
        'display': display.name,
      };

  factory PracticePrefs.fromJson(Map<String, dynamic> j) {
    final rawMode = _enumValue(PracticeMode.values, j['mode'], PracticeMode.follow);
    final mode = rawMode == PracticeMode.freePlay ? PracticeMode.follow : rawMode;
    final rawStart = _intOrNull(j['loopStart']);
    final rawEnd = _intOrNull(j['loopEnd']);
    final start = rawStart == null ? null : (rawStart < 0 ? 0 : rawStart);
    var end = rawEnd == null ? null : (rawEnd < 0 ? 0 : rawEnd);
    if (start != null && end != null && end < start) end = start;
    final countIn = _intOrNull(j['countInBeats']) ?? 4;
    final tempo = _numOr(j['tempoFactor'], 1).clamp(0.25, 1.5).toDouble();
    final transpose = (_intOrNull(j['transpose']) ?? 0).clamp(-12, 12);

    return PracticePrefs(
      mode: mode,
      hands: _enumValue(HandsSelection.values, j['hands'], HandsSelection.both),
      tempoFactor: tempo,
      transpose: transpose,
      metronome: _boolOr(j['metronome'], true),
      accentDownbeat: _boolOr(j['accentDownbeat'], true),
      countInBeats: const {0, 2, 3, 4, 6, 8}.contains(countIn) ? countIn : 4,
      loop: _boolOr(j['loop'], false),
      loopStart: start,
      loopEnd: end,
      countInEachLoop: _boolOr(j['countInEachLoop'], true),
      playOtherHand: _boolOr(j['playOtherHand'], true),
      waitTimeout: _numOr(j['waitTimeout'], 8),
      autoSkip: _boolOr(j['autoSkip'], false),
      input: _enumValue(InputKind.values, j['input'], InputKind.none),
      display: _enumValue(PracticeDisplay.values, j['display'], PracticeDisplay.falling),
    );
  }
}

T _enumValue<T extends Enum>(List<T> values, Object? raw, T fallback) {
  for (final value in values) {
    if (value.name == raw) return value;
  }
  return fallback;
}

int? _intOrNull(Object? value) => value is num ? value.toInt() : null;

double _numOr(Object? value, double fallback) => value is num ? value.toDouble() : fallback;

bool _boolOr(Object? value, bool fallback) => value is bool ? value : fallback;
