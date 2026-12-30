import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'drum.dart';
import 'internal.dart';
import 'morph.dart' show MorphStyle, TextMorph;
import 'reduced_motion.dart';
import 'shaped_text.dart';
import 'system_fonts.dart';

/// Which physical edge a [TickerText] keys its character slots from.
///
/// Physical, not directional, because a figure is laid out left-to-right in
/// every script: a number anchored [right] keeps its units column still while
/// digits are added on the left, whatever the page direction.
enum TickerAnchor {
  /// Slot 0 is the rightmost character — for figures.
  right,

  /// Slot 0 is the leftmost character — for Latin labels.
  left,
}

/// Which way a [TickerText] turns when its text changes.
enum RollDirection {
  /// Up when the first number in the text grew, down when it shrank; up when
  /// there is no number. Digits always take the shorter way round the 0–9
  /// ring.
  auto,

  /// Always up (the old glyph exits over the top).
  up,

  /// Always down.
  down,
}

/// A label whose characters turn like an odometer when its text changes —
/// the SwiftUI `.contentTransition(.numericText())` model, on a real drum.
///
/// Each character sits in a slot keyed from the [anchor] edge and owns a
/// CONTINUOUS wheel on a damped spring — not a 0→1 timeline that restarts on
/// each change. The wheel gathers speed, then lands with the faintest settle,
/// the way a real drum does; retarget it mid-flight and it redirects from
/// where it is with the speed it has: no reset, no stutter, and a digit
/// spins through the digits in between. Digits ride the 0–9 ring the shorter
/// way round; any other character turns one step from the old glyph to the
/// new. The motion is the same at every frame rate (the spring is solved, not
/// stepped). A fast glyph smears along its travel ([motionBlur]), and the
/// slots set off one after another from the [anchor] edge ([stagger]), a
/// carry rippling up the figure. Glyphs foreshorten and dim as they curve
/// over the drum and are gone past its window — no clip, no ghost. The
/// field's width eases as characters come and go, and a slot's as its own
/// changes; a new digit rolls in on its own wheel as it fades in, other new
/// characters fade in, and leaving ones fade out.
///
/// Characters are laid out one per slot, so this is for figures and Latin
/// labels. Western (0–9), Arabic-Indic (٠–٩) and Persian (۰–۹) digits each
/// turn on their own ring. For cursive words (Arabic, Kurdish) use
/// [TextMorph] with [MorphStyle.roll], which turns the same drum from one
/// shaped paragraph so the joins survive.
///
/// A turning glyph is drawn at rest and resampled through a matrix filter, so
/// it glides at any fraction of a pixel; settled glyphs are crisp vector
/// text, and no glyph is ever clipped to its slot.
///
/// Pass a pre-formatted string (`1,250,000`). Use a tabular figure style so
/// digit slots stay equal width. Reports a text baseline, so it sits in a
/// baseline-aligned `Row` beside a unit label. Reduced motion snaps.
class TickerText extends StatefulWidget {
  /// A ticking label showing [text].
  const TickerText(
    this.text, {
    super.key,
    this.style,
    this.duration = const Duration(milliseconds: 600),
    this.anchor = TickerAnchor.right,
    this.direction = RollDirection.auto,
    this.stagger = const Duration(milliseconds: 24),
    this.motionBlur = true,
    this.reduceMotion,
    this.semanticsLabel,
  });

  /// The current value.
  final String text;

  /// Merged over the ambient [DefaultTextStyle].
  final TextStyle? style;

  /// The tempo of a roll: a wheel's spring is tuned so a change has landed
  /// within it.
  final Duration duration;

  /// The edge slots are keyed from.
  final TickerAnchor anchor;

  /// Which way non-digit characters turn.
  final RollDirection direction;

  /// How long each moving slot waits after the one nearer the [anchor] edge
  /// before it sets off, so a change ripples across the figure. Only a wheel
  /// at rest waits; one already turning redirects at once. [Duration.zero]
  /// sets every wheel off together.
  final Duration stagger;

  /// Whether a fast-turning glyph smears along its travel, in proportion to
  /// its speed. Settled glyphs are always crisp.
  final bool motionBlur;

  /// Null follows the platform: Android's "Remove animations", iOS's "Reduce
  /// Motion".
  final bool? reduceMotion;

  /// Null speaks the current [text].
  final String? semanticsLabel;

  @override
  State<TickerText> createState() => _TickerTextState();
}

/// One character slot: a continuous wheel, the glyphs at its positions, and a
/// presence alpha.
class _Slot {
  _Slot.digit(int d, int this.zero)
      : _glyphs = const [],
        wheel = d.toDouble(),
        wheelTo = d.toDouble();

  _Slot.glyph(String g)
      : zero = null,
        _glyphs = [g],
        wheel = 0,
        wheelTo = 0;

  /// The code point of this slot's zero — which script's digits it turns — or
  /// null for any other character.
  final int? zero;

  /// The glyphs of a wheel that turns no digits, from position 0 up.
  List<String> _glyphs;

  double wheel;
  double wheelTo;

  /// The wheel's speed, in steps a second.
  double velocity = 0;

  /// Seconds before the wheel sets off ([TickerText.stagger]).
  double delay = 0;
  double alpha = 1;
  double alphaTo = 1;

  /// How wide the slot is, on its way to the width of what it shows next.
  double width = 0;

  bool get isDigit => zero != null;

  static final Map<int, List<String>> _rings = {};

  /// The glyph at [position]: digits go round and round, any other wheel is
  /// bare past its ends.
  String? glyphAt(int position) {
    final z = zero;
    if (z != null) {
      final ring = _rings[z] ??=
          List.generate(10, (d) => String.fromCharCode(z + d), growable: false);
      return ring[position % 10];
    }
    return position >= 0 && position < _glyphs.length
        ? _glyphs[position]
        : null;
  }

  /// The glyph the slot shows when settled.
  String get target => glyphAt(wheelTo.round())!;

  /// Turn one step on, up or down, to [ch]: past the glyph the wheel is
  /// heading for, and past the one it is showing.
  void turnTo(String ch, {required bool up}) {
    if (up) {
      final next = math.max(wheel, wheelTo).round() + 1;
      while (_glyphs.length <= next) {
        _glyphs.add(ch);
      }
      _glyphs[next] = ch;
      wheelTo = next.toDouble();
      return;
    }
    var next = math.min(wheel, wheelTo).round() - 1;
    while (next < 0) {
      _glyphs.insert(0, ch);
      wheel += 1;
      next += 1;
    }
    _glyphs[next] = ch;
    wheelTo = next.toDouble();
  }

  /// Come to rest, and forget the way here: a label that changes all day
  /// carries one glyph a slot, not every glyph it ever showed.
  void rest() {
    velocity = 0;
    if (isDigit) {
      wheelTo %= 10;
    } else if (_glyphs.length > 1) {
      _glyphs = [target];
      wheelTo = 0;
    }
    wheel = wheelTo;
  }
}

/// A damped spring over one step of time, solved exactly. Where a wheel gets
/// to does not depend on how the time was cut into frames, and a long gap (a
/// dropped frame, a tab left in the background) costs no more than a short one.
class _Spring {
  /// A spring of natural frequency [omega] and damping ratio [zeta] < 1, over
  /// [dt] seconds.
  _Spring(double omega, double zeta, double dt) {
    final damped = omega * math.sqrt(1 - zeta * zeta);
    final decay = math.exp(-zeta * omega * dt);
    final c = decay * math.cos(damped * dt);
    final s = decay * math.sin(damped * dt) / damped;
    _xx = c + zeta * omega * s;
    _xv = s;
    _vx = -omega * omega * s;
    _vv = c - zeta * omega * s;
  }

  late final double _xx, _xv, _vx, _vv;

  void advance(_Slot s) {
    final x = s.wheel - s.wheelTo;
    final v = s.velocity;
    s.wheel = s.wheelTo + _xx * x + _xv * v;
    s.velocity = _vx * x + _vv * v;
  }
}

class _TickerTextState extends State<TickerText>
    with
        SingleTickerProviderStateMixin,
        SystemFontsMixin,
        WidgetsBindingObserver {
  final _TickerModel _model = _TickerModel();
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  String _displayed = '';
  bool _reduced = false;

  double get _seconds => math.max(widget.duration.inMicroseconds / 1e6, 0.05);

  /// The fades' and the width's time constant.
  double get _tau => _seconds * 0.22;

  /// The wheels' spring: damped a touch under critical, so a turn lands with
  /// a settle a fraction of a step deep and no visible bounce; its natural
  /// frequency puts the landing (within 1%) at [TickerText.duration].
  static const double _zeta = 0.82;
  double get _omega => 4.6 / (_zeta * _seconds);

  @override
  void initState() {
    super.initState();
    // Eager: a lazy ticker that never rolls would first-construct in dispose.
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
    _readMotionSetting();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(_readMotionSetting);

  void _readMotionSetting() {
    _reduced = reducesMotion(context, widget.reduceMotion);
    if (_reduced) _settleNow();
  }

  @override
  void didUpdateWidget(TickerText old) {
    super.didUpdateWidget(old);
    _resolve();
    _readMotionSetting();
    if (widget.anchor != old.anchor) {
      // A different keying: rebuild the slots from scratch, no roll, and
      // paint them from the new edge too. The slots were keyed by the new
      // anchor while the painter still laid them out from the old one, so
      // 415 read 514 after a switch to a right-to-left language.
      _model.anchor = widget.anchor;
      _model.slots.clear();
      _retarget(widget.text, animate: false);
    } else if (widget.text != _displayed) {
      _retarget(widget.text, animate: !_reduced);
    }
  }

  @override
  void systemFontsDidChange() {
    _model.forgetMetrics();
    _resolve();
  }

  /// Re-read the style and everything else a glyph is set from; re-measure
  /// when any of it changed. A new colour is only that: the wheels and the
  /// width carry on as they were.
  void _resolve() {
    var style = DefaultTextStyle.of(context).style.merge(widget.style);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final change = _model.restyle(
      style,
      MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
      Localizations.maybeLocaleOf(context),
    );
    if (change == RenderComparison.identical) return;
    if (_displayed.isEmpty) {
      _model.anchor = widget.anchor;
      _retarget(widget.text, animate: false);
      return;
    }
    if (change == RenderComparison.layout) {
      _model.widthTo = _model.measure(
          _model.slots.values.where((s) => s.alphaTo > 0).map((s) => s.target));
      _model.width = _model.widthTo;
      for (final s in _model.slots.values) {
        s.width = _model.slotWidth(s.target);
      }
    }
    _model.repaint.tick();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _model.dispose();
    super.dispose();
  }

  bool _rollsUp(String from, String to) {
    switch (widget.direction) {
      case RollDirection.up:
        return true;
      case RollDirection.down:
        return false;
      case RollDirection.auto:
        final a = firstNumberIn(from);
        final b = firstNumberIn(to);
        return a == null || b == null || b >= a;
    }
  }

  /// Point every slot at [value]. Wheels keep their position and get a new
  /// target; new slots fade in, dropped slots fade out.
  void _retarget(String value, {required bool animate}) {
    final up = _rollsUp(_displayed, value);
    _displayed = value;
    final target = _parse(value);
    final slots = _model.slots;
    final before = {for (final e in slots.entries) e.key: e.value.target};
    final live = {...slots.keys, ...target.keys};
    for (final q in live) {
      final ch = target[q];
      final slot = slots[q];
      if (ch == null) {
        slot!.alphaTo = 0; // dropped — finish fading, then reclaim
        continue;
      }
      final d = _digitOf(ch);
      if (slot == null) {
        slots[q] = _enter(ch, d, up: up, animate: animate);
        continue;
      }
      slot.alphaTo = 1;
      if (d != null && slot.zero == d.$2) {
        slot.wheelTo = _nearest(slot.wheel, d.$1, up: up);
      } else if (d == null && !slot.isDigit) {
        if (slot.target != ch) slot.turnTo(ch, up: up);
      } else {
        // Digit ↔ non-digit, or another script's digits: a fresh slot, and
        // the old one fades out where it stood.
        if (animate) _model.leaving.add((q, slot..alphaTo = 0));
        slots[q] = _enter(ch, d, up: up, animate: animate)..width = slot.width;
      }
    }
    _model.widthTo = _model.measure(target.values);
    if (!animate) {
      _settleNow();
      return;
    }
    // The ripple: a wheel at rest whose target moved waits its turn, counted
    // from the anchor edge over the wheels that move.
    final step = widget.stagger.inMicroseconds / 1e6;
    if (step > 0) {
      var rank = 0;
      final keys = slots.keys.toList()..sort();
      for (final q in keys) {
        final s = slots[q]!;
        if (before[q] == s.target) continue;
        final resting = s.velocity.abs() < 0.05 && s.delay <= 0;
        if (resting) s.delay = rank * step;
        rank++;
      }
    }
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  /// A new slot for [ch]. A new digit arrives one step back on its wheel
  /// and rolls in the way the figure turns as it fades in; anything else
  /// fades in where it stands.
  _Slot _enter(
    String ch,
    (int, int)? d, {
    required bool up,
    required bool animate,
  }) {
    final s = d != null ? _Slot.digit(d.$1, d.$2) : _Slot.glyph(ch);
    s.width = _model.slotWidth(ch);
    if (!animate) return s;
    s.alpha = 0;
    if (s.isDigit) s.wheel = s.wheelTo + (up ? -1 : 1);
    return s;
  }

  /// Absolute target nearest [current] whose value mod 10 == [digit]. Half-way
  /// round either way, the way the figure turns.
  static double _nearest(double current, int digit, {required bool up}) {
    final below = digit + 10.0 * ((current - digit) / 10).floor();
    final above = below + 10;
    final nearer = (above - current) - (current - below);
    if (nearer.abs() < 1e-6) return up ? above : below;
    return nearer < 0 ? above : below;
  }

  void _onTick(Duration elapsed) {
    // Real time since the last frame — nothing on the first, if the roll
    // started between two.
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final fade = 1 - math.exp(-dt / _tau);
    final spring = _Spring(_omega, _zeta, dt);
    var moving = false;
    // Move one slot on; false once it has faded away.
    bool advance(_Slot s) {
      var turn = spring;
      var fr = fade;
      if (s.delay > 0) {
        // Waiting its turn: the wheel and its fade both hold.
        moving = true;
        s.delay -= dt;
        if (s.delay > 0) return true;
        final run = -s.delay; // what is left of this frame
        s.delay = 0;
        turn = _Spring(_omega, _zeta, run);
        fr = 1 - math.exp(-run / _tau);
      }
      if ((s.wheelTo - s.wheel).abs() < 0.0006 && s.velocity.abs() < 0.01) {
        s.rest();
      } else {
        turn.advance(s);
        moving = true;
      }
      if ((s.alphaTo - s.alpha).abs() < 0.004) {
        s.alpha = s.alphaTo;
        return s.alphaTo > 0;
      }
      s.alpha += (s.alphaTo - s.alpha) * fr;
      moving = true;
      return true;
    }

    double ease(double width, double to) {
      if ((to - width).abs() < 0.05) return to;
      moving = true;
      return width + (to - width) * fade;
    }

    _model.leaving.removeWhere((e) => !advance(e.$2));
    // One that has faded away holds its place for those beyond it, until they
    // are gone too.
    var last = -1;
    for (final (q, _) in _model.leaving) {
      last = math.max(last, q);
    }
    for (final MapEntry(key: q, value: s) in _model.slots.entries) {
      if (advance(s)) last = math.max(last, q);
    }
    _model.slots.removeWhere((q, _) => q > last);
    // The slots at the pace of the whole: every one of them stays where it is
    // when the text changes, and glides from there.
    for (final s in _model.slots.values) {
      s.width = ease(s.width, _model.slotWidth(s.target));
    }
    _model.width = ease(_model.width, _model.widthTo);
    _model.repaint.tick();
    if (!moving) {
      _ticker.stop();
      _last = Duration.zero;
    }
  }

  void _settleNow() {
    _model.slots.removeWhere((_, s) => s.alphaTo == 0);
    _model.leaving.clear();
    for (final s in _model.slots.values) {
      s
        ..rest()
        ..delay = 0
        ..alpha = 1
        ..width = _model.slotWidth(s.target);
    }
    _model.width = _model.widthTo;
    if (_ticker.isActive) _ticker.stop();
    _model.repaint.tick();
  }

  /// The value and the zero code point of a digit [ch], or null.
  static (int, int)? _digitOf(String ch) {
    final zero = _TickerModel.zeroOf(ch);
    return zero == null ? null : (ch.codeUnitAt(0) - zero, zero);
  }

  /// Slot index → character, keyed from the anchor edge.
  Map<int, String> _parse(String s) {
    final chars = s.characters.toList();
    final n = chars.length;
    return {
      for (var i = 0; i < n; i++)
        (widget.anchor == TickerAnchor.right ? n - 1 - i : i): chars[i],
    };
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.semanticsLabel ?? widget.text;
    return _TickerRenderWidget(
      model: _model,
      label: label,
      textDirection: ShapedText.directionOf(label) ??
          Directionality.maybeOf(context) ??
          TextDirection.ltr,
      motionBlur: widget.motionBlur && !_reduced,
    );
  }
}

/// Per-frame repaint signal — poked each tick so the render object repaints
/// (or relays out, when the width moved) without rebuilding any widget.
class _Repaint extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// The live state a [TickerText] paints from: its slots, the eased width,
/// the metrics of the current style, and a glyph painter cache.
class _TickerModel {
  final Map<int, _Slot> slots = {};

  /// Slots that have given their place to another, fading out in it.
  final List<(int, _Slot)> leaving = [];
  final _Repaint repaint = _Repaint();
  double width = 0;
  double widthTo = 0;
  double height = 0;
  TickerAnchor anchor = TickerAnchor.right;

  /// The alphabetic baseline of the line, the one a [Text] has.
  double baseline = 0;

  /// Counts the times the line was measured anew.
  int measured = 0;

  /// The zeros of the digit scripts that turn on a ring: Western,
  /// Arabic-Indic, Extended Arabic-Indic (Persian, Urdu).
  static const List<int> zeros = [0x30, 0x660, 0x6F0];

  /// The zero of the script the digit [ch] belongs to; null for any other
  /// character.
  static int? zeroOf(String ch) {
    if (ch.length != 1) return null;
    final c = ch.codeUnitAt(0);
    for (final zero in zeros) {
      if (c >= zero && c <= zero + 9) return zero;
    }
    return null;
  }

  /// Per digit script, the widest of its ten digits — every digit slot of
  /// that script is this wide, so a turning column never jitters.
  final Map<int, double> _digitWidths = {};

  TextStyle? _style;
  TextScaler _scaler = TextScaler.noScaling;
  Locale? _locale;
  final Map<String, TextPainter> _glyphs = {};

  /// Set glyphs in [style] from now on. Tells how much that changed: nothing,
  /// only their paint, or their size.
  RenderComparison restyle(TextStyle style, TextScaler scaler, Locale? locale) {
    final held = _style;
    final change = held == null || scaler != _scaler || locale != _locale
        ? RenderComparison.layout
        : held.compareTo(style);
    if (change == RenderComparison.identical) return change;
    _style = style;
    _scaler = scaler;
    _locale = locale;
    if (change != RenderComparison.layout) {
      for (final MapEntry(key: ch, value: p) in _glyphs.entries) {
        p.text = TextSpan(text: ch, style: style);
      }
      return change;
    }
    _dropGlyphs();
    _digitWidths.clear();
    measured++;
    final probe = _set('0');
    height = probe.height;
    baseline = probe.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    probe.dispose();
    return change;
  }

  /// Measure everything again at the next [restyle], whatever it says.
  void forgetMetrics() => _style = null;

  TextPainter _set(String ch) => TextPainter(
        text: TextSpan(text: ch, style: _style),
        textDirection: TextDirection.ltr,
        textScaler: _scaler,
        locale: _locale,
      )..layout();

  TextPainter glyph(String ch) => _glyphs[ch] ??= _set(ch);

  /// The width of the slot that shows [ch]: its own, or the digit column's.
  double slotWidth(String ch) {
    final zero = zeroOf(ch);
    if (zero == null) return glyph(ch).width;
    return _digitWidths[zero] ??= Iterable<int>.generate(10).fold(
        0.0, (w, d) => math.max(w, glyph(String.fromCharCode(zero + d)).width));
  }

  /// The settled width of [glyphs].
  double measure(Iterable<String> glyphs) =>
      glyphs.fold(0, (w, ch) => w + slotWidth(ch));

  void _dropGlyphs() {
    for (final p in _glyphs.values) {
      p.dispose();
    }
    _glyphs.clear();
  }

  void dispose() {
    _dropGlyphs();
    repaint.dispose();
  }
}

class _TickerRenderWidget extends LeafRenderObjectWidget {
  const _TickerRenderWidget({
    required this.model,
    required this.label,
    required this.textDirection,
    required this.motionBlur,
  });
  final _TickerModel model;
  final String label;
  final TextDirection textDirection;
  final bool motionBlur;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTickerText(model, label, textDirection)..motionBlur = motionBlur;

  @override
  void updateRenderObject(
      BuildContext context, _RenderTickerText renderObject) {
    renderObject
      ..label = label
      ..textDirection = textDirection
      ..motionBlur = motionBlur;
  }
}

class _RenderTickerText extends RenderBox {
  _RenderTickerText(this._model, this._label, this._textDirection);

  /// Smear a fast glyph along its travel ([TickerText.motionBlur]).
  bool motionBlur = true;

  /// The smear: a shutter this long, in seconds, and its cap as a fraction
  /// of the line height.
  static const double _shutter = 1 / 150;
  static const double _maxSmear = 0.12;

  final _TickerModel _model;
  double _laidOutWidth = -1;
  int _laidOutMeasure = -1;

  String _label;
  set label(String value) {
    if (value == _label) return;
    _label = value;
    markNeedsSemanticsUpdate();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsSemanticsUpdate();
  }

  void _onTick() {
    if (_model.width != _laidOutWidth || _model.measured != _laidOutMeasure) {
      markNeedsLayout();
    } else {
      markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _model.repaint.addListener(_onTick);
  }

  @override
  void detach() {
    _model.repaint.removeListener(_onTick);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool hitTestSelf(Offset position) => true;

  Size get _contentSize => Size(_model.width, _model.height);

  @override
  double computeMinIntrinsicWidth(double height) => _model.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _model.width;

  @override
  double computeMinIntrinsicHeight(double width) => _model.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _model.height;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_contentSize);

  @override
  double? computeDryBaseline(
          BoxConstraints constraints, TextBaseline baseline) =>
      _model.baseline;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _model.baseline;

  @override
  void performLayout() {
    _laidOutWidth = _model.width;
    _laidOutMeasure = _model.measured;
    size = constraints.constrain(_contentSize);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final m = _model;
    final canvas = context.canvas;
    final keys = {...m.slots.keys, for (final (q, _) in m.leaving) q}.toList()
      ..sort();
    // Out from the anchor edge, each slot past the ones before it.
    var from = 0.0;
    void draw(_Slot s) {
      final alpha = s.alpha.clamp(0.0, 1.0);
      if (alpha <= 0.01) return;
      final x =
          m.anchor == TickerAnchor.right ? m.width - from - s.width : from;
      _drawDrum(canvas, s, offset.dx + x, offset.dy, s.width, alpha);
    }

    for (final q in keys) {
      for (final (at, s) in m.leaving) {
        if (at == q) draw(s);
      }
      final s = m.slots[q];
      if (s == null) continue;
      draw(s);
      from += s.width;
    }
  }

  /// One slot's drum at its live wheel position: the glyphs within the front
  /// window, each foreshortened and dimmed by its angle. A turning glyph is
  /// drawn at rest into a layer whose matrix filter carries the turn, so it
  /// moves at sub-pixel precision; its ink is never clipped to the slot.
  void _drawDrum(Canvas canvas, _Slot s, double x, double y, double slotW,
      double slotAlpha) {
    final m = _model;
    final base = s.wheel.round();
    for (var k = -1; k <= 1; k++) {
      final theta = (base + k - s.wheel) * Drum.stepAngle;
      if (theta.abs() > Drum.cullAngle) continue;
      final alpha = Drum.alpha(theta) * slotAlpha;
      if (alpha <= 0.01) continue;
      final ch = s.glyphAt(base + k);
      if (ch == null) continue;
      final tp = m.glyph(ch);
      final dy = Drum.dy(theta, m.height);
      final scaleY = Drum.scaleY(theta);
      final at = Offset(x + (slotW - tp.width) / 2, y);
      final turning = dy.abs() > 0.001 || scaleY < 0.9999;
      if (!turning && alpha >= 0.999) {
        tp.paint(canvas, at);
        continue;
      }
      // Room for ink past the glyph's box — a tall figure, a wide sign.
      final pad = m.height * 0.5;
      final rest =
          Rect.fromLTWH(x - pad, y - pad, slotW + pad * 2, m.height + pad * 2);
      final paint = Paint()..color = Color.fromRGBO(0, 0, 0, alpha);
      var bounds = rest;
      if (turning) {
        // Foreshortened about the slot's middle, then carried down the face.
        final ty = (y + m.height / 2) * (1 - scaleY) + dy;
        final turn = Float64List(16)
          ..[0] = 1
          ..[5] = scaleY
          ..[10] = 1
          ..[13] = ty
          ..[15] = 1;
        final ui.ImageFilter matrix =
            ui.ImageFilter.matrix(turn, filterQuality: FilterQuality.medium);
        // The glyph's own speed down the drum's face, as a shutter sees it.
        final speed = s.velocity.abs() *
            Drum.stepAngle *
            Drum.radiusFraction *
            m.height *
            math.cos(theta).abs();
        final smear =
            motionBlur ? math.min(speed * _shutter, m.height * _maxSmear) : 0.0;
        paint.imageFilter = smear < 0.3
            ? matrix
            : ui.ImageFilter.compose(
                outer: ui.ImageFilter.blur(
                  sigmaX: 0.001,
                  sigmaY: smear,
                  tileMode: TileMode.decal,
                ),
                inner: matrix,
              );
        bounds = rest.expandToInclude(Rect.fromLTRB(
          rest.left,
          rest.top * scaleY + ty,
          rest.right,
          rest.bottom * scaleY + ty,
        ));
      }
      canvas.saveLayer(bounds, paint);
      tp.paint(canvas, at);
      holdWhole(canvas, at & tp.size, m.height);
      canvas.restore();
    }
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..label = _label
      ..textDirection = _textDirection;
  }
}
