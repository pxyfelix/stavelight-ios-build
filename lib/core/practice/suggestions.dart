import '../model/session.dart';
import 'practice_engine.dart';

class PracticeSuggestion {
  final String text;

  /// Ready-to-use settings for the suggested next step, or null when the advice is not a practice run.
  final PracticeConfig? config;
  const PracticeSuggestion(this.text, [this.config]);
}

/// Measures with the lowest reliable accuracy, worst first.
List<(int, double)> weakestMeasures(PracticeSession s, {int limit = 3}) {
  final list = <(int, double)>[];
  s.perMeasure.forEach((m, st) {
    final a = st.accuracy;
    if (a != null && st.expected - st.uncertain >= 2 && a < 0.85) list.add((m, a));
  });
  list.sort((a, b) => a.$2.compareTo(b.$2));
  return list.take(limit).toList();
}

PracticeConfig _copy(PracticeConfig c) => PracticeConfig(
      mode: c.mode,
      hands: c.hands,
      tempoFactor: c.tempoFactor,
      transpose: c.transpose,
      metronome: c.metronome,
      accentDownbeat: c.accentDownbeat,
      countInBeats: c.countInBeats,
      loop: c.loop,
      loopStart: c.loopStart,
      loopEnd: c.loopEnd,
      countInEachLoop: c.countInEachLoop,
      playOtherHand: c.playOtherHand,
      waitTimeout: c.waitTimeout,
      autoSkip: c.autoSkip,
    );

/// One encouraging, concrete next step. Never draws conclusions from low-quality input.
PracticeSuggestion suggestNext(PracticeSession s, PracticeConfig last, int measureCount) {
  if (s.input == InputKind.none) {
    return PracticeSuggestion('下次开启监听（MIDI 或麦克风），就能得到弹奏反馈。', _copy(last));
  }
  if (s.lowQuality) {
    return const PracticeSuggestion(
        '听到的内容大多不清晰，无法公正地判断准确率。可以试试更安静的环境、重新校准麦克风，或连接 MIDI 键盘。');
  }
  if (s.assessed < 3) {
    return PracticeSuggestion('再多弹一会儿，才能得到有用的反馈。', _copy(last));
  }
  final weak = weakestMeasures(s);
  final pitch = s.pitchAccuracy ?? 0;
  if (weak.isNotEmpty) {
    final worst = weak.first;
    final start = worst.$1;
    final end = (start + 1).clamp(0, measureCount - 1);
    final slower = worst.$2 < 0.6;
    final tempo = slower ? (last.tempoFactor * 0.8).clamp(0.4, 1.5) : last.tempoFactor;
    final c = _copy(last)
      ..loop = true
      ..loopStart = start
      ..loopEnd = end
      ..tempoFactor = tempo
      ..countInBeats = last.countInBeats == 0 ? 2 : last.countInBeats
      ..countInEachLoop = true;
    if (slower && last.mode == PracticeMode.follow) c.mode = PracticeMode.wait;
    final range = start == end ? '第 ${start + 1} 小节' : '第 ${start + 1}–${end + 1} 小节';
    final how = slower ? '，用 ${(tempo * 100).round()}% 的速度${c.mode == PracticeMode.wait ? '（等待模式）' : ''}' : '';
    return PracticeSuggestion('把$range$how循环练几遍——漏掉的音符主要集中在这里。', c);
  }
  final timing = s.timingAccuracy;
  if (pitch >= 0.9 && timing != null && timing < 0.7 && s.input == InputKind.midi || pitch >= 0.9 && timing != null && timing < 0.6) {
    final c = _copy(last)
      ..metronome = true
      ..tempoFactor = (last.tempoFactor * 0.85).clamp(0.4, 1.5)
      ..mode = PracticeMode.follow;
    return PracticeSuggestion('音符都弹对了。接下来专注于节奏稳定：开着节拍器，用 ${(c.tempoFactor * 100).round()}% 的速度练习。', c);
  }
  if (last.mode == PracticeMode.wait && pitch >= 0.9) {
    return PracticeSuggestion('准确率很高。试试“跟随模式”，让乐谱持续向前推进。', _copy(last)..mode = PracticeMode.follow);
  }
  if (last.tempoFactor < 1 && pitch >= 0.9) {
    final next = (last.tempoFactor + 0.1).clamp(0.25, 1.0);
    return PracticeSuggestion('做得不错。把速度提高到 ${(next * 100).round()}% 试试。', _copy(last)..tempoFactor = next);
  }
  if (last.hands != HandsSelection.both && pitch >= 0.9) {
    return PracticeSuggestion('这只手已经很稳了。试试双手合奏，先慢速练习。',
        _copy(last)
          ..hands = HandsSelection.both
          ..tempoFactor = (last.tempoFactor * 0.8).clamp(0.4, 1.0));
  }
  return PracticeSuggestion('继续保持——再完整弹一遍，或者换一个新段落。', _copy(last));
}
