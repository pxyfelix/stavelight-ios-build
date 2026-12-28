import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/import/import_types.dart';
import '../../core/model/pitch.dart';
import '../../core/model/score.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'import_flow.dart';
import 'isolate_jobs.dart';

class OmrOutcome {
  final Score? score;
  final bool editPages;
  const OmrOutcome.score(Score this.score) : editPages = false;
  const OmrOutcome.editPages()
      : score = null,
        editPages = true;
}

/// Confirm clef/key/time (never guessed silently), run on-device recognition, and report per page.
class OmrRunScreen extends StatefulWidget {
  final List<img.Image> pages;
  final String title;
  const OmrRunScreen({super.key, required this.pages, required this.title});
  @override
  State<OmrRunScreen> createState() => _OmrRunScreenState();
}

class _OmrRunScreenState extends State<OmrRunScreen> {
  OmrSettings _s = const OmrSettings();
  bool _running = false;
  OmrResult? _result;
  String? _error;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
      _result = null;
    });
    try {
      final r = await recognize(widget.pages, _s, widget.title);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = '识别意外失败（$e）。你可以调整页面，或手动录入音符。');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final r = _result;
    return Scaffold(
      appBar: AppBar(title: Text(r == null ? '识别设置' : '识别结果')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (r == null) ..._settings(t) else ..._report(r, t),
          if (_error != null) ...[const SizedBox(height: 12), InfoBanner(_error!, icon: Icons.error_outline, color: SlColors.bad)],
        ]),
      ),
    );
  }

  List<Widget> _settings(TextTheme t) => [
        const InfoBanner(
          '音符在本机识别——不会上传任何内容。识别结果只是尽力而为的草稿：'
          '练习前你会核对结果，并修正所有标记为不确定的内容。',
          icon: Icons.lock_outline,
        ),
        const SizedBox(height: 8),
        Text('请告诉 Stavelight 乐谱使用的基本信息。这些信息不会从页面中自动猜测。', style: t.bodyMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('钢琴大谱表'),
          subtitle: const Text('上下两组相连的五线谱（右手在上，左手在下）'),
          value: _s.grandStaff,
          onChanged: (v) => setState(() => _s = _s.copyWith(grandStaff: v)),
        ),
        if (_s.grandStaff)
          Row(children: [
            Expanded(child: _clefPicker('上方五线谱', _s.upperClef, (c) => _s = _s.copyWith(upperClef: c))),
            const SizedBox(width: 12),
            Expanded(child: _clefPicker('下方五线谱', _s.lowerClef, (c) => _s = _s.copyWith(lowerClef: c))),
          ])
        else
          _clefPicker('谱号', _s.singleClef, (c) => _s = _s.copyWith(singleClef: c)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              initialValue: _s.key.fifths,
              decoration: const InputDecoration(labelText: '调号', border: OutlineInputBorder()),
              items: [
                for (var f = -7; f <= 7; f++)
                  DropdownMenuItem(value: f, child: Text('${f == 0 ? '无升降号' : '${f.abs()} 个${f < 0 ? '降号' : '升号'}'} · ${KeySignature(f).label}')),
              ],
              onChanged: (v) => setState(() => _s = _s.copyWith(key: KeySignature(v ?? 0))),
            ),
          ),
          const HelpButton('keysig'),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _s.time.label,
              decoration: const InputDecoration(labelText: '拍号', border: OutlineInputBorder()),
              items: [for (final l in ['2/4', '3/4', '4/4', '2/2', '3/8', '6/8', '9/8', '12/8', '5/4']) DropdownMenuItem(value: l, child: Text(l))],
              onChanged: (v) {
                final p = (v ?? '4/4').split('/');
                setState(() => _s = _s.copyWith(time: TimeSignature(int.parse(p[0]), int.parse(p[1]))));
              },
            ),
          ),
          const HelpButton('timesig'),
        ]),
        const SizedBox(height: 12),
        Text('速度：每分钟 ${_s.bpm.round()} 拍', style: t.bodyMedium),
        Slider(value: _s.bpm, min: 40, max: 200, divisions: 160, label: '${_s.bpm.round()}', onChanged: (v) => setState(() => _s = _s.copyWith(bpm: v))),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _running ? null : _run,
          icon: _running ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_fix_high),
          label: Text(_running ? '正在识别 ${widget.pages.length} 页…' : '识别音符'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _running ? null : () => Navigator.pop(context, const OmrOutcome.editPages()), child: const Text('返回页面')),
      ];

  Widget _clefPicker(String label, ClefKind value, void Function(ClefKind) set) => DropdownButtonFormField<ClefKind>(
        initialValue: value,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        items: const [
          DropdownMenuItem(value: ClefKind.treble, child: Text('高音谱号（G 谱号）')),
          DropdownMenuItem(value: ClefKind.bass, child: Text('低音谱号（F 谱号）')),
        ],
        onChanged: (v) => setState(() => set(v ?? value)),
      );

  List<Widget> _report(OmrResult r, TextTheme t) {
    final notes = r.score.notes.length;
    final uncertain = r.score.uncertainCount;
    return [
      if (r.anyUsable)
        InfoBanner(
          '在 ${r.score.measures.length} 个小节中识别出 $notes 个音符。有 $uncertain 项被标记为不确定。'
          '所有内容目前都是“已识别”，尚未核对——请在下一步检查。',
          icon: Icons.fact_check_outlined,
          color: uncertain > 0 ? SlColors.warn : SlColors.seed,
        )
      else
        const InfoBanner(
          '没有页面能被可靠读取，因此 Stavelight 不会据此创建练习数据。'
          '请修复页面（见下方），或自行录入音符。',
          icon: Icons.error_outline,
          color: SlColors.bad,
        ),
      const SectionTitle('页面'),
      for (final p in r.pages)
        Card(
          child: ListTile(
            leading: Icon(p.ok ? Icons.check_circle_outline : Icons.error_outline, color: p.ok ? SlColors.good : SlColors.bad),
            title: Text('第 ${p.pageIndex + 1} 页：${p.ok ? '${p.notesFound} 个音符，${p.stavesFound} 组五线谱' : '无法读取'}'),
            subtitle: Text([
              if (p.ok) '平均置信度 ${(p.meanConfidence * 100).round()}%',
              if (p.failureReason != null) p.failureReason!,
              ...p.hints,
            ].join('\n')),
            isThreeLine: true,
          ),
        ),
      if (r.score.issues.isNotEmpty) ...[
        const SectionTitle('需要检查的内容'),
        for (final i in r.score.issues.take(12))
          Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• ${i.message}${i.measureIndex != null && !i.message.contains('小节') ? '（第 ${i.measureIndex! + 1} 小节）' : ''}')),
      ],
      const SizedBox(height: 16),
      if (r.anyUsable) FilledButton(onPressed: () => Navigator.pop(context, OmrOutcome.score(r.score)), child: const Text('核对乐谱')),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: () => Navigator.pop(context, const OmrOutcome.editPages()), child: const Text('调整页面后重试')),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: () => setState(() => _result = null), child: const Text('更改谱号、调号或拍号')),
      const SizedBox(height: 8),
      TextButton(
        onPressed: () => Navigator.pop(context, OmrOutcome.score(emptyScore(widget.title, _s))),
        child: const Text('改为手动录入音符'),
      ),
    ];
  }
}
