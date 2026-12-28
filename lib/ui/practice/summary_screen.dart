import 'package:flutter/material.dart';

import '../../core/model/pitch.dart';
import '../../core/model/score.dart';
import '../../core/model/session.dart';
import '../../core/practice/practice_engine.dart';
import '../../core/practice/suggestions.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Encouraging, non-punitive session summary. Pops with a [PracticeConfig] to practice again.
class SummaryScreen extends StatelessWidget {
  final PracticeSession session;
  final Score score;
  final PracticeConfig config;
  const SummaryScreen({super.key, required this.session, required this.score, required this.config});

  @override
  Widget build(BuildContext context) {
    final s = session;
    final t = Theme.of(context).textTheme;
    final suggestion = suggestNext(s, config, score.measures.length);
    final weak = weakestMeasures(s);
    final pitch = s.pitchAccuracy;
    final timing = s.timingAccuracy;
    final mic = s.input == InputKind.mic;
    final missedNotes = s.missedPitches.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Scaffold(
      appBar: AppBar(title: const Text('练习总结')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Text(_headline(s), style: t.headlineSmall),
              const SizedBox(height: 4),
              Text(score.title, style: t.bodyMedium),
              const SizedBox(height: 16),
              LayoutBuilder(builder: (context, c) {
                // Two equal columns so the tiles always fill the row.
                final w = (c.maxWidth - 12) / 2;
                return Wrap(spacing: 12, runSpacing: 12, children: [
                  _Stat(width: w, icon: Icons.timer_outlined, label: '练习时长', value: formatDuration(s.durationSec)),
                  _Stat(width: w, icon: Icons.view_column_outlined, label: '完成小节', value: '${s.measuresCompleted}'),
                  if (s.input != InputKind.none && !s.lowQuality) ...[
                    _Stat(
                      width: w,
                      icon: Icons.music_note,
                      label: mic ? '音高准确率（估算）' : '音高准确率',
                      value: pitch == null ? '—' : '${(pitch * 100).round()}%',
                    ),
                    _Stat(
                      width: w,
                      icon: Icons.av_timer,
                      label: mic ? '准时率（估算）' : '准时率',
                      value: timing == null ? '—' : '${(timing * 100).round()}%',
                    ),
                  ],
                ]);
              }),
              if (s.input == InputKind.none)
                const Padding(padding: EdgeInsets.only(top: 12), child: InfoBanner('本次练习没有开启监听，因此没有可评分的内容——只记录了练习时长。')),
              if (s.lowQuality)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: InfoBanner(
                    '听到的内容大多不清晰，因此不显示准确率。这是输入质量的问题，不是你的弹奏问题。',
                    icon: Icons.graphic_eq,
                    color: SlColors.unsure,
                  ),
                ),
              if (!s.lowQuality && s.input != InputKind.none) ...[
                const SectionTitle('音符统计'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      _row(Icons.check_circle, SlColors.good, '准时', s.correct),
                      _row(Icons.fast_rewind, SlColors.warn, '偏早', s.early),
                      _row(Icons.fast_forward, SlColors.warn, '偏晚', s.late),
                      _row(Icons.swap_vert, SlColors.bad, '音对但八度错', s.octaveMismatch),
                      _row(Icons.close, SlColors.bad, '弹错音符', s.wrongPitch),
                      _row(Icons.remove_circle_outline, SlColors.bad, mic ? '未听到' : '漏弹', s.missed),
                      _row(Icons.help_outline, SlColors.unsure, '不清晰（不计入）', s.uncertain),
                      if (s.notAssessed > 0) _row(Icons.do_not_disturb_on_outlined, SlColors.unsure, '和弦音符未评估（麦克风）', s.notAssessed),
                      if (s.skipped > 0) _row(Icons.skip_next, SlColors.unsure, '跳过', s.skipped),
                      if (s.input == InputKind.midi && s.earlyReleases > 0) _row(Icons.timelapse, SlColors.warn, '提前松键', s.earlyReleases),
                      if (s.input == InputKind.midi && s.pedalChecks > 0) _row(Icons.keyboard_double_arrow_down, SlColors.brass, '踏板切换准时', s.pedalOnTime, of: s.pedalChecks),
                    ]),
                  ),
                ),
                if (s.timingSpreadMs != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '节奏稳定性：各音符的落点彼此相差约 ±${s.timingSpreadMs!.round()} ms'
                      '${s.meanOffsetMs != null && s.meanOffsetMs!.abs() > 40 ? '，整体通常略${s.meanOffsetMs! < 0 ? '早' : '晚'}' : ''}。'
                      '${mic ? '麦克风计时为近似值。' : ''}',
                      style: t.bodyMedium,
                    ),
                  ),
                if (weak.isNotEmpty || missedNotes.isNotEmpty) const SectionTitle('值得再练一练'),
                if (weak.isNotEmpty)
                  Text('小节：${weak.map((w) => '${w.$1 + 1}（${(w.$2 * 100).round()}%）').join('、')}', style: t.bodyMedium),
                if (missedNotes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('音符：${missedNotes.take(5).map((e) => '${Pitch.name(e.key)} ×${e.value}').join('、')}', style: t.bodyMedium),
                  ),
              ],
              const SectionTitle('下一步建议'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.lightbulb_outline, color: SlColors.brass),
                      const SizedBox(width: 10),
                      Expanded(child: Text(suggestion.text, style: t.bodyLarge)),
                    ]),
                    if (suggestion.config != null) ...[
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => Navigator.pop(context, suggestion.config),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('立即这样练'),
                      ),
                    ],
                  ]),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(onPressed: () => Navigator.pop(context, config), icon: const Icon(Icons.replay), label: const Text('再练一次')),
              const SizedBox(height: 8),
              TextButton(onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst), child: const Text('返回曲库')),
            ]),
          ),
        ),
      ),
    );
  }

  static String _headline(PracticeSession s) {
    if (s.durationSec < 30) return '快速过了一遍';
    final p = s.pitchAccuracy;
    if (s.lowQuality || p == null) return '这段时间很值得';
    if (p >= 0.9) return '弹得真好';
    if (p >= 0.7) return '进步不错';
    return '每一次重复都有收获';
  }

  Widget _row(IconData icon, Color color, String label, int value, {int? of}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(label)),
          Text(of == null ? '$value' : '$value / $of', style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final double width;
  const _Stat({required this.width, required this.icon, required this.label, required this.value});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Semantics(
      label: '$label：$value',
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Text(value, style: t.headlineMedium),
              Text(label, style: t.bodySmall),
            ]),
          ),
        ),
      ),
    );
  }
}
