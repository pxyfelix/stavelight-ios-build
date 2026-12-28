import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../core/model/pitch.dart';
import '../../core/model/score.dart';
import '../../core/practice/matcher.dart';
import '../theme.dart';
import 'staff_view.dart';

// ---------------------------------------------------------------------------------------------------
// Layout (pure: no BuildContext, no viewport) — unit tested.
// ---------------------------------------------------------------------------------------------------

class JianpuNoteGlyph {
  final ScoreNote note;
  final Spelling spelling;
  final int measure;
  final int lane; // 0 = upper / right hand, 1 = lower / left hand
  final int degree; // 1..7
  final int accidental; // alteration relative to the key's scale degree
  final bool showAccidental;
  final int octaveShift; // relative to the tonic in the middle piano octave
  final int base; // notated value in ticks without dots
  final int dots;
  final int underlineCount;
  final int extensionCount;
  final bool uncertain;
  final bool tieContinuation;
  late double x;
  late double y;

  JianpuNoteGlyph({
    required this.note,
    required this.spelling,
    required this.measure,
    required this.lane,
    required this.degree,
    required this.accidental,
    required this.showAccidental,
    required this.octaveShift,
    required this.base,
    required this.dots,
    required this.underlineCount,
    required this.extensionCount,
    required this.uncertain,
    required this.tieContinuation,
    required this.x,
  });

  String get id => note.id;
}

class JianpuRestGlyph {
  final int measure;
  final int lane;
  final int base;
  final int dots;
  late final double x;
  late double y;

  JianpuRestGlyph({
    required this.measure,
    required this.lane,
    required this.base,
    required this.dots,
    required this.x,
    required this.y,
  });
}

class JianpuChord {
  final int tick;
  final int measure;
  final int lane;
  final double x;
  final List<JianpuNoteGlyph> notes;
  late double y;
  late double extentTop;
  late double extentBottom;

  JianpuChord({
    required this.tick,
    required this.measure,
    required this.lane,
    required this.x,
    required this.notes,
  });

  int get durationTicks =>
      notes.map((n) => n.note.durationTicks).fold<int>(0, math.max);
}

class JianpuMeasureBox {
  final int index;
  final Measure? measure;
  final double x;
  final double right;
  final List<int> colTicks;
  final List<double> colXs;

  JianpuMeasureBox({
    required this.index,
    required this.measure,
    required this.x,
    required this.right,
    required this.colTicks,
    required this.colXs,
  });

  double get width => right - x;
}

/// Numbered-notation geometry derived from the same score timing as [StaffLayout].
class JianpuLayout {
  static const _solfege = ['do', 're', 'mi', 'fa', 'sol', 'la', 'si'];

  final Score score;
  final double scale;
  final int transpose;
  final StaffLayout timing;
  final double s;
  late final double headerH;
  late final double height;
  late final double width;
  late final bool twoLanes;
  final List<JianpuMeasureBox> measures = [];
  final List<JianpuChord> chords = [];
  final List<JianpuRestGlyph> rests = [];
  final List<List<JianpuChord>> chordsByMeasure = [];
  final List<List<JianpuRestGlyph>> restsByMeasure = [];
  final Map<String, JianpuNoteGlyph> byId = {};
  final List<double> _laneCenter = [0, 0];

  JianpuLayout(this.score, {this.scale = 1.0, this.transpose = 0})
      : timing = StaffLayout(score, scale: scale, transpose: transpose, showPedal: false, noteNames: false),
        s = 10 * scale {
    _build();
  }

  static String majorTonicName(int fifths) {
    const sharp = ['C', 'G', 'D', 'A', 'E', 'B', 'F♯', 'C♯'];
    const flat = ['C', 'F', 'B♭', 'E♭', 'A♭', 'D♭', 'G♭', 'C♭'];
    if (fifths >= 0) return sharp[fifths.clamp(0, 7)];
    return flat[(-fifths).clamp(0, 7)];
  }

  static int _tonicStep(int fifths) => ((((4 * fifths) % 7) + 7) % 7);

  static int _degree(Spelling sp, KeySignature key) {
    final tonic = _tonicStep(key.fifths);
    return ((sp.step - tonic) % 7 + 7) % 7 + 1;
  }

  static int _octaveShift(Spelling sp, KeySignature key) {
    final tonicDiatonic = Pitch.diatonicIndex(_tonicStep(key.fifths), 4);
    return ((sp.diatonic - tonicDiatonic) / 7).floor();
  }

  void _build() {
    final tms = timing.measures;
    final shift = tms.isEmpty ? 0.0 : 3.0 * s - tms.first.x - tms.first.attrWidth;
    for (var i = 0; i < tms.length; i++) {
      final b = tms[i];
      final jx = i == 0 ? 3.0 * s : b.x + shift;
      final jr = i == 0 ? math.max(jx, b.right + shift) : b.right + shift;
      measures.add(
        JianpuMeasureBox(
          index: i,
          measure: b.measure,
          x: jx,
          right: jr,
          colTicks: [...b.colTicks],
          colXs: [for (final x in b.colXs) math.max(jx, x + shift)],
        ),
      );
    }
    width = timing.width + shift;

    var hasUpper = false, hasLower = false;
    for (final b in tms) {
      for (final g in b.notes) {
        if (g.staff == 2) {
          hasLower = true;
        } else {
          hasUpper = true;
        }
      }
      for (final r in b.rests) {
        if (_restOnLowerStaff(r)) {
          hasLower = true;
        } else {
          hasUpper = true;
        }
      }
    }
    twoLanes = hasUpper && hasLower;

    for (var i = 0; i < tms.length; i++) {
      final b = tms[i];
      final jb = measures[i];
      final key = StaffLayout.displayKey(b.measure?.key ?? const KeySignature(0), transpose);
      final colX = <int, double>{};
      for (var k = 0; k + 1 < jb.colTicks.length; k++) {
        colX[jb.colTicks[k]] = jb.colXs[k];
      }

      final groups = <String, List<JianpuNoteGlyph>>{};
      for (final ng in b.notes) {
        final n = ng.note;
        final lane = twoLanes ? (ng.staff == 2 ? 1 : 0) : 0;
        final relAlter = ng.spelling.alter - key.alterFor(ng.spelling.step);
        final g = JianpuNoteGlyph(
          note: n,
          spelling: ng.spelling,
          measure: i,
          lane: lane,
          degree: _degree(ng.spelling, key),
          accidental: relAlter,
          showAccidental: ng.showAccidental || relAlter != 0,
          octaveShift: _octaveShift(ng.spelling, key),
          base: ng.base,
          dots: ng.dots,
          underlineCount: StaffLayout.flagCount(ng.base),
          extensionCount: ng.base >= 960 ? (ng.base ~/ 480) - 1 : 0,
          uncertain: ng.uncertain,
          tieContinuation: n.tieStop,
          x: colX[n.startTick] ?? 0,
        );
        groups.putIfAbsent('$lane:${n.startTick}', () => []).add(g);
      }

      final here = <JianpuChord>[];
      for (final list in groups.values) {
        list.sort((a, b) => b.note.midi.compareTo(a.note.midi));
        final tick = list.first.note.startTick;
        final x = colX[tick] ?? xForTick(tick.toDouble());
        for (final g in list) {
          g.x = x;
        }
        final chord = JianpuChord(
          tick: tick,
          measure: i,
          lane: list.first.lane,
          x: x,
          notes: list,
        );
        here.add(chord);
        chords.add(chord);
      }
      here.sort((a, b) {
        final c = a.tick.compareTo(b.tick);
        return c != 0 ? c : a.lane.compareTo(b.lane);
      });
      chordsByMeasure.add(here);

      final hereRests = <JianpuRestGlyph>[];
      for (final rg in b.rests) {
        final lane = twoLanes ? (_restOnLowerStaff(rg) ? 1 : 0) : 0;
        final rest = JianpuRestGlyph(
          measure: i,
          lane: lane,
          base: rg.base,
          dots: rg.dots,
          x: math.max(measures[i].x, rg.x + shift),
          y: 0,
        );
        hereRests.add(rest);
        rests.add(rest);
      }
      hereRests.sort((a, b) => a.x.compareTo(b.x));
      restsByMeasure.add(hereRests);
    }

    final rowStep = 4.05 * s;
    for (final chord in chords) {
      final n = chord.notes.length;
      var maxAbove = 0, maxBelow = 0, maxUnderline = 0;
      for (final g in chord.notes) {
        maxAbove = math.max(maxAbove, math.max(0, g.octaveShift));
        maxBelow = math.max(maxBelow, math.max(0, -g.octaveShift));
        maxUnderline = math.max(maxUnderline, g.underlineCount);
      }
      final half = (n - 1) * rowStep / 2;
      chord.extentTop =
          -half - 1.55 * s - maxAbove * 0.38 * s - (maxAbove > 0 ? 0.18 * s : 0) - 0.2 * s;
      chord.extentBottom = half +
          1.55 * s +
          maxBelow * 0.38 * s +
          (maxBelow > 0 ? 0.18 * s : 0) +
          maxUnderline * 0.30 * s +
          0.25 * s;
    }

    final laneH = [7.2 * s, 7.2 * s];
    for (final chord in chords) {
      laneH[chord.lane] = math.max(laneH[chord.lane], chord.extentBottom - chord.extentTop + 0.8 * s);
    }
    headerH = 2.6 * s;
    if (twoLanes) {
      final lane0Top = headerH + 0.6 * s;
      _laneCenter[0] = lane0Top + laneH[0] / 2;
      final lane1Top = lane0Top + laneH[0] + 1.2 * s;
      _laneCenter[1] = lane1Top + laneH[1] / 2;
      height = lane1Top + laneH[1] + 1.0 * s;
    } else {
      final laneTop = headerH + 0.8 * s;
      _laneCenter[0] = laneTop + laneH[0] / 2;
      _laneCenter[1] = _laneCenter[0];
      height = laneTop + laneH[0] + 1.2 * s;
    }

    for (final chord in chords) {
      chord.y = _laneCenter[chord.lane];
      final n = chord.notes.length;
      for (var i = 0; i < n; i++) {
        final g = chord.notes[i];
        g.y = chord.y + (i - (n - 1) / 2) * rowStep;
        byId[g.id] = g;
      }
    }
    for (final rest in rests) {
      rest.y = _laneCenter[rest.lane];
    }
  }

  bool _restOnLowerStaff(RestGlyph r) => (r.staffTop - timing.staffTop(2)).abs() < 0.01;

  double xForTick(double tick) {
    if (measures.isEmpty) return 3 * s;
    var lo = 0, hi = measures.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (measures[mid].colTicks.first <= tick) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final b = measures[lo];
    final ts = b.colTicks, xs = b.colXs;
    if (tick <= ts.first) return xs.first;
    for (var k = 1; k < ts.length; k++) {
      if (tick <= ts[k]) {
        final f = (tick - ts[k - 1]) / (ts[k] - ts[k - 1]);
        return xs[k - 1] + (xs[k] - xs[k - 1]) * f;
      }
    }
    return b.right;
  }

  int measureIndexAtX(double x) {
    if (measures.isEmpty) return 0;
    var lo = 0, hi = measures.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (measures[mid].x <= x) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  Rect headerRect(JianpuMeasureBox b) => Rect.fromLTWH(b.x, 0, b.width, math.max(headerH, 48));

  String describe(JianpuNoteGlyph g) {
    final measureNumber = measures[g.measure].measure?.number ?? '${g.measure + 1}';
    final accidental = switch (g.accidental) {
      -2 => '重降',
      -1 => '降',
      1 => '升',
      2 => '重升',
      _ => g.showAccidental ? '还原' : '',
    };
    final register = switch (g.octaveShift) {
      > 1 => '高 ${g.octaveShift} 个八度',
      1 => '高八度',
      -1 => '低八度',
      < -1 => '低 ${-g.octaveShift} 个八度',
      _ => '中音区',
    };
    final dotted = g.dots > 0 ? '附点' : '';
    final hand = switch (g.note.hand) {
      Hand.right => '，右手',
      Hand.left => '，左手',
      Hand.unassigned => '',
    };
    if (g.tieContinuation) return '简谱续音，$register$hand，第 $measureNumber 小节';
    final solfege = _solfege[(g.degree - 1).clamp(0, 6)];
    return '简谱 $accidental${g.degree}（$solfege），$register，$dotted${StaffLayout.valueName(g.base)}$hand，第 $measureNumber 小节';
  }

  String describeRest(JianpuRestGlyph r) {
    final measureNumber = measures[r.measure].measure?.number ?? '${r.measure + 1}';
    return '第 $measureNumber 小节，休止 0，${r.dots > 0 ? '附点' : ''}${StaffLayout.valueName(r.base)}';
  }
}

// ---------------------------------------------------------------------------------------------------
// Widget
// ---------------------------------------------------------------------------------------------------

class JianpuView extends StatefulWidget {
  const JianpuView({
    super.key,
    required this.score,
    this.cursorTick,
    this.highlightMeasure,
    this.outcomes,
    this.transpose = 0,
    this.scale = 1.0,
  });

  final Score score;
  final double? cursorTick;
  final int? highlightMeasure;
  final Map<String, NoteOutcome>? outcomes;
  final int transpose;
  final double scale;

  @override
  State<JianpuView> createState() => _JianpuViewState();
}

class _JianpuViewState extends State<JianpuView> {
  final _scroll = ScrollController();
  JianpuLayout? _layout;
  int? _sig;
  double _viewportW = 0;
  (int, int) _visible = (0, 0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.cursorTick != null) _followCursor();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int _signature() {
    final sc = widget.score;
    return Object.hash(
      identityHashCode(sc),
      widget.scale,
      widget.transpose,
      Object.hashAll([
        for (final n in sc.notes)
          Object.hash(
            n.id,
            n.midi,
            n.startTick,
            n.durationTicks,
            n.staff,
            n.voice,
            n.dots,
            n.accidental,
            n.tieStart,
            n.tieStop,
            n.verified,
            n.confidence,
            n.flags.length,
            n.hand,
          ),
      ]),
      Object.hashAll([
        for (final m in sc.measures)
          Object.hash(m.startTick, m.lengthTicks, m.number, m.time, m.key, m.verified, m.confidence, m.flags.length),
      ]),
      Object.hashAll([for (final r in sc.rests) Object.hash(r.startTick, r.durationTicks, r.staff, r.voice)]),
    );
  }

  JianpuLayout _layoutForBuild() {
    final sig = _signature();
    if (_layout == null || sig != _sig) {
      _layout = JianpuLayout(widget.score, scale: widget.scale, transpose: widget.transpose);
      _sig = sig;
    }
    return _layout!;
  }

  JianpuLayout get _l => _layout ?? _layoutForBuild();

  (int, int) _visibleRange() {
    final l = _l;
    final off = _scroll.hasClients ? _scroll.offset : 0.0;
    return (l.measureIndexAtX(off), l.measureIndexAtX(off + _viewportW));
  }

  void _onScroll() {
    final v = _visibleRange();
    if (v != _visible) setState(() => _visible = v);
  }

  @override
  void didUpdateWidget(JianpuView old) {
    super.didUpdateWidget(old);
    if (widget.cursorTick != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _followCursor());
    }
  }

  void _followCursor() {
    final t = widget.cursorTick;
    if (!mounted || t == null || !_scroll.hasClients) return;
    final target = (_l.xForTick(t) - _viewportW * 0.3).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((target - _scroll.offset).abs() > 0.5) _scroll.jumpTo(target);
  }

  String _caption(JianpuLayout l) {
    if (l.measures.isEmpty) return '简谱 · 1 = C · 4/4';
    final i = (widget.highlightMeasure ?? 0).clamp(0, l.measures.length - 1);
    final m = l.measures[i].measure;
    final key = StaffLayout.displayKey(m?.key ?? const KeySignature(0), widget.transpose);
    final tonic = JianpuLayout.majorTonicName(key.fifths);
    final keyText = key.minor ? '${key.label} · 1 = $tonic' : '1 = $tonic';
    return '简谱 · $keyText · ${m?.time.label ?? '4/4'}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = _layoutForBuild();
    final t = widget.transpose;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      child: Row(children: [
        Icon(Icons.format_list_numbered, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _caption(l),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (t != 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '移调 ${t > 0 ? '+' : '−'}${t.abs()}',
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSecondaryContainer),
            ),
          ),
      ]),
    );

    return Column(
      children: [
        header,
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              _viewportW = c.hasBoundedWidth ? c.maxWidth : l.width;
              final w = math.max(l.width, _viewportW);
              if (_scroll.hasClients) _visible = _visibleRange();
              final painter = _JianpuPainter(
                layout: l,
                palette: _JianpuPalette.of(theme),
                textStyle: DefaultTextStyle.of(context).style,
                scroll: _scroll,
                viewportWidth: _viewportW,
                visible: _scroll.hasClients ? _visible : (0, l.measureIndexAtX(_viewportW)),
                highlightMeasure: widget.highlightMeasure,
                cursorTick: widget.cursorTick,
                outcomes: widget.outcomes,
              );
              final fits = !c.hasBoundedHeight || c.maxHeight >= l.height;
              return SingleChildScrollView(
                primary: false,
                physics: fits ? const NeverScrollableScrollPhysics() : null,
                child: SizedBox(
                  height: l.height,
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      child: CustomPaint(size: Size(w, l.height), painter: painter),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------------
// Painting
// ---------------------------------------------------------------------------------------------------

class _JianpuPalette {
  final Color ink, muted, line, selection, highlight, background;

  const _JianpuPalette(this.ink, this.muted, this.line, this.selection, this.highlight, this.background);

  factory _JianpuPalette.of(ThemeData t) {
    final c = t.colorScheme;
    return _JianpuPalette(
      c.onSurface,
      c.onSurface.withValues(alpha: 0.58),
      c.onSurface.withValues(alpha: 0.24),
      c.primary,
      c.primary.withValues(alpha: 0.10),
      c.surface,
    );
  }
}

final Map<String, TextPainter> _jianpuTextCache = {};

TextPainter _jpText(String s, TextStyle style) {
  final key = '$s|${style.fontSize}|${style.color?.toARGB32()}|${style.fontWeight}|${style.fontStyle}';
  final hit = _jianpuTextCache[key];
  if (hit != null) return hit;
  if (_jianpuTextCache.length > 500) {
    for (final tp in _jianpuTextCache.values) {
      tp.dispose();
    }
    _jianpuTextCache.clear();
  }
  return _jianpuTextCache[key] = TextPainter(
    text: TextSpan(text: s, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
}

String _outcomeName(NoteOutcome outcome) => switch (outcome) {
      NoteOutcome.pending => '未处理',
      NoteOutcome.correct => '正确',
      NoteOutcome.early => '偏早',
      NoteOutcome.late => '偏晚',
      NoteOutcome.wrongPitch => '音高错误',
      NoteOutcome.octaveMismatch => '八度错误',
      NoteOutcome.missed => '漏弹',
      NoteOutcome.uncertain => '不确定',
      NoteOutcome.skipped => '已跳过',
      NoteOutcome.notAssessed => '未评估',
    };

enum _JpBadge { check, cross, question, dash }

class _JianpuPainter extends CustomPainter {
  final JianpuLayout layout;
  final _JianpuPalette palette;
  final TextStyle textStyle;
  final ScrollController scroll;
  final double viewportWidth;
  final (int, int) visible;
  final int? highlightMeasure;
  final double? cursorTick;
  final Map<String, NoteOutcome>? outcomes;

  _JianpuPainter({
    required this.layout,
    required this.palette,
    required this.textStyle,
    required this.scroll,
    required this.viewportWidth,
    required this.visible,
    required this.highlightMeasure,
    required this.cursorTick,
    required this.outcomes,
  }) : super(repaint: scroll);

  double get s => layout.s;

  Paint _stroke(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true;

  Paint _fill(Color c) => Paint()..color = c;

  TextStyle _ts(double size, Color color, {FontWeight? weight}) =>
      textStyle.copyWith(fontSize: size, color: color, fontWeight: weight, height: 1.0);

  void _drawText(Canvas canvas, String t, Offset center, TextStyle style) {
    final tp = _jpText(t, style);
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  Color _outcomeColor(NoteOutcome? o) => switch (o) {
        NoteOutcome.correct || NoteOutcome.early || NoteOutcome.late => SlColors.good,
        NoteOutcome.wrongPitch || NoteOutcome.octaveMismatch || NoteOutcome.missed => SlColors.bad,
        NoteOutcome.uncertain => SlColors.unsure,
        NoteOutcome.skipped || NoteOutcome.notAssessed => palette.muted,
        _ => palette.ink,
      };

  String? _accidentalText(JianpuNoteGlyph g) {
    if (!g.showAccidental) return null;
    if (g.accidental == 0) return '♮';
    final symbol = g.accidental > 0 ? '♯' : '♭';
    return List.filled(g.accidental.abs(), symbol).join();
  }

  void _outcomeBadge(Canvas canvas, Offset c, NoteOutcome outcome, Color color) {
    final kind = switch (outcome) {
      NoteOutcome.correct || NoteOutcome.early || NoteOutcome.late => _JpBadge.check,
      NoteOutcome.wrongPitch || NoteOutcome.octaveMismatch || NoteOutcome.missed => _JpBadge.cross,
      NoteOutcome.skipped || NoteOutcome.notAssessed => _JpBadge.dash,
      _ => _JpBadge.question,
    };
    final r = 0.43 * s;
    canvas.drawCircle(c, r + 1, _fill(palette.background));
    canvas.drawCircle(c, r, _fill(color));
    final w = math.max(1.2, 0.13 * s);
    final p = _stroke(Colors.white, w)..strokeJoin = StrokeJoin.round;
    switch (kind) {
      case _JpBadge.check:
        final path = Path()
          ..moveTo(c.dx - r * 0.45, c.dy)
          ..lineTo(c.dx - r * 0.1, c.dy + r * 0.32)
          ..lineTo(c.dx + r * 0.45, c.dy - r * 0.35);
        canvas.drawPath(path, p);
      case _JpBadge.cross:
        canvas.drawLine(c + Offset(-r * 0.35, -r * 0.35), c + Offset(r * 0.35, r * 0.35), p);
        canvas.drawLine(c + Offset(-r * 0.35, r * 0.35), c + Offset(r * 0.35, -r * 0.35), p);
      case _JpBadge.question:
        _drawText(canvas, '?', c, _ts(0.95 * s, Colors.white, weight: FontWeight.w800));
      case _JpBadge.dash:
        canvas.drawLine(c + Offset(-r * 0.35, 0), c + Offset(r * 0.35, 0), p);
    }
  }

  void _underlines(Canvas canvas, double x, double y, Color color, int count, int dotsBelow) {
    if (count <= 0) return;
    final dots = dotsBelow.clamp(0, 4);
    final start = y + 1.42 * s + dots * 0.38 * s + (dots > 0 ? 0.10 * s : 0);
    final p = _stroke(color, math.max(1.2, 0.16 * s));
    for (var k = 0; k < count; k++) {
      final yy = start + k * 0.30 * s;
      canvas.drawLine(Offset(x - 0.72 * s, yy), Offset(x + 0.72 * s, yy), p);
    }
  }

  void _extensions(Canvas canvas, double x, double y, Color color, int count) {
    final p = _stroke(color, math.max(1.4, 0.17 * s));
    for (var k = 0; k < count; k++) {
      final dx = x + (1.65 + 1.48 * k) * s;
      canvas.drawLine(Offset(dx - 0.48 * s, y), Offset(dx + 0.48 * s, y), p);
    }
  }

  void _augmentationDot(Canvas canvas, double x, double y, Color color) {
    canvas.drawCircle(Offset(x + 1.08 * s, y + 0.10 * s), 0.16 * s, _fill(color));
  }

  void _octaveDots(Canvas canvas, JianpuNoteGlyph g, Color color) {
    if (g.octaveShift == 0) return;
    final count = g.octaveShift.abs().clamp(1, 4);
    final above = g.octaveShift > 0;
    for (var k = 0; k < count; k++) {
      final yy = above ? g.y - 1.38 * s - k * 0.36 * s : g.y + 1.38 * s + k * 0.36 * s;
      canvas.drawCircle(Offset(g.x, yy), 0.16 * s, _fill(color));
    }
  }

  void _drawRest(Canvas canvas, JianpuRestGlyph rest) {
    final color = palette.muted;
    final dotsBelow = 0;
    _underlines(canvas, rest.x, rest.y, color, StaffLayout.flagCount(rest.base), dotsBelow);
    _extensions(canvas, rest.x, rest.y, color, rest.base >= 960 ? (rest.base ~/ 480) - 1 : 0);
    if (rest.dots > 0) _augmentationDot(canvas, rest.x, rest.y, color);
    _drawText(canvas, '0', Offset(rest.x, rest.y), _ts(2.05 * s, color, weight: FontWeight.w700));
  }

  void _drawChord(Canvas canvas, JianpuChord chord) {
    final cursor = cursorTick;
    final active = cursor != null &&
        cursor >= chord.tick - 32 &&
        cursor < chord.tick + math.max(chord.durationTicks, 120);
    if (active) {
      final rect = Rect.fromCenter(
        center: Offset(chord.x, chord.y),
        width: 5.8 * s,
        height: chord.extentBottom - chord.extentTop + 0.8 * s,
      );
      final rr = RRect.fromRectAndRadius(rect, Radius.circular(0.8 * s));
      canvas.drawRRect(rr, _fill(palette.selection.withValues(alpha: 0.13)));
      canvas.drawRRect(rr, _stroke(palette.selection.withValues(alpha: 0.55), 1.4));
    }

    for (final g in chord.notes) {
      final outcome = outcomes?[g.id];
      final color = _outcomeColor(outcome);
      if (g.tieContinuation) {
        final p = _stroke(color, math.max(1.4, 0.17 * s));
        canvas.drawLine(Offset(g.x - 0.65 * s, g.y), Offset(g.x + 0.65 * s, g.y), p);
        continue;
      }
      final acc = _accidentalText(g);
      if (acc != null) {
        final extra = math.max(0, g.accidental.abs() - 1) * 0.38 * s;
        _drawText(
          canvas,
          acc,
          Offset(g.x - 1.10 * s - extra, g.y - 0.05 * s),
          _ts(1.35 * s, color, weight: FontWeight.w700),
        );
      }
      _underlines(canvas, g.x, g.y, color, g.underlineCount, g.octaveShift < 0 ? -g.octaveShift : 0);
      _extensions(canvas, g.x, g.y, color, g.extensionCount);
      if (g.dots > 0) _augmentationDot(canvas, g.x, g.y, color);
      _octaveDots(canvas, g, color);
      _drawText(canvas, '${g.degree}', Offset(g.x, g.y), _ts(2.05 * s, color, weight: FontWeight.w700));
      if (outcome != null && outcome != NoteOutcome.pending) {
        _outcomeBadge(canvas, Offset(g.x + 1.25 * s, g.y - 1.05 * s), outcome, color);
      } else if (g.uncertain) {
        _outcomeBadge(canvas, Offset(g.x + 1.25 * s, g.y - 1.05 * s), NoteOutcome.uncertain, SlColors.warn);
      }
    }
  }

  void _measureBackground(Canvas canvas, JianpuMeasureBox b) {
    if (b.index != highlightMeasure) return;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTRB(b.x + 0.2 * s, 0.35 * s, b.right - 0.2 * s, layout.height - 0.55 * s),
      Radius.circular(0.8 * s),
    );
    canvas.drawRRect(rect, _fill(palette.highlight));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final l = layout;
    final off = scroll.hasClients ? scroll.offset : 0.0;
    final vw = viewportWidth <= 0 ? size.width : viewportWidth;
    final left = off - 4 * s, right = off + vw + 4 * s;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(off, 0, off + vw, size.height));
    final first = l.measureIndexAtX(left);
    final last = l.measureIndexAtX(right);
    for (var i = first; i <= last; i++) {
      _measureBackground(canvas, l.measures[i]);
    }
    final bar = _stroke(palette.line, math.max(1, 0.11 * s));
    for (var i = first; i <= last; i++) {
      final b = l.measures[i];
      canvas.drawLine(Offset(b.x, 2.05 * s), Offset(b.x, l.height - 0.65 * s), bar);
      _drawText(
        canvas,
        b.measure?.number ?? '${i + 1}',
        Offset(b.x + 0.55 * s, 1.15 * s),
        _ts(0.9 * s, palette.muted, weight: FontWeight.w600),
      );
    }
    if (l.measures.isNotEmpty && last == l.measures.length - 1) {
      final b = l.measures.last;
      canvas.drawLine(Offset(b.right, 2.05 * s), Offset(b.right, l.height - 0.65 * s), bar);
      canvas.drawLine(
        Offset(b.right + 0.42 * s, 2.05 * s),
        Offset(b.right + 0.42 * s, l.height - 0.65 * s),
        bar,
      );
    }
    if (cursorTick != null && l.measures.isNotEmpty) {
      final cx = l.xForTick(cursorTick!);
      canvas.drawLine(
        Offset(cx, 0.35 * s),
        Offset(cx, l.height - 0.55 * s),
        _stroke(palette.selection.withValues(alpha: 0.62), math.max(1.8, 0.19 * s)),
      );
    }
    for (var i = first; i <= last; i++) {
      for (final rest in l.restsByMeasure[i]) {
        _drawRest(canvas, rest);
      }
      for (final chord in l.chordsByMeasure[i]) {
        _drawChord(canvas, chord);
      }
    }
    canvas.restore();
  }

  // ---- Semantics ----

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
        final l = layout;
        final out = <CustomPainterSemantics>[];
        if (l.measures.isEmpty) return out;
        final (first, last) = visible;
        for (var i = first; i <= math.min(last, l.measures.length - 1); i++) {
          final b = l.measures[i];
          final m = b.measure;
          if (m != null) {
            out.add(
              CustomPainterSemantics(
                key: ValueKey('jm$i'),
                rect: l.headerRect(b),
                properties: SemanticsProperties(
                  label: '第 ${m.number} 小节，${m.time.label}，${m.key.label}',
                  textDirection: TextDirection.ltr,
                ),
              ),
            );
          }
          for (final rest in l.restsByMeasure[i]) {
            out.add(
              CustomPainterSemantics(
                key: ValueKey('jr$i${rest.lane}${rest.x}'),
                rect: Rect.fromCenter(center: Offset(rest.x, rest.y), width: math.max(2.6 * s, 24), height: math.max(2.8 * s, 24)),
                properties: SemanticsProperties(
                  label: l.describeRest(rest),
                  textDirection: TextDirection.ltr,
                ),
              ),
            );
          }
          for (final chord in l.chordsByMeasure[i]) {
            for (final g in chord.notes) {
              final o = outcomes?[g.id];
              final status = o != null && o != NoteOutcome.pending ? '，${_outcomeName(o)}' : '';
              out.add(
                CustomPainterSemantics(
                  key: ValueKey('jn${g.id}'),
                  rect: Rect.fromCenter(center: Offset(g.x, g.y), width: math.max(2.8 * s, 24), height: math.max(2.8 * s, 24)),
                  properties: SemanticsProperties(
                    label: '${l.describe(g)}$status',
                    textDirection: TextDirection.ltr,
                  ),
                ),
              );
            }
          }
        }
        return out;
      };

  @override
  bool shouldRebuildSemantics(_JianpuPainter old) =>
      old.layout != layout || old.visible != visible || old.outcomes != outcomes;

  @override
  bool shouldRepaint(_JianpuPainter old) =>
      old.layout != layout ||
      old.palette != palette ||
      old.highlightMeasure != highlightMeasure ||
      old.cursorTick != cursorTick ||
      old.outcomes != outcomes ||
      old.viewportWidth != viewportWidth;
}
