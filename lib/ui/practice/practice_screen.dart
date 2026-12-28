import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/app_state.dart';
import '../../core/model/pitch.dart';
import '../../core/model/score.dart';
import '../../core/model/session.dart';
import '../../core/practice/input_event.dart';
import '../../core/practice/matcher.dart';
import '../../core/practice/practice_engine.dart';
import '../../core/practice/practice_prefs.dart';
import '../../core/practice/timeline.dart';
import '../../core/util/ids.dart';
import '../../services/mic_service.dart';
import '../render/falling_notes.dart';
import '../render/jianpu_view.dart';
import '../render/keyboard.dart';
import '../render/staff_view.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'practice_launcher.dart';

class PracticeScreen extends StatefulWidget {
  final String pieceId;
  final Score score;
  final PracticeRequest request;
  const PracticeScreen({super.key, required this.pieceId, required this.score, required this.request});
  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _FrameNotifier extends ChangeNotifier {
  void tick() => notifyListeners();
}

class _PracticeScreenState extends State<PracticeScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AppState _app;
  late PracticeEngine _engine;
  late final Ticker _ticker;
  final _frame = _FrameNotifier();
  final DateTime _startedAt = DateTime.now();
  final List<StreamSubscription<dynamic>> _subs = [];
  late PracticeDisplay _display = widget.request.display;
  Duration _lastTick = Duration.zero;

  final Set<int> _held = {};
  final Map<int, DateTime> _wrong = {};
  final Map<int, DateTime> _uncertainKeys = {};
  PracticeFeedback? _feedback;
  DateTime _feedbackAt = DateTime(2000);
  EngineState _lastState = EngineState.idle;
  int _lastMeasure = -1;
  bool _midiLost = false;
  bool _finished = false;
  String? _micProblem;

  InputKind get _input => widget.request.input;

  KeyLayout _layout(double w) {
    final lo = (_engine.timeline.notes.isEmpty ? 60 : _engine.timeline.notes.map((n) => n.midi).reduce((a, b) => a < b ? a : b));
    final hi = (_engine.timeline.notes.isEmpty ? 72 : _engine.timeline.notes.map((n) => n.midi).reduce((a, b) => a > b ? a : b));
    final cached = _layoutCache;
    if (cached != null && cached.$1 == w && cached.$2 == lo && cached.$3 == hi) return cached.$4;
    final l = KeyLayout.forNotes([lo, hi], w);
    _layoutCache = (w, lo, hi, l);
    return l;
  }

  (double, int, int, KeyLayout)? _layoutCache;
  PracticeConfig get _cfg => _engine.config;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    WidgetsBinding.instance.addObserver(this);
    final cfg = widget.request.config;
    final timeline = PracticeTimeline.build(widget.score, transpose: cfg.transpose, hands: cfg.hands);
    _engine = PracticeEngine(timeline, cfg, input: _input, sound: _app.audio)..onFeedback = _onFeedback;
    if (widget.request.startMeasure > 0 && !cfg.loop) _engine.seekMeasure(widget.request.startMeasure);
    _ticker = createTicker(_onTick)..start();
    _app.audio.init();
    _attachInput();
    WakelockPlus.enable().catchError((_) {});
  }

  Future<void> _attachInput() async {
    switch (_input) {
      case InputKind.midi:
        _subs.add(_app.midi.notes.listen(_onInputNote));
        _subs.add(_app.midi.pedal.listen(_engine.handlePedal));
        _app.midi.addListener(_onMidiChanged);
      case InputKind.mic:
        final mic = _app.mic..profile = _app.micProfile;
        _subs.add(mic.notes.listen(_onInputNote));
        _subs.add(mic.uncertain.listen((e) {
          _engine.handleUncertain(e);
        }));
        final ok = await mic.start();
        if (!ok && mounted) {
          setState(() => _micProblem = mic.status == MicStatus.denied
              ? '麦克风访问权限已关闭，因此不会评分。请在系统设置中允许访问，或连接 MIDI 键盘。'
              : '麦克风无法启动（${mic.error ?? '未知错误'}）。');
        }
      case InputKind.none:
        break;
    }
  }

  void _onMidiChanged() {
    if (_app.midi.connected == null && !_midiLost) {
      _engine.pause();
      setState(() => _midiLost = true);
    } else if (_app.midi.connected != null && _midiLost) {
      setState(() => _midiLost = false);
    }
  }

  void _onInputNote(InputNoteEvent e) {
    if (e.on) {
      _held.add(e.midi);
    } else {
      _held.remove(e.midi);
    }
    _engine.handleNote(e);
    _frame.tick();
  }

  void _onFeedback(PracticeFeedback f) {
    final now = DateTime.now();
    if (f.midi != null) {
      if (f.kind == FeedbackKind.wrong || f.kind == FeedbackKind.octaveHigh || f.kind == FeedbackKind.octaveLow || f.kind == FeedbackKind.extra) {
        _wrong[f.midi!] = now;
      } else if (f.kind == FeedbackKind.uncertain) {
        _uncertainKeys[f.midi!] = now;
      }
    }
    // Misses are reported at the end of the window; don't let them overwrite fresher feedback.
    if (f.kind == FeedbackKind.notHeard && now.difference(_feedbackAt).inMilliseconds < 400) return;
    _feedback = f;
    _feedbackAt = now;
    final s = _app.settings;
    final negative = !f.isPositive && !f.isNeutral && f.kind != FeedbackKind.notHeard;
    if (s.haptics && negative) HapticFeedback.lightImpact();
    if (s.audioCues && negative) {
      _app.audio.noteOn(33, 50);
      Future<void>.delayed(const Duration(milliseconds: 120), () => _app.audio.noteOff(33));
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt > 0 && dt < 0.25) _engine.tick(dt);
    _frame.tick();
    final m = _engine.currentMeasure;
    if (_engine.state != _lastState || m != _lastMeasure || DateTime.now().difference(_feedbackAt).inMilliseconds < 1200) {
      _lastState = _engine.state;
      _lastMeasure = m;
      if (mounted) setState(() {});
    }
    if (_engine.state == EngineState.finished && !_finished) {
      _finished = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.hidden) {
      _engine.pause();
      _saveResume();
      if (_input == InputKind.mic) _app.mic.stop();
    } else if (state == AppLifecycleState.resumed && _input == InputKind.mic && _micProblem == null) {
      _app.mic.start();
    }
  }

  Future<void> _saveResume() async {
    _rememberPrefs();
    final p = _app.library.byId(widget.pieceId);
    if (p == null) return;
    p.resumeMeasure = _engine.currentMeasure;
    await _app.library.update(p);
  }

  void _rememberPrefs() {
    unawaited(
      _app.savePracticePrefs(
        widget.pieceId,
        PracticePrefs.fromConfig(_cfg, input: _input, display: _display),
      ),
    );
  }

  PracticeSession _session() => _engine.summarize(id: newId('s'), pieceId: widget.pieceId, startedAt: _startedAt);

  Future<void> _finish() async {
    _engine.pause();
    _rememberPrefs();
    final s = _session();
    final atEnd = _engine.state == EngineState.finished;
    await _app.library.recordSession(s,
        measureCount: widget.score.measures.length, resumeMeasure: atEnd ? 0 : _engine.currentMeasure);
    _app.libraryChanged();
    if (mounted) Navigator.of(context).pop(s);
  }

  Future<void> _exit() async {
    final wasRunning = _engine.isRunning;
    _engine.pause();
    if (_engine.realElapsed < 5) {
      await _saveResume();
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('结束本次练习？'),
        content: Text('你已经练习了 ${formatDuration(_engine.realElapsed.round())}。无论怎样选择，当前进度都会保存。'),
        // Three actions don't fit one row on a phone; stack the main one above the other two.
        actions: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton(onPressed: () => Navigator.pop(c, 'end'), child: const Text('查看总结')),
            const SizedBox(height: 4),
            Row(children: [
              TextButton(onPressed: () => Navigator.pop(c, 'discard'), child: const Text('放弃记录')),
              const Spacer(),
              TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: const Text('继续练习')),
            ]),
          ]),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'end':
        _finished = true;
        await _finish();
      case 'discard':
        await _saveResume();
        if (mounted) Navigator.of(context).pop();
      default:
        if (wasRunning) _engine.resume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _app.midi.removeListener(_onMidiChanged);
    if (_input == InputKind.mic) _app.mic.stop();
    _app.audio.allOff();
    WakelockPlus.disable().catchError((_) {});
    _frame.dispose();
    super.dispose();
  }

  // ---- Build -----------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppState>().settings;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            final landscape = c.maxWidth > c.maxHeight;
            final kbHeight = (landscape ? c.maxHeight * 0.24 : c.maxHeight * 0.17).clamp(70.0, 180.0);
            return Column(children: [
              _topBar(landscape),
              if (_midiLost)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: InfoBanner('MIDI 键盘已断开。练习已暂停——请重新连接后按播放。', icon: Icons.link_off, color: SlColors.warn),
                ),
              if (_micProblem != null)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: InfoBanner(_micProblem!, icon: Icons.mic_off, color: SlColors.warn)),
              Expanded(child: Stack(children: [
                Positioned.fill(
                  child: switch (_display) {
                    PracticeDisplay.falling => _falling(settings),
                    PracticeDisplay.sheet => _sheet(settings),
                    PracticeDisplay.numbered => _jianpu(),
                  },
                ),
                _overlays(),
              ])),
              SizedBox(height: kbHeight, child: _keyboard(settings)),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _falling(dynamic settings) {
    final s = _app.settings;
    return CustomPaint(
      painter: FallingNotesPainter(
        repaint: _frame,
        timeline: _engine.timeline,
        position: () => _engine.position,
        layoutFor: _layout,
        results: _engine.matcher.results,
        noteNames: s.noteNames,
        fingers: s.fingerNumbers,
        pedalLane: s.pedalLane,
        effects: s.visualEffects,
        highContrast: s.highContrast,
        brightness: Theme.of(context).brightness,
        loopStart: _cfg.loop ? _engine.rangeStart : null,
        loopEnd: _cfg.loop ? _engine.rangeEnd : null,
      ),
      child: const SizedBox.expand(),
    );
  }

  Widget _sheet(dynamic settings) {
    final s = _app.settings;
    return AnimatedBuilder(
      animation: _frame,
      builder: (_, _) => StaffView(
        score: widget.score,
        cursorTick: _engine.timeline.tempoMap.tickAt(_engine.position),
        highlightMeasure: _engine.currentMeasure,
        outcomes: {for (final e in _engine.matcher.results.entries) e.key: e.value.outcome},
        showPedal: s.pedalLane,
        noteNames: s.noteNames,
        showFingers: s.fingerNumbers,
        transpose: _cfg.transpose,
        scale: 1.15,
      ),
    );
  }

  Widget _jianpu() {
    return AnimatedBuilder(
      animation: _frame,
      builder: (_, _) => JianpuView(
        score: widget.score,
        cursorTick: _engine.timeline.tempoMap.tickAt(_engine.position),
        highlightMeasure: _engine.currentMeasure,
        outcomes: {for (final e in _engine.matcher.results.entries) e.key: e.value.outcome},
        transpose: _cfg.transpose,
        scale: 1.15,
      ),
    );
  }

  Map<int, KeyState> _keyStates() {
    final out = <int, KeyState>{};
    final pos = _engine.position;
    final waiting = _engine.waitingFor;
    final soon = 0.12 * _cfg.tempoFactor;
    for (final n in _engine.timeline.notes) {
      if (n.start > pos + soon) break;
      // Light a key from just before its onset until the written hold ends (never through pedal sustain).
      final inWindow = waiting != null ? waiting.notes.contains(n) : n.start <= pos + soon && n.end > pos;
      if (!inWindow) continue;
      if (n.active) {
        out[n.midi] = KeyState(KeyMark.target, hand: n.hand);
      } else if (_cfg.playOtherHand) {
        out[n.midi] = KeyState(KeyMark.target, hand: n.hand);
      }
    }
    final now = DateTime.now();
    _wrong.removeWhere((_, t) => now.difference(t).inMilliseconds > 600);
    _uncertainKeys.removeWhere((_, t) => now.difference(t).inMilliseconds > 600);
    for (final m in _held) {
      final hand = _engine.timeline.notes.firstWhere((n) => n.midi == m && (n.start - pos).abs() < 1.5,
          orElse: () => ExpectedNote(noteId: '', midi: m, writtenMidi: m, hand: Hand.unassigned, startTick: 0, holdTicks: 0, start: 0, holdSec: 0, soundEnd: 0, measure: 0, finger: null, confidence: 1, verified: true, active: true)).hand;
      out[m] = KeyState(_wrong.containsKey(m) ? KeyMark.wrong : _uncertainKeys.containsKey(m) ? KeyMark.uncertain : KeyMark.played, hand: hand);
    }
    if (_input == InputKind.mic) {
      final cur = _app.mic.currentNote;
      if (cur != null && !out.containsKey(cur)) out[cur] = const KeyState(KeyMark.played);
    }
    return out;
  }

  Widget _keyboard(dynamic settings) {
    final s = _app.settings;
    return AnimatedBuilder(
      animation: _frame,
      builder: (_, _) => Row(children: [
        SizedBox(
          width: kPedalLaneWidth,
          child: _input == InputKind.midi
              ? Tooltip(
                  message: '来自键盘的延音踏板',
                  child: Center(
                    child: Icon(Icons.keyboard_double_arrow_down,
                        color: _app.midi.sustainDown ? SlColors.brass : Theme.of(context).disabledColor, semanticLabel: _app.midi.sustainDown ? '踏板已踩下' : '踏板已抬起'),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: PianoKeyboard(
            layoutFor: _layout,
            states: _keyStates(),
            labels: s.noteNames,
            octaveLabels: s.octaveLabels,
            highContrast: s.highContrast,
          ),
        ),
      ]),
    );
  }

  Widget _overlays() {
    final children = <Widget>[];
    if (_engine.state == EngineState.countIn) {
      children.add(Center(
        child: Semantics(
          liveRegion: true,
          label: '预备拍 ${_engine.countInBeatsLeft + 1}',
          child: Container(
            width: 120,
            height: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.9), shape: BoxShape.circle),
            child: Text('${(_engine.countInBeatsLeft + 1).clamp(1, _cfg.countInBeats)}',
                style: const TextStyle(fontSize: 56, color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ),
      ));
    }
    final fresh = DateTime.now().difference(_feedbackAt).inMilliseconds < 1100;
    if (_feedback != null && fresh && _input != InputKind.none) {
      children.add(Positioned(top: 10, left: 0, right: 0, child: Center(child: _FeedbackChip(_feedback!))));
    }
    if (_engine.state == EngineState.waiting && _engine.waitingFor != null) {
      final names = _engine.waitingFor!.notes.map((n) => Pitch.name(n.midi)).join(' + ');
      children.add(Positioned(
        bottom: 12,
        left: 12,
        right: 12,
        child: Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.hourglass_top, size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text('请弹 $names', style: Theme.of(context).textTheme.titleMedium)),
                if (_engine.canSkip) ...[
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(onPressed: _engine.skip, icon: const Icon(Icons.skip_next), label: const Text('跳过')),
                ],
              ]),
            ),
          ),
        ),
      ));
    }
    if (_engine.state == EngineState.idle || _engine.state == EngineState.paused) {
      children.add(Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
          onPressed: _togglePlay,
          icon: const Icon(Icons.play_arrow, size: 32),
          label: Text(_engine.state == EngineState.paused ? '继续' : '开始', style: const TextStyle(fontSize: 20)),
        ),
      ));
    }
    return Stack(children: children);
  }

  void _togglePlay() {
    if (_engine.isRunning) {
      _engine.pause();
      _saveResume();
    } else {
      if (_midiLost) return;
      _engine.start();
    }
    setState(() {});
  }

  Widget _topBar(bool landscape) {
    final t = Theme.of(context).textTheme;
    final measureCount = _engine.timeline.measureCount;
    final modeLabel = switch (_cfg.mode) {
      PracticeMode.wait => '等待模式',
      PracticeMode.follow => '跟随模式',
      PracticeMode.freePlay => '自由弹奏',
    };
    final title = Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(widget.score.title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(
          [
            '第 ${_engine.currentMeasure + 1} / $measureCount 小节',
            modeLabel,
            if (_cfg.hands != HandsSelection.both) _cfg.hands == HandsSelection.right ? '右手' : '左手',
            if (_cfg.transpose != 0) '移调 ${_cfg.transpose > 0 ? '+' : ''}${_cfg.transpose}',
            if (_cfg.loop) '循环第 ${_cfg.loopStart! + 1}–${_cfg.loopEnd! + 1} 小节',
          ].join(' · '),
          style: t.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ]),
    );
    final controls = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: '上一小节', onPressed: () => setState(_engine.previousMeasure), icon: const Icon(Icons.skip_previous)),
      IconButton.filled(
        tooltip: _engine.isRunning ? '暂停' : '播放',
        iconSize: 30,
        onPressed: _togglePlay,
        icon: Icon(_engine.isRunning ? Icons.pause : Icons.play_arrow),
      ),
      IconButton(tooltip: '下一小节', onPressed: () => setState(_engine.nextMeasure), icon: const Icon(Icons.skip_next)),
      IconButton(tooltip: '从头开始', onPressed: () => setState(_engine.restart), icon: const Icon(Icons.replay)),
      TextButton(
        onPressed: _tempoDialog,
        child: Text('${(_cfg.tempoFactor * 100).round()}%', semanticsLabel: '速度 ${(_cfg.tempoFactor * 100).round()}%'),
      ),
      IconButton(
        tooltip: _cfg.metronome ? '节拍器开' : '节拍器关',
        isSelected: _cfg.metronome,
        onPressed: () {
          setState(() => _cfg.metronome = !_cfg.metronome);
          _rememberPrefs();
        },
        icon: const Icon(Icons.timer_outlined),
        selectedIcon: const Icon(Icons.timer),
      ),
      IconButton(
        tooltip: _cfg.loop ? '分段循环已开启' : '循环某一段',
        isSelected: _cfg.loop,
        onPressed: _loopDialog,
        icon: const Icon(Icons.repeat),
        selectedIcon: const Icon(Icons.repeat_on),
      ),
      PopupMenuButton<PracticeDisplay>(
        tooltip: '显示方式：${_displayLabel(_display)}',
        icon: Icon(_displayIcon(_display)),
        onSelected: _setDisplay,
        itemBuilder: (context) => [
          for (final d in PracticeDisplay.values)
            CheckedPopupMenuItem<PracticeDisplay>(
              value: d,
              checked: _display == d,
              child: Text(_displayLabel(d)),
            ),
        ],
      ),
      IconButton(tooltip: '更多选项', onPressed: _moreSheet, icon: const Icon(Icons.tune)),
    ]);
    final chip = _InputChip(input: _input, app: _app);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: landscape
          ? Row(children: [IconButton(tooltip: '退出练习', onPressed: _exit, icon: const Icon(Icons.close)), title, chip, const SizedBox(width: 8), controls])
          : Column(children: [
              Row(children: [IconButton(tooltip: '退出练习', onPressed: _exit, icon: const Icon(Icons.close)), title, chip]),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: controls),
            ]),
    );
  }

  static String _displayLabel(PracticeDisplay d) => switch (d) {
        PracticeDisplay.falling => '下落音符',
        PracticeDisplay.sheet => '五线谱',
        PracticeDisplay.numbered => '简谱 (12345)',
      };

  static IconData _displayIcon(PracticeDisplay d) => switch (d) {
        PracticeDisplay.falling => Icons.view_week_outlined,
        PracticeDisplay.sheet => Icons.queue_music,
        PracticeDisplay.numbered => Icons.format_list_numbered,
      };

  void _setDisplay(PracticeDisplay value) {
    if (value == _display) return;
    setState(() => _display = value);
    _rememberPrefs();
  }

  Future<void> _tempoDialog() async {
    final base = widget.score.tempos.isEmpty ? 100.0 : widget.score.tempos.first.bpm;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Text('速度', style: Theme.of(c).textTheme.titleMedium),
                const Spacer(),
                Text('${(_cfg.tempoFactor * 100).round()}% · ${(base * _cfg.tempoFactor).round()} BPM'),
                const HelpButton('tempo'),
              ]),
              Slider(
                value: _cfg.tempoFactor,
                min: 0.25,
                max: 1.5,
                divisions: 25,
                label: '${(_cfg.tempoFactor * 100).round()}%',
                onChanged: (v) => set(() => _engine.setTempo(v)),
              ),
              Wrap(spacing: 8, children: [
                for (final p in [0.5, 0.75, 1.0])
                  ActionChip(label: Text('${(p * 100).round()}%'), onPressed: () => set(() => _engine.setTempo(p))),
              ]),
            ]),
          ),
        ),
      ),
    );
    setState(() {});
    _rememberPrefs();
  }

  Future<void> _loopDialog() async {
    final count = _engine.timeline.measureCount;
    if (count < 1) return;
    var range = RangeValues(
      (_cfg.loopStart ?? _engine.currentMeasure).toDouble(),
      (_cfg.loopEnd ?? (_engine.currentMeasure + 1).clamp(0, count - 1)).toDouble(),
    );
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [Text('分段循环', style: Theme.of(c).textTheme.titleMedium), const Spacer(), const HelpButton('loop')]),
              Text('第 ${range.start.round() + 1}–${range.end.round() + 1} 小节'),
              if (count > 1)
                RangeSlider(
                  values: range,
                  min: 0,
                  max: (count - 1).toDouble(),
                  divisions: count - 1,
                  labels: RangeLabels('${range.start.round() + 1}', '${range.end.round() + 1}'),
                  onChanged: (v) => set(() => range = v),
                ),
              Row(children: [
                if (_cfg.loop) TextButton(onPressed: () => Navigator.pop(c, 'off'), child: const Text('关闭循环')),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(c, 'on'), child: const Text('循环这些小节')),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (result == 'on') {
      _engine.setLoop(range.start.round(), range.end.round());
    } else if (result == 'off') {
      _engine.setLoop(null, null, enabled: false);
    }
    setState(() {});
    _rememberPrefs();
  }

  Future<void> _moreSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final s = _app.settings;
        void toggle(void Function() f) {
          _app.updateSettings((_) => f());
          set(() {});
          setState(() {});
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Text('左右手', style: Theme.of(c).textTheme.titleMedium), const HelpButton('hands')]),
              SegmentedButton<HandsSelection>(
                segments: const [
                  ButtonSegment(value: HandsSelection.both, label: Text('双手')),
                  ButtonSegment(value: HandsSelection.right, label: Text('右手')),
                  ButtonSegment(value: HandsSelection.left, label: Text('左手')),
                ],
                selected: {_cfg.hands},
                onSelectionChanged: (v) => set(() => _engine.setHands(v.first)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('播放另一只手'),
                value: _cfg.playOtherHand,
                onChanged: (v) => set(() => _cfg.playOtherHand = v),
              ),
              Row(children: [Text('移调', style: Theme.of(c).textTheme.titleMedium), const HelpButton('transpose')]),
              Row(children: [
                IconButton.outlined(tooltip: '降低一个半音', onPressed: () => set(() => _engine.setTranspose(_cfg.transpose - 1)), icon: const Icon(Icons.remove)),
                Expanded(child: Text(_cfg.transpose == 0 ? '原调' : '${_cfg.transpose > 0 ? '升高' : '降低'} ${_cfg.transpose.abs()} 个半音', textAlign: TextAlign.center)),
                IconButton.outlined(tooltip: '升高一个半音', onPressed: () => set(() => _engine.setTranspose(_cfg.transpose + 1)), icon: const Icon(Icons.add)),
              ]),
              const Divider(height: 24),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('音符内音名（CDEFG）'),
                subtitle: const Text('在五线谱音符头内显示字母；关闭后隐藏'),
                value: s.noteNames,
                onChanged: (v) => toggle(() => s.noteNames = v),
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('琴键上的八度编号'), value: s.octaveLabels, onChanged: (v) => toggle(() => s.octaveLabels = v)),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('指法数字（如果乐谱中有）'), value: s.fingerNumbers, onChanged: (v) => toggle(() => s.fingerNumbers = v)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('踏板轨'),
                secondary: const HelpButton('pedal'),
                value: s.pedalLane,
                onChanged: (v) => toggle(() => s.pedalLane = v),
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('视觉效果'), value: s.visualEffects, onChanged: (v) => toggle(() => s.visualEffects = v)),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('强调第一拍'), value: _cfg.accentDownbeat, onChanged: (v) => set(() => _cfg.accentDownbeat = v)),
              Row(children: [const Expanded(child: Text('播放音量')), SizedBox(width: 180, child: Slider(value: s.playbackVolume, onChanged: (v) => toggle(() => s.playbackVolume = v)))]),
              Row(children: [const Expanded(child: Text('节拍器音量')), SizedBox(width: 180, child: Slider(value: s.metronomeVolume, onChanged: (v) => toggle(() => s.metronomeVolume = v)))]),
              const Divider(height: 24),
              TextButton.icon(onPressed: () => showHelp(c, 'duration'), icon: const Icon(Icons.help_outline), label: const Text('条块、尾巴与踏板轨')),
            ]),
          ),
        );
      }),
    );
    setState(() {});
    _rememberPrefs();
  }
}

class _FeedbackChip extends StatelessWidget {
  final PracticeFeedback f;
  const _FeedbackChip(this.f);
  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (f.kind) {
      FeedbackKind.correct => (Icons.check_circle, SlColors.good),
      FeedbackKind.early => (Icons.fast_rewind, SlColors.warn),
      FeedbackKind.late => (Icons.fast_forward, SlColors.warn),
      FeedbackKind.octaveHigh => (Icons.arrow_upward, SlColors.bad),
      FeedbackKind.octaveLow => (Icons.arrow_downward, SlColors.bad),
      FeedbackKind.wrong || FeedbackKind.extra => (Icons.close, SlColors.bad),
      FeedbackKind.releasedEarly => (Icons.timelapse, SlColors.warn),
      FeedbackKind.notHeard => (Icons.hearing_disabled, SlColors.unsure),
      FeedbackKind.uncertain => (Icons.help_outline, SlColors.unsure),
      FeedbackKind.noisy => (Icons.graphic_eq, SlColors.unsure),
    };
    final text = f.midi != null && f.kind != FeedbackKind.correct ? '${f.label} · ${Pitch.name(f.midi!)}' : f.label;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: Colors.white, size: 20),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

class _InputChip extends StatelessWidget {
  final InputKind input;
  final AppState app;
  const _InputChip({required this.input, required this.app});
  @override
  Widget build(BuildContext context) {
    return switch (input) {
      InputKind.midi => Chip(
          avatar: const Icon(Icons.cable, size: 18),
          label: Text(app.midi.connected?.name ?? 'MIDI 已断开', overflow: TextOverflow.ellipsis),
          visualDensity: VisualDensity.compact,
        ),
      InputKind.mic => ListenableBuilder(
          listenable: app.mic,
          builder: (c, _) {
            final level = (app.mic.level * 8).clamp(0.0, 1.0);
            return Tooltip(
              message: '麦克风：一次识别一个音符。不清晰的声音不会被计为错误。',
              child: Chip(
                avatar: const Icon(Icons.mic, size: 18),
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('麦克风'),
                  const SizedBox(width: 6),
                  SizedBox(width: 36, child: LinearProgressIndicator(value: level, minHeight: 5, borderRadius: BorderRadius.circular(3))),
                ]),
                visualDensity: VisualDensity.compact,
              ),
            );
          },
        ),
      InputKind.none => const Chip(avatar: Icon(Icons.hearing_disabled_outlined, size: 18), label: Text('未开启监听'), visualDensity: VisualDensity.compact),
    };
  }
}
