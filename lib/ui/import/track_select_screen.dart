import 'package:flutter/material.dart';

import '../../core/model/pitch.dart';
import '../../core/model/score.dart';
import '../widgets/common.dart';

/// Choose which tracks/parts to practice and which hand plays each one.
/// Returns the edited track list and the pitch split used for tracks set to "Split by pitch".
class TrackSelectScreen extends StatefulWidget {
  final Score score;
  const TrackSelectScreen({super.key, required this.score});
  @override
  State<TrackSelectScreen> createState() => _TrackSelectScreenState();
}

class _TrackSelectScreenState extends State<TrackSelectScreen> {
  late final List<TrackInfo> _tracks;
  int _split = 60;

  @override
  void initState() {
    super.initState();
    _tracks = [for (final t in widget.score.tracks) TrackInfo.fromJson(t.toJson())];
    if (_tracks.isEmpty) {
      final notes = widget.score.notes;
      _tracks.add(TrackInfo(
        index: 0,
        name: '钢琴',
        noteCount: notes.length,
        lowest: notes.isEmpty ? 60 : notes.map((n) => n.midi).reduce((a, b) => a < b ? a : b),
        highest: notes.isEmpty ? 60 : notes.map((n) => n.midi).reduce((a, b) => a > b ? a : b),
      ));
    }
    _split = widget.score.handSplit;
  }

  bool get _anySelected => _tracks.any((t) => t.selected);
  bool get _usesSplit => _tracks.any((t) => t.selected && t.hand == Hand.unassigned);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('声部与左右手'), actions: [const HelpButton('hands')]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(
            _tracks.length > 1
                ? '这个文件包含 ${_tracks.length} 个声部。请选择要练习的内容，以及由哪只手来弹奏。'
                : '请告诉 Stavelight 每只手分别演奏哪些音符。之后可以在核对页面逐个修改音符。',
            style: t.bodyLarge,
          ),
          const SizedBox(height: 16),
          for (final tr in _tracks)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: tr.selected,
                      onChanged: (v) => setState(() => tr.selected = v ?? false),
                      title: Text(tr.name.isEmpty ? '第 ${tr.index + 1} 声部' : tr.name, style: t.titleMedium),
                      subtitle: Text('${tr.noteCount} 个音符 · ${Pitch.name(tr.lowest)}–${Pitch.name(tr.highest)}'),
                    ),
                    if (tr.selected)
                      SegmentedButton<Hand>(
                        segments: const [
                          ButtonSegment(value: Hand.right, label: Text('右手'), icon: HandBadge(Hand.right, size: 18)),
                          ButtonSegment(value: Hand.left, label: Text('左手'), icon: HandBadge(Hand.left, size: 18)),
                          ButtonSegment(value: Hand.unassigned, label: Text('按音高分'), icon: Icon(Icons.call_split)),
                        ],
                        selected: {tr.hand},
                        onSelectionChanged: (s) => setState(() => tr.hand = s.first),
                      ),
                  ]),
                ),
              ),
            ),
          if (_usesSplit) ...[
            const SectionTitle('分手分界点'),
            Text('${Pitch.name(_split)} 及以上的音符归右手，更低的音符归左手。', style: t.bodyMedium),
            Slider(
              value: _split.toDouble(),
              min: 36,
              max: 84,
              divisions: 48,
              label: Pitch.name(_split),
              onChanged: (v) => setState(() => _split = v.round()),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _anySelected ? () => Navigator.pop(context, (_tracks, _split)) : null,
            child: const Text('继续'),
          ),
          if (!_anySelected) const Padding(padding: EdgeInsets.only(top: 8), child: Text('请至少选择一个声部。')),
        ]),
      ),
    );
  }
}
