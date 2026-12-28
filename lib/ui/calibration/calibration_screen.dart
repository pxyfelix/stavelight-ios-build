import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_midi_command/flutter_midi_command.dart' show MidiDevice, MidiDeviceType;
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/model/calibration.dart';
import '../../core/model/pitch.dart';
import '../../core/model/session.dart';
import '../../core/practice/input_event.dart';
import '../../services/mic_service.dart';
import '../../services/midi_service.dart';
import '../render/keyboard.dart';
import '../theme.dart';
import '../widgets/common.dart';

// ---- Pure calibration logic (unit-tested) ---------------------------------------------------------

enum NoiseLevel { quiet, moderate, noisy }

enum ReferenceOutcome { noSignal, unclear, match, octaveOff, wrongNote }

/// Result of listening for one reference note.
class ReferenceCheck {
  final int expected;
  final int? heard;
  final double confidence;
  final ReferenceOutcome outcome;
  const ReferenceCheck(this.expected, this.heard, this.confidence, this.outcome);

  /// How many octaves above (+) or below (−) the expected note the detector heard.
  int get octaveDelta => heard == null ? 0 : ((heard! - expected) / 12).round();

  /// Change to [CalibrationProfile.octaveOffset] that makes the heard note read as expected.
  int get suggestedOctaveChange => -octaveDelta;
}

/// Calibration maths kept free of widgets so it can be unit-tested.
abstract final class CalibrationMath {
  static const middleC = 60;

  /// Below this, a mic detection is "uncertain" and never counts as a success.
  static const minConfidence = 0.6;

  /// Noise-floor RMS thresholds (full scale = 1.0).
  static const quietRms = 0.005;
  static const noisyRms = 0.015;

  static double median(Iterable<double> values) {
    final xs = values.where((v) => v.isFinite).toList()..sort();
    if (xs.isEmpty) return 0;
    final m = xs.length ~/ 2;
    return xs.length.isOdd ? xs[m] : (xs[m - 1] + xs[m]) / 2;
  }

  static NoiseLevel classifyNoise(double rms) =>
      rms < quietRms ? NoiseLevel.quiet : (rms < noisyRms ? NoiseLevel.moderate : NoiseLevel.noisy);

  /// RMS → 0..1 on a log (dB) scale from −60 dBFS to 0 dBFS.
  static double meter(double rms) {
    if (rms <= 0) return 0;
    final db = 20 * math.log(rms) / math.ln10;
    return ((db + 60) / 60).clamp(0.0, 1.0);
  }

  /// Nearest MIDI note to [hz] and its deviation in cents (−50..50).
  static (int, double) nearest(double hz, {double a4 = 440}) {
    final mf = Pitch.midiFromFrequency(hz, a4: a4);
    final n = mf.round();
    return (n, (mf - n) * 100);
  }

  /// Dominant note among heard (midi, confidence) pairs. Confidence is scaled by how much of the
  /// evidence agrees, so flapping between C4 and C5 comes out as uncertain.
  static (int, double)? dominant(Iterable<(int, double)> heard) {
    final weight = <int, double>{};
    final best = <int, double>{};
    var total = 0.0;
    for (final (m, c) in heard) {
      final w = math.max(c, 0.05);
      weight[m] = (weight[m] ?? 0) + w;
      best[m] = math.max(best[m] ?? 0, c);
      total += w;
    }
    if (weight.isEmpty) return null;
    final top = weight.entries.reduce((a, b) => b.value > a.value ? b : a);
    return (top.key, best[top.key]! * (top.value / total));
  }

  static ReferenceCheck checkReference(int expected, int? heard, double confidence, {bool sawSignal = false}) {
    if (heard == null) {
      return ReferenceCheck(expected, null, 0, sawSignal ? ReferenceOutcome.unclear : ReferenceOutcome.noSignal);
    }
    if (confidence < minConfidence) return ReferenceCheck(expected, heard, confidence, ReferenceOutcome.unclear);
    if (heard == expected) return ReferenceCheck(expected, heard, confidence, ReferenceOutcome.match);
    if (Pitch.pitchClass(heard) == Pitch.pitchClass(expected)) {
      return ReferenceCheck(expected, heard, confidence, ReferenceOutcome.octaveOff);
    }
    return ReferenceCheck(expected, heard, confidence, ReferenceOutcome.wrongNote);
  }

  /// Total semitone offset that makes a raw MIDI [raw] from the pressed key read as [expected].
  static int midiCorrection(int raw, {int expected = middleC}) => expected - raw;

  /// Signed number with a real minus sign.
  static String signed(int n) => n > 0 ? '+$n' : (n < 0 ? '−${-n}' : '0');

  static String semitoneLabel(int n) {
    if (n != 0 && n % 12 == 0) {
      final o = n ~/ 12;
      return '${signed(o)} 个八度';
    }
    return '${signed(n)} 个半音';
  }

  static String octaveHint(int midi) {
    if (midi == middleC) return '中央 C';
    final d = midi - middleC;
    if (d % 12 == 0) {
      final o = d.abs() ~/ 12;
      return '${d > 0 ? '高' : '低'}${o == 1 ? '一个八度' : ' $o 个八度'}';
    }
    return '八度 ${Pitch.octaveOf(midi)}';
  }

  static String centsLabel(double cents) {
    final c = cents.round();
    if (c.abs() <= 5) return '音准正确（${signed(c)} 音分）';
    return '${signed(c)} 音分（${c > 0 ? '偏高' : '偏低'}）';
  }
}

// ---- Shared small widgets ---------------------------------------------------------------------------

/// Confidence pill. `null` means an exact MIDI reading.
class ConfidenceBadge extends StatelessWidget {
  final double? confidence;
  const ConfidenceBadge(this.confidence, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = confidence;
    final (icon, color, text) = c == null
        ? (Icons.check_circle, SlColors.good, '精确（MIDI）')
        : c >= 0.8
        ? (Icons.check_circle_outline, SlColors.good, '置信度 ${(c * 100).round()}%')
        : c >= CalibrationMath.minConfidence
        ? (Icons.adjust, SlColors.warn, '置信度 ${(c * 100).round()}%')
        : (Icons.help_outline, SlColors.unsure, '存疑 ${(c * 100).round()}%');
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: Theme.of(context).textTheme.labelLarge)),
          ],
        ),
      ),
    );
  }
}

/// Horizontal log-scale input meter with optional noise-floor and gate markers.
class InputLevelMeter extends StatelessWidget {
  final double level;
  final double? noiseFloor;
  final double? gate;
  const InputLevelMeter({super.key, required this.level, this.noiseFloor, this.gate});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pct = (CalibrationMath.meter(level) * 100).round();
    return Semantics(
      label: '输入电平 $pct%',
      child: SizedBox(
        height: 16,
        width: double.infinity,
        child: CustomPaint(
          painter: _MeterPainter(
            value: CalibrationMath.meter(level),
            floor: noiseFloor == null ? null : CalibrationMath.meter(noiseFloor!),
            gate: gate == null ? null : CalibrationMath.meter(gate!),
            track: scheme.surfaceContainerHighest,
            fill: gate != null && level >= gate! ? scheme.primary : scheme.primary.withValues(alpha: 0.45),
            marker: scheme.onSurface,
            floorColor: SlColors.warn,
          ),
        ),
      ),
    );
  }
}

class _MeterPainter extends CustomPainter {
  final double value;
  final double? floor;
  final double? gate;
  final Color track, fill, marker, floorColor;
  _MeterPainter({
    required this.value,
    this.floor,
    this.gate,
    required this.track,
    required this.fill,
    required this.marker,
    required this.floorColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, r), Paint()..color = track);
    if (value > 0) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width * value, size.height), r), Paint()..color = fill);
    }
    void tick(double? v, Color c) {
      if (v == null) return;
      final x = size.width * v;
      canvas.drawLine(
        Offset(x, -2),
        Offset(x, size.height + 2),
        Paint()
          ..color = c
          ..strokeWidth = 2,
      );
    }

    tick(floor, floorColor);
    tick(gate, marker);
  }

  @override
  bool shouldRepaint(_MeterPainter old) => old.value != value || old.floor != floor || old.gate != gate || old.fill != fill;
}

/// Calibration status label for a saved profile.
(String, IconData, Color) calibrationStatus(CalibrationProfile? p, {bool dirty = false}) {
  if (p == null || p.calibratedAt == null) return ('未校准', Icons.radio_button_unchecked, SlColors.unsure);
  if (dirty || !p.confirmed) return ('需要确认', Icons.error_outline, SlColors.warn);
  return ('已于 ${formatDate(p.calibratedAt!)} 校准', Icons.verified, SlColors.good);
}

/// Scrollable panel body, centred and width-limited for tablets/landscape. The [header] stays pinned
/// above the list when there is room, otherwise it scrolls with the content.
class _PanelList extends StatelessWidget {
  final Widget header;
  final List<Widget> children;
  const _PanelList({required this.header, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final side = math.max(16.0, (c.maxWidth - 720) / 2);
      final pin = c.maxHeight >= 560;
      final list = ListView(
        padding: EdgeInsets.fromLTRB(side, pin ? 12 : 4, side, 32),
        children: [
          if (!pin) ...[header, const SizedBox(height: 12)],
          ...children,
        ],
      );
      if (!pin) return list;
      return Column(
        children: [
          Padding(padding: EdgeInsets.fromLTRB(side, 4, side, 0), child: header),
          Expanded(child: list),
        ],
      );
    },
  );
}

class _StatusCard extends StatelessWidget {
  final String input;
  final int? note;
  final double? confidence;
  final bool exact;
  final String placeholder;
  final (String, IconData, Color) status;
  const _StatusCard({
    required this.input,
    required this.note,
    required this.status,
    this.confidence,
    this.exact = false,
    this.placeholder = '尚未收到音符',
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final n = note;
    final uncertain = !exact && confidence != null && confidence! < CalibrationMath.minConfidence;
    final noteText = n == null ? '—' : '${Pitch.name(n)}${uncertain ? '?' : ''}';
    return Semantics(
      container: true,
      label:
          '输入状态。$input。${n == null ? placeholder : '检测到 ${Pitch.spokenName(n)}${uncertain ? '，不确定' : ''}'}。${status.$1}',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 24,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      noteText,
                      style: t.displayMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: uncertain ? SlColors.unsure : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    Text(n == null ? placeholder : CalibrationMath.octaveHint(n), style: t.bodyMedium),
                  ],
                ),
              ),
              ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(input, style: t.titleSmall),
                    const SizedBox(height: 4),
                    Text(n == null ? '八度 —' : '八度 ${Pitch.octaveOf(n)}', style: t.bodyMedium),
                    const SizedBox(height: 6),
                    if (n != null) ConfidenceBadge(exact ? null : confidence),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(status.$2, size: 18, color: status.$3),
                        const SizedBox(width: 6),
                        Flexible(child: Text(status.$1, style: t.labelLarge)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Bullet(this.icon, this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// Labelled −/+ stepper with 48dp targets.
class _Stepper extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  const _Stepper({required this.label, required this.value, required this.unit, this.onMinus, this.onPlus});

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '$label $value',
    child: Row(
      children: [
        Expanded(child: Text(label, style: Theme.of(context).textTheme.bodyLarge)),
        IconButton.outlined(tooltip: '降低$unit', onPressed: onMinus, icon: const Icon(Icons.remove)),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 56),
          child: Text(value, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        ),
        IconButton.outlined(tooltip: '升高$unit', onPressed: onPlus, icon: const Icon(Icons.add)),
      ],
    ),
  );
}

// ---- Screen -------------------------------------------------------------------------------------------

/// Input setup: connect/test a MIDI keyboard or calibrate the microphone so a correct pitch is never
/// judged as the wrong octave.
class CalibrationScreen extends StatefulWidget {
  final InputKind? initialInput;
  const CalibrationScreen({super.key, this.initialInput});

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  late InputKind _kind;

  @override
  void initState() {
    super.initState();
    final pref = context.read<AppState>().settings.preferredInput;
    _kind = switch (widget.initialInput) {
      InputKind.mic => InputKind.mic,
      InputKind.midi => InputKind.midi,
      _ => pref == 'mic' ? InputKind.mic : InputKind.midi,
    };
  }

  void _select(InputKind k) => setState(() => _kind = k);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('输入设置'), actions: [HelpButton(_kind == InputKind.mic ? 'mic' : 'midi', size: 24)]),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<InputKind>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(48, 52))),
                    segments: const [
                      ButtonSegment(value: InputKind.midi, icon: Icon(Icons.piano), label: Text('MIDI 键盘')),
                      ButtonSegment(value: InputKind.mic, icon: Icon(Icons.mic_none), label: Text('麦克风')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => _select(s.first),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _kind == InputKind.midi
                  ? _MidiPanel(key: const ValueKey('midi'), onUseMic: () => _select(InputKind.mic))
                  : _MicPanel(key: const ValueKey('mic'), onUseMidi: () => _select(InputKind.midi)),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- MIDI -------------------------------------------------------------------------------------------

class _MidiPanel extends StatefulWidget {
  final VoidCallback onUseMic;
  const _MidiPanel({super.key, required this.onUseMic});

  @override
  State<_MidiPanel> createState() => _MidiPanelState();
}

class _MidiPanelState extends State<_MidiPanel> {
  StreamSubscription<InputNoteEvent>? _testSub;
  bool _testing = false;
  int? _testRaw;
  String? _saveMessage;

  @override
  void dispose() {
    _testSub?.cancel();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _saveMessage = '出了点问题：$e');
    }
  }

  Future<void> _scanBluetooth(MidiService midi) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.bluetooth_searching),
        title: const Text('扫描蓝牙 MIDI'),
        content: const Text(
          '你的手机接下来会请求蓝牙权限，以便 Stavelight 查找附近的 MIDI 键盘。'
          '请先打开键盘的蓝牙 MIDI 模式。扫描大约需要 8 秒。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('暂不')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('继续')),
        ],
      ),
    );
    if (ok == true) await _guard(midi.scanBluetooth);
  }

  void _startTest(AppState app) {
    final midi = app.midi;
    _testSub?.cancel();
    setState(() {
      _testing = true;
      _testRaw = null;
      _saveMessage = null;
    });
    _testSub = midi.notes.listen((e) {
      if (!e.on || !mounted) return;
      final raw = e.midi - (midi.profile?.totalOffset ?? 0); // MidiService applies midi.profile
      _testSub?.cancel();
      _testSub = null;
      setState(() {
        _testing = false;
        _testRaw = raw;
      });
      final d = midi.connected;
      if (d != null && app.midiProfile(d.name).correct(raw) == CalibrationMath.middleC) _save(app, d);
    });
  }

  void _cancelTest() {
    _testSub?.cancel();
    _testSub = null;
    setState(() => _testing = false);
  }

  Future<void> _save(AppState app, MidiDevice d) => _guard(() async {
    await app.saveCalibration(app.midiProfile(d.name)..confirmed = true);
    if (mounted) setState(() => _saveMessage = '已为 ${d.name} 保存。');
  });

  void _applyCorrection(AppState app, MidiDevice d, int raw) {
    final p = app.midiProfile(d.name)
      ..octaveOffset = 0
      ..semitoneOffset = CalibrationMath.midiCorrection(raw);
    setState(() {});
    _save(app, d).then((_) {
      if (mounted) setState(() => _saveMessage = '已为 ${d.name} 保存校正 ${CalibrationMath.semitoneLabel(p.totalOffset)}。');
    });
  }

  void _manual(AppState app, MidiDevice d, {int octave = 0, int semis = 0}) {
    final p = app.midiProfile(d.name);
    p.octaveOffset = (p.octaveOffset + octave).clamp(-4, 4);
    p.semitoneOffset = (p.semitoneOffset + semis).clamp(-24, 24);
    setState(() {});
    _save(app, d);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return ListenableBuilder(listenable: app.midi, builder: (context, _) => _build(context, app, app.midi));
  }

  Widget _build(BuildContext context, AppState app, MidiService midi) {
    final t = Theme.of(context).textTheme;
    final device = midi.connected;
    final saved = device == null ? null : app.calibrations['midi:${device.name}'];
    final status = device == null ? ('未连接键盘', Icons.link_off, SlColors.unsure) : calibrationStatus(saved);
    final unavailable = midi.status == MidiStatus.unavailable;

    return _PanelList(
      header: _StatusCard(
        input: device == null ? 'MIDI 键盘' : 'MIDI · ${device.name}',
        note: device == null ? null : midi.lastNote,
        exact: true,
        placeholder: device == null ? '请连接键盘' : '请按任意琴键',
        status: status,
      ),
      children: [
        const InfoBanner(
          'MIDI 是最精确的输入方式：它能准确报告你按下了哪个键、何时松开，'
          '以及延音踏板。它不会使用麦克风。',
          icon: Icons.verified_outlined,
        ),
        if (unavailable) ...[
          const SizedBox(height: 12),
          InfoBanner(
            '此设备上的 MIDI 暂时不可用。你仍然可以使用麦克风。',
            icon: Icons.portable_wifi_off,
            color: SlColors.warn,
            action: TextButton(onPressed: widget.onUseMic, child: const Text('改用麦克风')),
          ),
          if (midi.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text('详细信息：${midi.error}', style: t.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
        ] else if (midi.error != null) ...[
          const SizedBox(height: 12),
          InfoBanner(midi.error!, icon: Icons.error_outline, color: SlColors.bad),
        ],
        if (midi.status == MidiStatus.disconnected) ...[
          const SizedBox(height: 12),
          InfoBanner(
            '键盘已断开——请重新连接，或选择其他输入方式。',
            icon: Icons.usb_off,
            color: SlColors.warn,
            action: TextButton(onPressed: widget.onUseMic, child: const Text('改用麦克风')),
          ),
        ],
        SectionTitle('设备', trailing: HelpButton('midi')),
        _devices(context, midi),
        if (device != null) ...[
          SectionTitle('实时输入'),
          _live(context, midi),
          SectionTitle('按键测试'),
          _keyTest(context, app, midi, device),
          SectionTitle('手动校正'),
          _manualCard(context, app, device),
        ],
      ],
    );
  }

  Widget _devices(BuildContext context, MidiService midi) {
    final t = Theme.of(context).textTheme;
    final scanning = midi.status == MidiStatus.scanning;
    final connecting = midi.status == MidiStatus.connecting;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (scanning || connecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(scanning ? '正在查找蓝牙 MIDI 键盘…' : '正在连接…', style: t.bodyMedium),
                  ],
                ),
              ),
            if (midi.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '未找到 MIDI 设备。请通过 USB 连接键盘（安卓设备可能需要 OTG 转接头），'
                  '然后点击“刷新”——或扫描蓝牙 MIDI 键盘。',
                  style: t.bodyMedium,
                ),
              )
            else
              for (final d in midi.devices) _deviceTile(context, midi, d, busy: scanning || connecting),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: scanning ? null : () => _guard(midi.refresh),
                    icon: const Icon(Icons.refresh),
                    label: const Text('刷新'),
                  ),
                  OutlinedButton.icon(
                    onPressed: scanning ? null : () => _scanBluetooth(midi),
                    icon: const Icon(Icons.bluetooth_searching),
                    label: const Text('扫描蓝牙 MIDI'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _deviceTile(BuildContext context, MidiService midi, MidiDevice d, {required bool busy}) {
    final isConnected = midi.connected?.id == d.id;
    final (icon, kind) = switch (d.type) {
      MidiDeviceType.ble => (Icons.bluetooth, '蓝牙'),
      MidiDeviceType.serial => (Icons.usb, 'USB / 有线'),
      MidiDeviceType.network => (Icons.lan, '网络'),
      _ => (Icons.piano, 'MIDI'),
    };
    return ListTile(
      minTileHeight: 64,
      leading: Icon(icon),
      title: Text(d.name.isEmpty ? '未命名设备' : d.name),
      subtitle: Text(isConnected ? '$kind · 已连接' : kind),
      trailing: isConnected
          ? OutlinedButton(onPressed: busy ? null : () => _guard(() async => midi.disconnect()), child: const Text('断开连接'))
          : FilledButton.tonal(onPressed: busy ? null : () => _guard(() async => midi.connect(d)), child: const Text('连接')),
    );
  }

  Widget _live(BuildContext context, MidiService midi) {
    final t = Theme.of(context).textTheme;
    final held = midi.held.toSet();
    final last = midi.lastNote;
    Widget fact(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.labelMedium),
        Text(value, style: t.titleMedium),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 24,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                fact('最近音符', last == null ? '—' : '${Pitch.name(last)}（$last）'),
                fact('原始音符编号', midi.lastRawNote?.toString() ?? '—'),
                fact('力度', last == null ? '—' : '${midi.lastVelocity}'),
                Semantics(
                  label: midi.sustainDown ? '延音踏板已踩下' : '延音踏板已抬起',
                  excludeSemantics: true,
                  child: Chip(
                    avatar: Icon(midi.sustainDown ? Icons.arrow_downward : Icons.arrow_upward, size: 18),
                    label: Text(midi.sustainDown ? '踏板已踩下' : '踏板已抬起'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 110,
              child: PianoKeyboard(
                layoutFor: (w) => KeyLayout.forNotes({...held, CalibrationMath.middleC}, w, minSpan: 24),
                states: {for (final n in held) n: const KeyState(KeyMark.played)},
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keyTest(BuildContext context, AppState app, MidiService midi, MidiDevice device) {
    final t = Theme.of(context).textTheme;
    final raw = _testRaw;
    final profile = app.calibrations['midi:${device.name}'];
    final offset = profile?.totalOffset ?? 0;
    final children = <Widget>[
      Text('请弹中央 C——键盘正中间附近的那一个 C。', style: t.titleMedium),
      const SizedBox(height: 4),
      Text('这用来检查键盘发送的音符编号是否符合 Stavelight 的预期。', style: t.bodyMedium),
      const SizedBox(height: 12),
    ];
    if (_testing) {
      children.add(
        Row(
          children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 12),
            Expanded(child: Text('等待按键…', style: t.bodyLarge)),
            TextButton(onPressed: _cancelTest, child: const Text('取消')),
          ],
        ),
      );
    } else if (raw == null) {
      children.add(
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () => _startTest(app),
            icon: const Icon(Icons.play_arrow),
            label: const Text('开始按键测试'),
          ),
        ),
      );
    } else if (raw + offset == CalibrationMath.middleC) {
      children.addAll([
        InfoBanner(
          raw == CalibrationMath.middleC
              ? '检测到中央 C（60）。你的键盘发送的是标准音符编号。'
              : '应用你的校正后检测到中央 C（${CalibrationMath.semitoneLabel(offset)}）。原始音符为 ${Pitch.name(raw)}（$raw）。',
          icon: Icons.check_circle,
          color: SlColors.good,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: () => _startTest(app), child: const Text('再测一次')),
        ),
      ]);
    } else {
      final needed = CalibrationMath.midiCorrection(raw);
      final far = needed.abs() > 24;
      children.addAll([
        Semantics(
          liveRegion: true,
          child: Text('检测到 ${Pitch.name(raw)}（$raw）', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 4),
        Text(
          far
              ? '这离中央 C 太远了——你可能按了别的键。请再试一次，按最靠近中间的 C。'
              : '如果你按的是中央 C，键盘可能设置了移调或不同的八度'
                    '（很多键盘都有 Transpose 或 Octave 按钮）。请在键盘上修正，或让 Stavelight 自动校正。',
          style: t.bodyMedium,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: () => _applyCorrection(app, device, raw),
              child: Text('应用校正（${CalibrationMath.semitoneLabel(needed)}）'),
            ),
            OutlinedButton(onPressed: () => _startTest(app), child: const Text('我按的是别的键')),
          ],
        ),
      ]);
    }
    if (_saveMessage != null) {
      children.addAll([const SizedBox(height: 8), Text(_saveMessage!, style: t.bodySmall)]);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }

  Widget _manualCard(BuildContext context, AppState app, MidiDevice device) {
    final p = app.calibrations['midi:${device.name}'];
    final oct = p?.octaveOffset ?? 0;
    final semi = p?.semitoneOffset ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '整体移动这个键盘的所有音符。更改会立即生效并自动保存。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            _Stepper(
              label: '八度',
              value: CalibrationMath.signed(oct),
              unit: '八度',
              onMinus: () => _manual(app, device, octave: -1),
              onPlus: () => _manual(app, device, octave: 1),
            ),
            _Stepper(
              label: '半音',
              value: CalibrationMath.signed(semi),
              unit: '半音',
              onMinus: () => _manual(app, device, semis: -1),
              onPlus: () => _manual(app, device, semis: 1),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: oct == 0 && semi == 0 ? null : () => _manual(app, device, octave: -oct, semis: -semi),
                child: const Text('重置为不校正'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Microphone -------------------------------------------------------------------------------------

enum _MicStep { noise, reference, done }

class _MicPanel extends StatefulWidget {
  final VoidCallback onUseMidi;
  const _MicPanel({super.key, required this.onUseMidi});

  @override
  State<_MicPanel> createState() => _MicPanelState();
}

class _MicPanelState extends State<_MicPanel> with WidgetsBindingObserver {
  static const _refs = [60, 72];
  static const _noiseTicks = 56; // × 50 ms ≈ 2.8 s, first 6 ticks discarded

  late final AppState _app;
  late CalibrationProfile _draft;
  MicService? _mic; // created only when the user taps start (constructing it touches the plugin)
  bool _started = false;
  bool _paused = false;
  bool _dirty = false;

  final _checklist = <String, bool>{
    '安静的房间': false,
    '手机靠近钢琴': false,
    '一次只弹一个音符': false,
    '校准时不要踩踏板': false,
  };

  _MicStep _step = _MicStep.noise;
  Timer? _noiseTimer;
  final List<double> _noiseSamples = [];
  double _noiseProgress = 0;
  double? _noiseFloor;

  int _refIndex = 0;
  final _confirmed = [false, false];
  bool _listening = false;
  ReferenceCheck? _result;
  final List<InputNoteEvent> _heard = [];
  int _uncertainCount = 0;
  Timer? _refTimeout;
  Timer? _settle;
  Timer? _arm;
  bool _armed = false;
  String? _notice;

  StreamSubscription<InputNoteEvent>? _noteSub;
  StreamSubscription<InputUncertainEvent>? _uncSub;
  InputNoteEvent? _last;

  static CalibrationProfile _copy(CalibrationProfile p) => CalibrationProfile.fromJson(p.toJson());

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _draft = _copy(_app.micProfile);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimers();
    _noteSub?.cancel();
    _uncSub?.cancel();
    final mic = _mic;
    if (mic != null) {
      mic.profile = _app.micProfile; // discard unsaved draft; the service is shared with practice
      _stopMic(mic);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Not on `inactive`: permission prompts and the app switcher pass through it.
    if ((state == AppLifecycleState.paused || state == AppLifecycleState.hidden) && (_mic?.isListening ?? false)) {
      _cancelTimers();
      setState(() {
        _paused = true;
        _listening = false;
      });
      _stopMic(_mic!);
    }
  }

  void _stopMic(MicService mic) => unawaited(mic.stop().catchError((Object _) {}));

  void _cancelTimers() {
    _noiseTimer?.cancel();
    _noiseTimer = null;
    _cancelRefTimers();
  }

  void _cancelRefTimers() {
    _refTimeout?.cancel();
    _settle?.cancel();
    _arm?.cancel();
    _refTimeout = null;
    _settle = null;
    _arm = null;
  }

  Future<void> _startMic() async {
    final mic = _mic ??= _app.mic;
    mic.profile = _draft;
    _noteSub ??= mic.notes.listen(_onNote);
    _uncSub ??= mic.uncertain.listen((_) {
      if (_listening) _uncertainCount++;
    });
    setState(() {
      _started = true;
      _paused = false;
    });
    var ok = false;
    try {
      ok = await mic.start();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() {});
      return;
    }
    switch (_step) {
      case _MicStep.noise:
        _startNoise();
      case _MicStep.reference:
        _startReference();
      case _MicStep.done:
        setState(() {});
    }
  }

  Future<void> _openSettings() async {
    try {
      await openAppSettings();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('请打开手机的系统设置，为 Stavelight 开启麦克风权限。')));
      }
    }
  }

  void _startNoise() {
    _cancelTimers();
    _noiseSamples.clear();
    setState(() {
      _step = _MicStep.noise;
      _noiseFloor = null;
      _noiseProgress = 0;
    });
    var ticks = 0;
    _noiseTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final mic = _mic;
      if (mic == null || !mic.isListening || !mounted) return;
      ticks++;
      if (ticks > 6) _noiseSamples.add(mic.level); // let the smoothed meter settle first
      if (ticks >= _noiseTicks) {
        t.cancel();
        final floor = CalibrationMath.median(_noiseSamples);
        _draft.noiseFloor = floor;
        _dirty = true;
        setState(() {
          _noiseFloor = floor;
          _noiseProgress = 1;
        });
      } else {
        setState(() => _noiseProgress = ticks / _noiseTicks);
      }
    });
  }

  void _startReference() {
    _cancelRefTimers();
    _heard.clear();
    _uncertainCount = 0;
    setState(() {
      _step = _MicStep.reference;
      _listening = true;
      _result = null;
    });
    _armed = false;
    // Ignore the tail of the previous note (or the button tap) for a moment.
    _arm = Timer(const Duration(milliseconds: 400), () => _armed = true);
    _refTimeout = Timer(const Duration(seconds: 8), _finishReference);
  }

  void _onNote(InputNoteEvent e) {
    if (!mounted || !e.on) return;
    setState(() => _last = e);
    if (!_listening || !_armed) return;
    _heard.add(e);
    _settle ??= Timer(const Duration(milliseconds: 900), _finishReference);
  }

  void _finishReference() {
    _cancelRefTimers();
    if (!mounted || !_listening) return;
    final d = CalibrationMath.dominant(_heard.map((e) => (e.midi, e.confidence)));
    setState(() {
      _listening = false;
      _result = CalibrationMath.checkReference(_refs[_refIndex], d?.$1, d?.$2 ?? 0, sawSignal: _uncertainCount > 0);
    });
  }

  void _confirmYes() {
    _confirmed[_refIndex] = true;
    if (_refIndex == 0) {
      setState(() {
        _refIndex = 1;
        _notice = null;
      });
      _startReference();
    } else {
      _finish();
    }
  }

  void _adjustOctave(int delta) {
    _draft.octaveOffset = (_draft.octaveOffset + delta).clamp(-3, 3);
    _dirty = true;
    _notice = null;
    if (_refIndex == 1 && _confirmed[0]) {
      // A single offset must work for both notes, so middle C has to be re-checked.
      _confirmed[0] = false;
      _refIndex = 0;
      _notice = '八度校正已更改——我们先重新检查中央 C。';
    }
    if (_mic?.isListening ?? false) {
      _startReference();
    } else {
      setState(() {});
    }
  }

  Future<void> _finish() async {
    _draft.confirmed = true;
    try {
      await _app.saveCalibration(_draft);
      await _app.updateSettings((s) => s.preferredInput = 'mic');
    } catch (e) {
      if (mounted) setState(() => _notice = '无法保存校准：$e');
      return;
    }
    if (!mounted) return;
    _draft = _copy(_app.micProfile);
    _mic?.profile = _draft;
    setState(() {
      _step = _MicStep.done;
      _dirty = false;
      _notice = null;
    });
  }

  void _recalibrate() {
    _confirmed.fillRange(0, 2, false);
    _refIndex = 0;
    _result = null;
    _notice = null;
    if (_mic?.isListening ?? false) {
      _startNoise();
    } else {
      setState(() => _step = _MicStep.noise);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mic = _mic;
    if (mic == null) return _build(context, null);
    return ListenableBuilder(listenable: mic, builder: (context, _) => _build(context, mic));
  }

  Widget _build(BuildContext context, MicService? mic) {
    context.watch<AppState>(); // refresh saved-status after saveCalibration
    final saved = _app.calibrations['mic'];
    final note = mic?.currentNote ?? _last?.midi;
    return _PanelList(
      header: _StatusCard(
        input: '麦克风',
        note: note,
        confidence: _last?.confidence,
        placeholder: mic?.isListening ?? false ? '正在聆听…' : '麦克风已关闭',
        status: calibrationStatus(saved, dirty: _dirty && saved?.calibratedAt != null),
      ),
      children: [
        ..._body(context, mic),
        SectionTitle('音准与灵敏度'),
        _tuningCard(context, mic),
        SectionTitle('局限性', trailing: HelpButton('mic')),
        _limitations(context),
      ],
    );
  }

  List<Widget> _body(BuildContext context, MicService? mic) {
    final t = Theme.of(context).textTheme;
    final useMidi = TextButton.icon(onPressed: widget.onUseMidi, icon: const Icon(Icons.piano), label: const Text('改用 MIDI'));
    if (!_started || mic == null) return [_intro(context, useMidi)];
    if (_paused || (mic.status == MicStatus.off && _started)) {
      return [
        const InfoBanner(
          '麦克风已暂停。离开此页面或应用进入后台时，它会自动停止。',
          icon: Icons.pause_circle_outline,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(onPressed: _startMic, icon: const Icon(Icons.mic), label: const Text('继续')),
            useMidi,
          ],
        ),
      ];
    }
    switch (mic.status) {
      case MicStatus.requesting:
        return [
          Row(
            children: [
              const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 12),
              Expanded(child: Text('正在等待麦克风权限…', style: t.bodyLarge)),
            ],
          ),
        ];
      case MicStatus.denied:
        return [
          const InfoBanner(
            '麦克风访问权限已关闭，Stavelight 无法听到你的钢琴。音频只会在本机实时分析——'
            '绝不会录制或上传。请在系统设置中允许使用麦克风，然后返回并点击“重试”。',
            icon: Icons.mic_off,
            color: SlColors.warn,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(onPressed: _openSettings, icon: const Icon(Icons.settings), label: const Text('打开系统设置')),
              OutlinedButton(onPressed: _startMic, child: const Text('重试')),
              useMidi,
            ],
          ),
        ];
      case MicStatus.error:
        return [
          InfoBanner(
            '麦克风无法启动${mic.error == null ? '' : '（${mic.error}）'}。',
            icon: Icons.error_outline,
            color: SlColors.bad,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(onPressed: _startMic, child: const Text('重试')),
              useMidi,
            ],
          ),
        ];
      case MicStatus.off:
      case MicStatus.listening:
        break;
    }
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('输入电平', style: t.labelLarge),
              const SizedBox(height: 8),
              InputLevelMeter(level: mic.level, noiseFloor: _draft.noiseFloor > 0 ? _draft.noiseFloor : null, gate: mic.tracker.gate),
              const SizedBox(height: 6),
              Text('橙线：房间噪声 · 深色线：会被忽略的最强声音', style: t.bodySmall),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      switch (_step) {
        _MicStep.noise => _noiseCard(context, useMidi),
        _MicStep.reference => _referenceCard(context, useMidi),
        _MicStep.done => _doneCard(context),
      },
    ];
  }

  Widget _intro(BuildContext context, Widget useMidi) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.mic_none, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text('为什么使用麦克风？', style: t.titleMedium)),
                HelpButton('mic'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '没有 MIDI 键盘时，Stavelight 会通过聆听钢琴来判断你弹了哪个音。'
              '校准会检查它能否在你的房间中听出正确的八度。',
            ),
            const SizedBox(height: 8),
            const _Bullet(Icons.lock_outline, '音频只会在本机实时分析，绝不会录制、保存或上传。'),
            const SizedBox(height: 8),
            Text('开始之前', style: t.titleSmall),
            for (final item in _checklist.keys)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _checklist[item],
                onChanged: (v) => setState(() => _checklist[item] = v ?? false),
                title: Text(item),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            const SizedBox(height: 8),
            Semantics(
              hint: '手机会请求麦克风权限',
              child: FilledButton.icon(onPressed: _startMic, icon: const Icon(Icons.mic), label: const Text('开始麦克风检查')),
            ),
            const SizedBox(height: 4),
            Text('手机会请求麦克风权限。', style: t.bodySmall, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Center(child: useMidi),
          ],
        ),
      ),
    );
  }

  Widget _noiseCard(BuildContext context, Widget useMidi) {
    final t = Theme.of(context).textTheme;
    final floor = _noiseFloor;
    final level = floor == null ? null : CalibrationMath.classifyNoise(floor);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('第 1 步，共 2 步 · 噪声检查', style: t.labelLarge),
            const SizedBox(height: 4),
            Text(floor == null ? '请保持安静片刻' : '房间噪声已测量', style: t.headlineSmall),
            const SizedBox(height: 8),
            if (floor == null) ...[
              const Text('Stavelight 正在测量你房间的背景声音。请先不要弹奏。'),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _noiseProgress, semanticsLabel: '正在测量房间噪声'),
            ] else ...[
              switch (level!) {
                NoiseLevel.quiet => const InfoBanner('安静的房间——有利于检测。', icon: Icons.check_circle, color: SlColors.good),
                NoiseLevel.moderate => const InfoBanner(
                  '有一些背景噪声。检测应该可以正常工作；每个音符请弹得清晰有力。',
                  icon: Icons.hearing,
                  color: SlColors.warn,
                ),
                NoiseLevel.noisy => const InfoBanner(
                  '房间太吵——检测可能不可靠。请换到更安静的位置、把手机靠近钢琴，或使用 MIDI。',
                  icon: Icons.warning_amber,
                  color: SlColors.bad,
                ),
              },
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(onPressed: _startReference, child: Text(level == NoiseLevel.noisy ? '仍然继续' : '继续')),
                  OutlinedButton(onPressed: _startNoise, child: const Text('重新测量')),
                  useMidi,
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _referenceCard(BuildContext context, Widget useMidi) {
    final t = Theme.of(context).textTheme;
    final expected = _refs[_refIndex];
    final r = _result;
    final children = <Widget>[
      Text('第 2 步，共 2 步 · 参考音', style: t.labelLarge),
      const SizedBox(height: 4),
      Text(_refIndex == 0 ? '请弹中央 C（C4）' : '请弹 C5（高一个八度）', style: t.headlineSmall),
      const SizedBox(height: 4),
      Text(
        _refIndex == 0
            ? '键盘中间附近的那一个 C。请有力地弹一次，并让它自然延音。'
            : '中央 C 往上的下一个 C——即向右数八个白键。请有力地弹一次。',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (var i = 0; i < _refs.length; i++)
            Chip(
              avatar: Icon(
                _confirmed[i] ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 18,
                color: _confirmed[i] ? SlColors.good : null,
              ),
              label: Text('${Pitch.name(_refs[i])}${_confirmed[i] ? ' 已确认' : ''}'),
            ),
        ],
      ),
      if (_notice != null) ...[const SizedBox(height: 8), InfoBanner(_notice!, icon: Icons.info_outline)],
      const SizedBox(height: 12),
    ];

    if (_listening) {
      children.add(
        Row(
          children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 12),
            Expanded(child: Text('正在聆听…', style: t.titleMedium)),
          ],
        ),
      );
    } else if (r != null) {
      children.add(Semantics(liveRegion: true, child: _resultView(context, r, expected)));
    }

    children.addAll([
      const Divider(height: 32),
      _Stepper(
        label: '调整八度',
        value: CalibrationMath.signed(_draft.octaveOffset),
        unit: '八度',
        onMinus: () => _adjustOctave(-1),
        onPlus: () => _adjustOctave(1),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(onPressed: _startReference, icon: const Icon(Icons.replay), label: const Text('再测一次')),
          useMidi,
        ],
      ),
    ]);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    );
  }

  Widget _resultView(BuildContext context, ReferenceCheck r, int expected) {
    final t = Theme.of(context).textTheme;
    final heard = r.heard;
    Widget heardLine() => Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('听到 ${Pitch.name(heard!)}', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        Text('八度 ${Pitch.octaveOf(heard)}', style: t.bodyMedium),
        ConfidenceBadge(r.confidence),
      ],
    );
    const tips = [
      _Bullet(Icons.touch_app_outlined, '请有力地弹响一个琴键，并让它自然延音。'),
      _Bullet(Icons.phone_android, '把手机靠近钢琴。'),
      _Bullet(Icons.volume_off_outlined, '减少背景噪声（电视、风扇、说话声）。'),
      _Bullet(Icons.do_not_touch_outlined, '校准时脚不要踩踏板。'),
    ];
    switch (r.outcome) {
      case ReferenceOutcome.match:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heardLine(),
            const SizedBox(height: 8),
            Text('这是你弹的音符吗？', style: t.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [FilledButton.icon(onPressed: _confirmYes, icon: const Icon(Icons.check), label: const Text('是'))],
            ),
          ],
        );
      case ReferenceOutcome.octaveOff:
        final change = r.suggestedOctaveChange;
        final above = r.octaveDelta > 0;
        final n = r.octaveDelta.abs();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heardLine(),
            const SizedBox(height: 8),
            Text(
              '检测结果比 ${Pitch.name(expected)} ${above ? '高' : '低'}${n == 1 ? '一个八度' : ' $n 个八度'}。'
              '如果你弹的是 ${Pitch.name(expected)}，说明检测器听到了${above ? '泛音' : '更低的共振'}。'
              '请校正它，避免把弹对的音判成错误的八度。',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: () => _adjustOctave(change),
                  child: Text('应用校正（${CalibrationMath.semitoneLabel(change * 12)}）'),
                ),
              ],
            ),
          ],
        );
      case ReferenceOutcome.wrongNote:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heardLine(),
            const SizedBox(height: 8),
            Text(
              '这不是 C。请确认你弹的是 ${Pitch.name(expected)}，然后再测一次。'
              '如果你确实弹对了，钢琴的音准可能偏离了 A4 = ${_draft.a4Hz.round()} Hz——请检查下方的调音基准。',
            ),
          ],
        );
      case ReferenceOutcome.unclear:
      case ReferenceOutcome.noSignal:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('无法听到清晰的音符', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              r.outcome == ReferenceOutcome.noSignal
                  ? '8 秒内没有检测到任何声音。'
                  : heard == null
                  ? '有声音，但没有单一清晰的音高。'
                  : '可能是 ${Pitch.name(heard)}，但置信度不足以确认。',
            ),
            if (heard != null) ...[const SizedBox(height: 6), Align(alignment: Alignment.centerLeft, child: ConfidenceBadge(r.confidence))],
            const SizedBox(height: 8),
            ...tips,
          ],
        );
    }
  }

  Widget _doneCard(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final off = _app.micProfile.octaveOffset;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Icon(Icons.check_circle, size: 72, color: SlColors.good, semanticLabel: '成功'),
            const SizedBox(height: 8),
            Text('校准完成', style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              '已听到并确认中央 C 和 C5${off == 0 ? '' : '，八度校正为 ${CalibrationMath.signed(off)}'}。'
              '麦克风现在已设为你的练习输入。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: () => Navigator.maybePop(context), child: const Text('完成')),
                OutlinedButton.icon(onPressed: _recalibrate, icon: const Icon(Icons.replay), label: const Text('重新校准')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tuningCard(BuildContext context, MicService? mic) {
    final t = Theme.of(context).textTheme;
    final f = mic?.lastFrame;
    final listening = mic?.isListening ?? false;
    String live = '弹一个音符，看看它与基准音有多接近。';
    if (listening && f?.hz != null && f!.clarity >= 0.6) {
      final (n, cents) = CalibrationMath.nearest(f.hz!, a4: _draft.a4Hz);
      live = '${Pitch.name(_draft.correct(n))}: ${CalibrationMath.centsLabel(cents)}';
    } else if (!listening) {
      live = '开始麦克风检查后可查看实时音准。';
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('调音基准：A4 = ${_draft.a4Hz.round()} Hz', style: t.titleSmall),
            Slider(
              min: 415,
              max: 466,
              divisions: 51,
              value: _draft.a4Hz.clamp(415, 466).toDouble(),
              label: '${_draft.a4Hz.round()} Hz',
              semanticFormatterCallback: (v) => 'A4 ${v.round()} 赫兹',
              onChanged: (v) => setState(() {
                _draft.a4Hz = v.roundToDouble();
                _dirty = true;
              }),
            ),
            Row(
              children: [
                Expanded(
                  child: Semantics(liveRegion: true, child: Text(live, style: t.bodyMedium)),
                ),
                TextButton(
                  onPressed: _draft.a4Hz == 440
                      ? null
                      : () => setState(() {
                          _draft.a4Hz = 440;
                          _dirty = true;
                        }),
                  child: const Text('重置为 440'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('灵敏度：${(_draft.sensitivity * 100).round()}%', style: t.titleSmall),
            Slider(
              min: 0,
              max: 1,
              divisions: 10,
              value: _draft.sensitivity.clamp(0.0, 1.0),
              label: '${(_draft.sensitivity * 100).round()}%',
              semanticFormatterCallback: (v) => '灵敏度 ${(v * 100).round()}%',
              onChanged: (v) => setState(() {
                _draft.sensitivity = v;
                _dirty = true;
              }),
            ),
            Text(
              '数值越高越能听到轻柔的音符，但也可能拾取更多噪声。更改会立即生效，并在校准完成后保存。',
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _limitations(BuildContext context) => const Card(
    child: Padding(
      padding: EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Bullet(Icons.volume_up_outlined, '房间噪声、说话声或音乐可能掩盖或干扰音符。'),
          _Bullet(Icons.waves, '延音踏板和长时间延响的音符会与下一个音符混在一起。'),
          _Bullet(Icons.queue_music, '重叠的音符与和弦：一次只能听出一个主要音高。'),
          _Bullet(Icons.graphic_eq, '乐器音色（立式钢琴、三角钢琴、数码扬声器）会影响八度检测。'),
          _Bullet(Icons.height, '很低和很高的音符更难可靠检测。'),
          _Bullet(Icons.piano, '如需精确反馈，请使用 MIDI 键盘。'),
        ],
      ),
    ),
  );
}
