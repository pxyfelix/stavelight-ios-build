import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/model/piece.dart';
import '../../core/model/score.dart';
import '../../core/model/session.dart';
import '../../core/practice/practice_engine.dart';
import '../../core/practice/practice_prefs.dart';
import '../calibration/calibration_screen.dart';
import '../library/version_picker.dart';
import '../review/review_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'practice_screen.dart';
import 'summary_screen.dart';

class PracticeRequest {
  final PracticeConfig config;
  final InputKind input;
  final PracticeDisplay display;
  final int startMeasure;
  PracticeRequest(this.config, this.input, this.display, this.startMeasure);
}

/// Load a piece, let the user choose mode/settings, run practice, then show the summary.
Future<void> launchPractice(BuildContext context, String pieceId, {PracticeConfig? preset}) async {
  final app = context.read<AppState>();
  var activeId = pieceId;
  var current = preset;
  while (true) {
    final score = await app.library.loadScore(activeId);
    final piece = app.library.byId(activeId);
    if (!context.mounted || piece == null) return;
    if (score == null || score.notes.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('还没有可练习的音符'),
          content: const Text('这份乐谱没有音符。请打开核对编辑器添加或修正音符。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewScreen(pieceId: activeId)));
              },
              child: const Text('打开核对'),
            ),
          ],
        ),
      );
      return;
    }

    final versions = app.library.versionsOf(piece);
    String? switchTo;
    final req = await showModalBottomSheet<PracticeRequest>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => PracticeSetupSheet(
        score: score,
        pieceId: activeId,
        resumeMeasure: piece.resumeMeasure,
        preset: current,
        versions: versions,
        onSwitchVersion: (id) => switchTo = id,
      ),
    );
    if (!context.mounted) return;
    if (switchTo != null) {
      activeId = switchTo!;
      current = null;
      continue;
    }
    if (req == null) return;
    final session = await Navigator.of(context).push<PracticeSession>(MaterialPageRoute(
      builder: (_) => PracticeScreen(pieceId: activeId, score: score, request: req),
    ));
    if (session == null || !context.mounted) return;
    final again = await Navigator.of(context).push<PracticeConfig>(MaterialPageRoute(
      builder: (_) => SummaryScreen(session: session, score: score, config: req.config),
    ));
    if (again == null) return;
    current = again;
  }
}

class PracticeSetupSheet extends StatefulWidget {
  final Score score;
  final String pieceId;
  final int resumeMeasure;
  final PracticeConfig? preset;
  final List<Piece> versions;
  final ValueChanged<String>? onSwitchVersion;
  const PracticeSetupSheet({
    super.key,
    required this.score,
    required this.pieceId,
    required this.resumeMeasure,
    this.preset,
    this.versions = const [],
    this.onSwitchVersion,
  });
  @override
  State<PracticeSetupSheet> createState() => _PracticeSetupSheetState();
}

class _PracticeSetupSheetState extends State<PracticeSetupSheet> {
  late PracticeConfig _c;
  late InputKind _input;
  PracticeDisplay _display = PracticeDisplay.falling;
  late RangeValues _range;
  bool _resume = false;

  int get _measures => widget.score.measures.isEmpty ? 1 : widget.score.measures.length;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    final s = app.settings;
    final saved = app.practicePrefsFor(widget.pieceId);
    _c = widget.preset ??
        saved?.toConfig() ??
        PracticeConfig(
          countInBeats: s.countInBeats,
          accentDownbeat: s.accentDownbeat,
          waitTimeout: s.waitTimeout,
        );
    _display = saved?.display ?? PracticeDisplay.falling;
    final midiOk = app.midi.connected != null;
    var input = saved?.input ?? app.activeInput;
    if (input == InputKind.midi && !midiOk) input = app.activeInput;
    _input = input;
    if (_measures < 2) _c.loop = false;
    final maxMeasure = _measures - 1;
    final start = (_c.loopStart ?? 0).clamp(0, maxMeasure).toInt();
    final end = (_c.loopEnd ?? maxMeasure).clamp(start, maxMeasure).toInt();
    _range = RangeValues(start.toDouble(), end.toDouble());
    _resume = widget.preset == null && widget.resumeMeasure > 0 && widget.resumeMeasure < _measures;
  }

  double get _baseBpm => widget.score.tempos.isEmpty ? 100 : widget.score.tempos.first.bpm;

  String get _sheetTitle {
    if (widget.versions.length > 1) {
      for (final p in widget.versions) {
        final title = p.versionGroupTitle?.trim();
        if (title != null && title.isNotEmpty) return title;
      }
    }
    return widget.score.title;
  }

  String get _currentVersionLabel {
    for (final p in widget.versions) {
      if (p.id == widget.pieceId) {
        final label = p.versionLabel?.trim();
        return label == null || label.isEmpty ? p.title : label;
      }
    }
    return widget.score.title;
  }

  Future<void> _pickVersion() async {
    final picked = await showVersionPicker(context, versions: widget.versions, currentId: widget.pieceId);
    if (!mounted || picked == null || picked == widget.pieceId) return;
    widget.onSwitchVersion?.call(picked);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final t = Theme.of(context).textTheme;
    final midiOk = app.midi.connected != null;
    final micCal = app.calibrations['mic']?.confirmed ?? false;
    final unverified = widget.score.uncertainCount;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text(_sheetTitle, style: t.headlineSmall),
          if (widget.versions.length > 1) ...[
            const SizedBox(height: 8),
            Row(children: [
              Flexible(
                child: Chip(
                  avatar: const Icon(Icons.layers_outlined, size: 18),
                  label: Text(_currentVersionLabel, overflow: TextOverflow.ellipsis),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              if (widget.onSwitchVersion != null) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _pickVersion,
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('切换版本'),
                ),
              ],
            ]),
          ],
          const SizedBox(height: 8),
          if (unverified > 0)
            InfoBanner(
              '这份乐谱中还有 $unverified 项未核对。这些音符的反馈可能有误。',
              icon: Icons.help_outline,
              color: SlColors.warn,
              action: TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewScreen(pieceId: widget.pieceId)));
                },
                child: const Text('核对'),
              ),
            ),
          SectionTitle('模式', trailing: HelpButton(_c.mode == PracticeMode.wait ? 'wait' : 'follow')),
          SegmentedButton<PracticeMode>(
            segments: const [
              ButtonSegment(value: PracticeMode.follow, label: Text('跟随模式'), icon: Icon(Icons.play_circle_outline)),
              ButtonSegment(value: PracticeMode.wait, label: Text('等待模式'), icon: Icon(Icons.pause_circle_outline)),
            ],
            selected: {_c.mode},
            onSelectionChanged: (s) => setState(() => _c.mode = s.first),
          ),
          SectionTitle('左右手', trailing: const HelpButton('hands')),
          SegmentedButton<HandsSelection>(
            segments: const [
              ButtonSegment(value: HandsSelection.both, label: Text('双手')),
              ButtonSegment(value: HandsSelection.right, label: Text('右手'), icon: HandBadge(Hand.right, size: 18)),
              ButtonSegment(value: HandsSelection.left, label: Text('左手'), icon: HandBadge(Hand.left, size: 18)),
            ],
            selected: {_c.hands},
            onSelectionChanged: (s) => setState(() => _c.hands = s.first),
          ),
          if (_c.hands != HandsSelection.both)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('请帮我弹另一只手'),
              value: _c.playOtherHand,
              onChanged: (v) => setState(() => _c.playOtherHand = v),
            ),
          SectionTitle('速度', trailing: const HelpButton('tempo')),
          Row(children: [
            Expanded(
              child: Slider(
                value: _c.tempoFactor,
                min: 0.25,
                max: 1.5,
                divisions: 25,
                label: '${(_c.tempoFactor * 100).round()}%',
                onChanged: (v) => setState(() => _c.tempoFactor = v),
              ),
            ),
            SizedBox(width: 120, child: Text('${(_c.tempoFactor * 100).round()}% · ${(_baseBpm * _c.tempoFactor).round()} BPM', textAlign: TextAlign.end)),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('节拍器'),
            value: _c.metronome,
            onChanged: (v) => setState(() => _c.metronome = v),
          ),
          Row(children: [
            const Expanded(child: Text('预备拍')),
            DropdownButton<int>(
              value: _c.countInBeats,
              items: [for (final b in [0, 2, 3, 4, 6, 8]) DropdownMenuItem(value: b, child: Text(b == 0 ? '关闭' : '$b 拍'))],
              onChanged: (v) => setState(() => _c.countInBeats = v ?? 4),
            ),
          ]),
          SectionTitle('段落', trailing: const HelpButton('loop')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('分段练习'),
            subtitle: Text(_c.loop ? '第 ${_range.start.round() + 1}–${_range.end.round() + 1} 小节，循环练习' : '整首曲目'),
            value: _c.loop,
            onChanged: _measures < 2 ? null : (v) => setState(() => _c.loop = v),
          ),
          if (_c.loop && _measures >= 2) ...[
            RangeSlider(
              values: _range,
              min: 0,
              max: (_measures - 1).toDouble(),
              divisions: _measures - 1,
              labels: RangeLabels('${_range.start.round() + 1}', '${_range.end.round() + 1}'),
              onChanged: (v) => setState(() => _range = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('每次重复前都有预备拍'),
              value: _c.countInEachLoop,
              onChanged: (v) => setState(() => _c.countInEachLoop = v),
            ),
          ],
          if (!_c.loop && widget.resumeMeasure > 0 && widget.resumeMeasure < _measures)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('从第 ${widget.resumeMeasure + 1} 小节继续'),
              value: _resume,
              onChanged: (v) => setState(() => _resume = v ?? false),
            ),
          SectionTitle('移调', trailing: const HelpButton('transpose')),
          Row(children: [
            IconButton.outlined(tooltip: '降低一个半音', onPressed: _c.transpose > -12 ? () => setState(() => _c.transpose--) : null, icon: const Icon(Icons.remove)),
            Expanded(child: Text(_c.transpose == 0 ? '原调' : '${_c.transpose > 0 ? '升高' : '降低'} ${_c.transpose.abs()} 个半音', textAlign: TextAlign.center)),
            IconButton.outlined(tooltip: '升高一个半音', onPressed: _c.transpose < 12 ? () => setState(() => _c.transpose++) : null, icon: const Icon(Icons.add)),
          ]),
          const SectionTitle('显示方式', trailing: HelpButton('jianpu')),
          SegmentedButton<PracticeDisplay>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: PracticeDisplay.falling, label: Text('下落'), icon: Icon(Icons.view_week_outlined)),
              ButtonSegment(value: PracticeDisplay.sheet, label: Text('五线谱'), icon: Icon(Icons.queue_music)),
              ButtonSegment(value: PracticeDisplay.numbered, label: Text('简谱'), icon: Icon(Icons.format_list_numbered)),
            ],
            selected: {_display},
            onSelectionChanged: (s) => setState(() => _display = s.first),
          ),
          if (_display == PracticeDisplay.sheet)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('音符内音名（CDEFG）'),
              subtitle: const Text('在五线谱音符头内显示字母；关闭后隐藏'),
              value: app.settings.noteNames,
              onChanged: (v) => app.updateSettings((s) => s.noteNames = v),
            ),
          SectionTitle('听音方式', trailing: HelpButton(_input == InputKind.mic ? 'mic' : 'midi')),
          // A vertical list keeps long labels whole at large text sizes.
          RadioGroup<InputKind>(
            groupValue: _input,
            onChanged: (v) {
              if (v != null) setState(() => _input = v);
            },
            child: Column(children: [
              RadioListTile<InputKind>(
                value: InputKind.midi,
                enabled: midiOk,
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.cable),
                title: const Text('MIDI 键盘'),
                subtitle: Text(midiOk ? '已连接：${app.midi.connected?.name}。可精确识别音高、节奏、松键和踏板。' : '未连接键盘。'),
              ),
              RadioListTile<InputKind>(
                value: InputKind.mic,
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.mic_none),
                title: const Text('麦克风'),
                subtitle: Text(micCal
                    ? '已校准。一次只检测一个音符；不清晰的声音不会被计为错误。'
                    : '尚未校准。校准会检查八度，避免把弹对的音判错。'),
              ),
              const RadioListTile<InputKind>(
                value: InputKind.none,
                contentPadding: EdgeInsets.zero,
                secondary: Icon(Icons.hearing_disabled_outlined),
                title: Text('只听不评'),
                subtitle: Text('乐谱会播放，但不进行评分。'),
              ),
            ]),
          ),
          if (!midiOk || (_input == InputKind.mic && !micCal))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CalibrationScreen(initialInput: _input == InputKind.mic ? InputKind.mic : InputKind.midi))),
                icon: const Icon(Icons.tune),
                label: Text(_input == InputKind.mic ? '校准麦克风' : '连接 MIDI 键盘'),
              ),
            ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () async {
              _c.loopStart = _c.loop ? _range.start.round() : null;
              _c.loopEnd = _c.loop ? _range.end.round() : null;
              final start = _c.loop ? _range.start.round() : (_resume ? widget.resumeMeasure : 0);
              final input = _input == InputKind.midi && !midiOk ? InputKind.none : _input;
              _c.demo = false;
              await app.savePracticePrefs(
                widget.pieceId,
                PracticePrefs.fromConfig(_c, input: input, display: _display),
              );
              if (!context.mounted) return;
              Navigator.pop(context, PracticeRequest(_c, input, _display, start));
            },
            icon: const Icon(Icons.play_arrow),
            label: const Text('开始练习'),
          ),
        ],
      ),
    );
  }
}
