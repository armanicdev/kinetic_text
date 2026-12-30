import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'drum.dart';
import 'easing.dart';
import 'effect.dart';
import 'frame.dart';
import 'internal.dart';
import 'painter.dart';
import 'reduced_motion.dart';
import 'shape_spec.dart';
import 'shaped_text.dart';
import 'system_fonts.dart';

/// How a [TextMorph] exchanges the letters that differ. The letters both
/// texts share stay put (or glide to their new position); only the changed
/// span leaves and arrives, in reading order.
///
/// Styles are compared by value, like effects.
@immutable
abstract class MorphStyle {
  /// Configure the stagger and eases every style shares.
  const MorphStyle({
    this.stagger = 0.55,
    this.order = StaggerOrder.reading,
    this.exitCurve = KineticEase.arrive,
    this.enterCurve = KineticEase.arrive,
    this.exitEnd = 0.5,
    this.enterStart = 0.45,
  });

  /// Dissolve out under a glint, draw in under a glint — the title morph.
  const factory MorphStyle.sheen({
    List<Color> sheen,
    double scaleFrom,
    double stagger,
    StaggerOrder order,
    TextDirection? sweepDirection,
    double exitEnd,
    double enterStart,
  }) = SheenMorph;

  /// Old letters lift away and fade, new ones rise into place from below —
  /// the cascade, letter by letter.
  const factory MorphStyle.slide({
    double distance,
    AxisDirection from,
    double stagger,
  }) = SlideMorph;

  /// Letters turn over a drum like an odometer — up when the number grew,
  /// down when it shrank. The same drum as [TickerText]: a glyph curves away,
  /// foreshortens and is gone past the window; nothing is clipped.
  const factory MorphStyle.roll({double stagger}) = RollMorph;

  /// A plain per-letter cross-fade.
  const factory MorphStyle.crossfade() = CrossfadeMorph;

  /// Split-flap: the old letter folds down from its top edge, the new one
  /// unfolds up from its bottom edge — the departure board.
  const factory MorphStyle.fold({double stagger}) = FoldMorph;

  /// A soft edge wipes the old text out and the new text in behind it, in
  /// reading order — the quiet swap for a title when a roll is too much.
  const factory MorphStyle.wipe({double stagger}) = WipeMorph;

  /// How much of each leg is spent starting units.
  final double stagger;

  /// The order the changed units leave and arrive in.
  final StaggerOrder order;

  /// The ease of a leaving unit.
  final Curve exitCurve;

  /// The ease of an arriving unit.
  final Curve enterCurve;

  /// Where in the run (0..1) the exit leg ends. With [enterStart] a little
  /// before it the hand-over reads as one motion; 1.0 with [enterStart] 0
  /// runs both legs on one clock (a roll).
  final double exitEnd;

  /// Where in the run (0..1) the entrance leg starts.
  final double enterStart;

  /// Read the travel direction from the numbers in the two texts.
  bool get numeric => false;

  /// Pose a leaving unit. [e] runs 0 (in place) → 1 (gone); [up] is the
  /// numeric direction for [numeric] styles.
  void exit(UnitPose pose, double e, double lineHeight, bool up);

  /// Pose an arriving unit. [e] runs 0 (not yet) → 1 (arrived).
  void enter(UnitPose pose, double e, double lineHeight, bool up);

  /// A sheen to tint a unit at raw local progress [local] (0..1 within its own
  /// leg), or null.
  Color? glint(double local, int k, int n) => null;

  /// True when [other] shares this style's stagger and eases — for `==`.
  @protected
  bool sameBase(MorphStyle other) =>
      other.stagger == stagger &&
      other.order == order &&
      other.exitCurve == exitCurve &&
      other.enterCurve == enterCurve &&
      other.exitEnd == exitEnd &&
      other.enterStart == enterStart;

  /// The base fields' contribution to `hashCode`.
  @protected
  int get baseHash =>
      Object.hash(stagger, order, exitCurve, enterCurve, exitEnd, enterStart);
}

/// Dissolve out and draw in under a travelling glint. See [MorphStyle.sheen].
class SheenMorph extends MorphStyle {
  /// A glint of [sheen]; letters scale from [scaleFrom].
  const SheenMorph({
    this.sheen = const [Color(0xFFFFFFFF)],
    this.scaleFrom = 0.8,
    this.sweepDirection,
    super.stagger,
    super.order,
    super.exitEnd,
    super.enterStart,
  });

  /// Physical direction of both the departure and arrival sheen.
  /// Null follows [order] in each text's own reading order. An explicit
  /// direction walks the shaped units from left to right or right to left,
  /// including mixed-script text, without changing paragraph direction.
  /// The colour sequence follows the same sweep, starting with the first of
  /// [sheen].
  final TextDirection? sweepDirection;

  /// One colour, or a list flowed along the reading order.
  final List<Color> sheen;

  /// Starting (and ending) scale of an exchanged letter.
  final double scaleFrom;

  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= 1 - e;
    pose.scale *= lerp(1, scaleFrom, e);
  }

  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= e;
    pose.scale *= lerp(scaleFrom, 1, e);
  }

  @override
  Color? glint(double local, int k, int n) {
    if (local <= 0 || local >= 1) return null;
    final g = math.sin(math.pi * local);
    final c = colorAlong(sheen, n <= 1 ? 0 : k / (n - 1));
    return c.withValues(alpha: (c.a * g).clamp(0.0, 1.0));
  }

  @override
  bool operator ==(Object other) =>
      other is SheenMorph &&
      listEquals(other.sheen, sheen) &&
      other.scaleFrom == scaleFrom &&
      other.sweepDirection == sweepDirection &&
      sameBase(other);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(sheen), scaleFrom, sweepDirection, baseHash);
}

/// Leave one way, arrive from the other. See [MorphStyle.slide].
class SlideMorph extends MorphStyle {
  /// Travel [distance] pixels; new letters arrive from [from].
  const SlideMorph({
    this.distance = 12,
    this.from = AxisDirection.down,
    super.stagger = 0.4,
  }) : super(
          exitCurve: KineticEase.depart,
          enterCurve: KineticEase.arrive,
        );

  /// Travel, logical pixels.
  final double distance;

  /// The side new letters arrive FROM; old letters leave out the opposite
  /// side, so the whole exchange moves one way.
  final AxisDirection from;

  Offset get _unit => switch (from) {
        AxisDirection.down => const Offset(0, 1),
        AxisDirection.up => const Offset(0, -1),
        AxisDirection.left => const Offset(-1, 0),
        AxisDirection.right => const Offset(1, 0),
      };

  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    final v = _unit * (-distance * e);
    pose.dx += v.dx;
    pose.dy += v.dy;
    pose.opacity *= 1 - e;
  }

  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    final v = _unit * (distance * (1 - e));
    pose.dx += v.dx;
    pose.dy += v.dy;
    pose.opacity *= e;
  }

  @override
  bool operator ==(Object other) =>
      other is SlideMorph &&
      other.distance == distance &&
      other.from == from &&
      sameBase(other);

  @override
  int get hashCode => Object.hash(distance, from, baseHash);
}

/// The odometer. See [MorphStyle.roll].
class RollMorph extends MorphStyle {
  /// Every changed letter turns at once (stagger 0), on the exponential
  /// chase a ticker digit makes; exit and entrance share one clock, so the
  /// old glyph rolls off exactly as the new one rolls in.
  const RollMorph({super.stagger = 0})
      : super(
          order: StaggerOrder.reverse,
          exitCurve: KineticEase.chase,
          enterCurve: KineticEase.chase,
          exitEnd: 1,
          enterStart: 0,
        );

  @override
  bool get numeric => true;

  /// The leaving glyph turns from the window to one drum step away — up when
  /// the value grew (it exits over the top), down when it shrank.
  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    final theta = (up ? -1 : 1) * Drum.stepAngle * e;
    pose.dy += Drum.dy(theta, lineHeight);
    pose.scaleY *= Drum.scaleY(theta);
    pose.opacity *= Drum.alpha(theta);
  }

  /// The arriving glyph turns in from the opposite step into the window.
  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    final theta = (up ? 1 : -1) * Drum.stepAngle * (1 - e);
    pose.dy += Drum.dy(theta, lineHeight);
    pose.scaleY *= Drum.scaleY(theta);
    pose.opacity *= Drum.alpha(theta);
  }

  @override
  bool operator ==(Object other) => other is RollMorph && sameBase(other);

  @override
  int get hashCode => baseHash;
}

/// The departure board. See [MorphStyle.fold].
class FoldMorph extends MorphStyle {
  /// Flaps turn in reading order, each a beat after the last.
  const FoldMorph({super.stagger = 0.3})
      : super(
          exitCurve: KineticEase.depart,
          enterCurve: KineticEase.arrive,
          exitEnd: 0.5,
          enterStart: 0.5,
        );

  /// Hinged at the top: the glyph foreshortens to a line while its centre
  /// rises to the hinge.
  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    final s = math.cos(e * math.pi / 2).clamp(_edgeOn, 1.0);
    pose.scaleY *= s;
    pose.dy += -(1 - s) * lineHeight / 2;
    pose.opacity *= _shade(s);
  }

  /// Hinged at the bottom: unfolds up into place.
  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    final s = math.sin(e * math.pi / 2).clamp(_edgeOn, 1.0);
    pose.scaleY *= s;
    pose.dy += (1 - s) * lineHeight / 2;
    pose.opacity *= _shade(s);
  }

  static const double _edgeOn = 0.02;

  /// A flap darkens as it turns away, and seen edge-on it is not seen at all:
  /// a letter that has folded away, or has yet to unfold, leaves no hairline.
  static double _shade(double s) =>
      (0.55 + 0.45 * s) * ((s - _edgeOn) / 0.1).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) => other is FoldMorph && sameBase(other);

  @override
  int get hashCode => baseHash;
}

/// The quiet swap. See [MorphStyle.wipe].
class WipeMorph extends MorphStyle {
  /// A long stagger makes the edge; each letter's own fade is quick.
  const WipeMorph({super.stagger = 0.8})
      : super(
          exitCurve: KineticEase.depart,
          enterCurve: KineticEase.arrive,
          exitEnd: 0.7,
          enterStart: 0.3,
        );

  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= 1 - e;
    pose.dy += -lineHeight * 0.06 * e;
  }

  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= e;
    pose.dy += lineHeight * 0.06 * (1 - e);
  }

  @override
  bool operator ==(Object other) => other is WipeMorph && sameBase(other);

  @override
  int get hashCode => baseHash;
}

/// A plain cross-fade. See [MorphStyle.crossfade].
class CrossfadeMorph extends MorphStyle {
  /// Every changed letter fades at once.
  const CrossfadeMorph()
      : super(
          stagger: 0,
          exitCurve: KineticEase.linear,
          enterCurve: KineticEase.linear,
        );

  @override
  void exit(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= 1 - e;
  }

  @override
  void enter(UnitPose pose, double e, double lineHeight, bool up) {
    pose.opacity *= e;
  }

  @override
  bool operator ==(Object other) => other is CrossfadeMorph && sameBase(other);

  @override
  int get hashCode => baseHash;
}

/// Which units of two texts are shared (a common prefix and suffix, by unit
/// text) and which differ.
class MorphDiff {
  /// [prefix] leading and [suffix] trailing units are shared.
  const MorphDiff({required this.prefix, required this.suffix});

  /// Shared leading units.
  final int prefix;

  /// Shared trailing units.
  final int suffix;

  /// Every unit differs.
  static const MorphDiff nothing = MorphDiff(prefix: 0, suffix: 0);

  /// Diff [from] and [to] by unit text, and by size: in another size a letter
  /// is another letter.
  ///
  /// Where letters join, the one beside the change may take another form with
  /// it: the last letter of گەشت opens up in the middle of گەشتەکان. That is
  /// another shape, not the same letter somewhere else, so it is not shared.
  static MorphDiff between(ShapedText from, ShapedText to) {
    final a = from.units;
    final b = to.units;
    final sizeA = from.fontSizes;
    final sizeB = to.fontSizes;
    bool same(int i, int j) {
      final x = a[i];
      final y = b[j];
      final n = x.end - x.start;
      if (n != y.end - y.start) return false;
      for (var k = 0; k < n; k++) {
        if (from.text.codeUnitAt(x.start + k) !=
            to.text.codeUnitAt(y.start + k)) {
          return false;
        }
      }
      return (sizeA[i] - sizeB[j]).abs() <= sizeA[i] * 0.05;
    }

    final max = math.min(a.length, b.length);
    var prefix = 0;
    while (prefix < max && same(prefix, prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < max - prefix &&
        same(a.length - 1 - suffix, b.length - 1 - suffix)) {
      suffix++;
    }

    // Whether letters x and y, the same but for what comes after them (or
    // before), are drawn as different shapes.
    bool reformed(UnitBox x, UnitBox y, {required bool after}) {
      if (!_mayJoin(from.text.substring(x.start, x.end))) return false;
      if ((x.width - y.width).abs() > x.rect.height * 0.02) return true;
      // As wide in both forms, an ع gives nothing away: does it join?
      return after
          ? _joined(from.text, x.end) != _joined(to.text, y.end)
          : _joined(from.text, x.start) != _joined(to.text, y.start);
    }

    // One that changes may change the one beside it, and so on up the word.
    bool apart(int i, int j) =>
        i < 0 || j >= a.length || a[i].end != a[j].start;
    while (prefix > 0 && reformed(a[prefix - 1], b[prefix - 1], after: true)) {
      prefix--;
      if (apart(prefix - 1, prefix)) break;
    }
    while (suffix > 0 &&
        reformed(a[a.length - suffix], b[b.length - suffix], after: false)) {
      suffix--;
      if (apart(a.length - 1 - suffix, a.length - suffix)) break;
    }
    return MorphDiff(prefix: prefix, suffix: suffix);
  }

  /// Whether the letters on either side of [at] in [text] join there.
  static bool _joined(String text, int at) {
    if (at <= 0 || at >= text.length) return false;
    if (!_mayJoin(text[at]) || _joinsNothing.hasMatch(text[at])) return false;
    var i = at - 1;
    while (i > 0 && _mark.hasMatch(text[i])) {
      i--; // a vowel sign sits on its letter, and joins nothing
    }
    return _mayJoin(text[i]) && !_joinsNothingAfter.hasMatch(text[i]);
  }

  static final RegExp _mark = RegExp(r'\p{M}', unicode: true);

  /// Whether [letter] is of a script whose letters take their form from their
  /// neighbours. Hebrew and Thaana are written right to left too, but letter by
  /// letter.
  static bool _mayJoin(String letter) =>
      ShapedText.directionOf(letter) == TextDirection.rtl &&
      !_letterByLetter.hasMatch(letter);

  /// Hebrew, Thaana, Samaritan, and the presentation forms, which have the one
  /// they have.
  static final RegExp _letterByLetter = RegExp('[\u0590-\u05FF\u0780-\u07BF'
      '\u0800-\u083F\uFB1D-\uFDFF\uFE70-\uFEFF]');

  /// A hamza and a few others that stand by themselves among letters that join:
  /// of Joining_Type U in the Unicode Character Database.
  static final RegExp _joinsNothing = RegExp(
      '[\u0621\u0674\u06E5\u06E6\u07F4\u07F5\u0861\u0866\u0887\u08AD\u08C9]');

  /// The letters that join the one before them, or none, but never the one
  /// after: of Joining_Type R and U.
  static final RegExp _joinsNothingAfter = RegExp('[\u0621-\u0625\u0627\u0629'
      '\u062F-\u0632\u0648\u0671-\u0677\u0688-\u0699\u06C0\u06C3-\u06CB'
      '\u06CD\u06CF\u06D2-\u06D5\u06E5\u06E6\u06EE\u06EF\u0710\u0715-\u0719'
      '\u071E\u0728\u072A\u072C\u072F\u074D\u0759-\u075B\u076B\u076C\u0771'
      '\u0773\u0774\u0778\u0779\u07F4\u07F5\u0840\u0846\u0847\u0849\u0854'
      '\u0856-\u0858\u0861\u0866\u0867\u0869-\u0882\u0887\u088E\u08AA-\u08AE'
      '\u08B1\u08B2\u08B9\u08C9]');
}

/// A label that rewrites itself in place: when [text] changes, the letters the
/// two values share stay (gliding to their new position if the width moved),
/// and the letters that differ leave and arrive in the chosen [morph] style.
/// With [keepShared] false every letter is exchanged. The box eases between
/// the two sizes underneath.
///
/// Single-line. Interrupt-safe — a new [text] mid-flight picks every letter up
/// from where it is and re-points the morph at the latest value: no letter
/// jumps to a value it had not finished arriving at, and the box keeps easing
/// from the size it has. Reduced motion sets the new text instantly, in the
/// same place.
///
/// Reports a text baseline, so it sits in a baseline-aligned `Row` beside a
/// [Text], and is its own repaint boundary.
class TextMorph extends StatefulWidget {
  /// A morphing label showing [text].
  const TextMorph(
    this.text, {
    super.key,
    this.style,
    this.morph = const SheenMorph(),
    this.unit = TextUnit.grapheme,
    this.keepShared = true,
    this.duration = const Duration(milliseconds: 360),
    this.widthCurve = KineticEase.arrive,
    this.alignment,
    this.textAlign,
    this.textDirection,
    this.pinLineHeight = true,
    this.intro = false,
    this.reduceMotion,
    this.semanticsLabel,
  }) : span = null;

  /// A morphing label showing [span]: one line in several styles, a name in
  /// full ink and a code after it in a quieter one. Each unit keeps its own
  /// span's style while it moves; the diff reads the plain text.
  TextMorph.rich(
    InlineSpan this.span, {
    super.key,
    this.style,
    this.morph = const SheenMorph(),
    this.unit = TextUnit.grapheme,
    this.keepShared = true,
    this.duration = const Duration(milliseconds: 360),
    this.widthCurve = KineticEase.arrive,
    this.alignment,
    this.textAlign,
    this.textDirection,
    this.pinLineHeight = true,
    this.intro = false,
    this.reduceMotion,
    this.semanticsLabel,
  }) : text = span.toPlainText(includeSemanticsLabels: false);

  /// The current value, as plain text.
  final String text;

  /// The styled value for [TextMorph.rich]; null for a plain [text].
  final InlineSpan? span;

  /// Merged over the ambient [DefaultTextStyle].
  final TextStyle? style;

  /// How changed letters are exchanged.
  final MorphStyle morph;

  /// The grain of the diff and the motion.
  final TextUnit unit;

  /// Whether the units the two texts share at their start and end stay put.
  /// False exchanges every unit, so the whole text leaves and the new one
  /// arrives, even where a letter or a word is the same in both: "Erbil" to
  /// "Basra" moves the `r` too. So does a new value in another size.
  final bool keepShared;

  /// Length of one exchange.
  final Duration duration;

  /// The ease the box follows between the sizes of the two texts.
  final Curve widthCurve;

  /// Where each text sits inside the box while the width moves. When set it
  /// wins over [textAlign]; a directional alignment resolves against each
  /// text's own direction.
  ///
  /// Null follows [textAlign] — and by default that is the START of each
  /// text's own reading direction: a label pinned to its leading edge, as
  /// text lays out anywhere else, so a vertical morph (slide, roll, fold)
  /// moves only up and down while the box eases to the new width. Centred,
  /// each text would ride the box's changing middle and drift sideways as it
  /// rose; centre only a label that is itself centred.
  final AlignmentGeometry? alignment;

  /// How each text aligns in the box when [alignment] is null: left, right,
  /// centre, or start / end of the text's own direction. Null reads the
  /// ambient [DefaultTextStyle.textAlign], else start.
  final TextAlign? textAlign;

  /// The direction both texts are laid out in. Null takes each text's OWN
  /// direction (its first letter's — the HTML `dir="auto"` rule), falling
  /// back to the ambient [Directionality] for a text with no letter, so a
  /// morph from an English value to a Kurdish one reads each the right way.
  final TextDirection? textDirection;

  /// Force the strut so the box height is the style's line height regardless
  /// of script — a value that morphs between Latin and Arabic never changes
  /// height. On by default; a morph must not shift the layout around it.
  final bool pinLineHeight;

  /// Draw the first value in on mount (from nothing).
  final bool intro;

  /// Null follows the platform: Android's "Remove animations", iOS's "Reduce
  /// Motion".
  final bool? reduceMotion;

  /// Null speaks the current [text].
  final String? semanticsLabel;

  /// The first number in [s], reading Western and Arabic-Indic digits, or
  /// null. Decides which way a [MorphStyle.roll] turns.
  @visibleForTesting
  static double? numberIn(String s) => firstNumberIn(s);

  @override
  State<TextMorph> createState() => _TextMorphState();
}

class _TextMorphState extends State<TextMorph>
    with
        SingleTickerProviderStateMixin,
        SystemFontsMixin,
        WidgetsBindingObserver {
  late final AnimationController _c;
  bool _reduced = false;

  // The two values, and what was asked of them when they arrived.
  String _from = '';
  TextStyle? _fromStyle;
  InlineSpan? _fromSpan;
  late String _to = widget.text;
  late InlineSpan? _toSpan = widget.span;

  /// The value on show. Becomes [_leaving] as it is when a new one comes, its
  /// letters already measured.
  final _Shaped _shown = _Shaped();

  /// The value on its way out; empty while nothing moves.
  final _Shaped _leaving = _Shaped();

  /// What the two values share, and how many units each had when that was
  /// settled: as the exchange starts, for the whole of it. A size animated from
  /// outside is followed, and does not break up the word half-way.
  MorphDiff _diff = MorphDiff.nothing;
  (int, int)? _cut;

  /// Mid-flight when the text changed: how each letter of the leaving value
  /// stood, how much of its underline was there, how large the box was, and
  /// what else was still on the screen.
  List<_Stance>? _stances;
  double _startDecor = 1;
  Size? _startSize;
  List<_Trace> _traces = const [];

  _MorphPainter? _painter;

  @override
  void initState() {
    super.initState();
    // An intro starts from nothing, on the very first frame.
    _c = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.intro ? 0 : 1,
      // Whether to move is settled here. What does move takes its time.
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener(_onStatus);
    if (!widget.intro) _from = _to;
    _fromStyle = widget.style;
    WidgetsBinding.instance.addObserver(this);
  }

  bool _introduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readMotionSetting();
    if (_introduced) return;
    _introduced = true;
    if (_c.value < 1) _c.forward();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(_readMotionSetting);

  void _readMotionSetting() {
    _reduced = reducesMotion(context, widget.reduceMotion);
    if (_reduced && _c.value < 1) _c.value = 1;
  }

  @override
  void systemFontsDidChange() => setState(() {
        _shown.clear();
        _forgetFlight();
        _painter = null;
      });

  /// Arrived: the old value is off the screen for good.
  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _forgetFlight();
  }

  void _forgetFlight() {
    _leaving.clear();
    for (final t in _traces) {
      t.text.dispose();
    }
    _traces = const [];
    _cut = null;
    _stances = null;
    _startDecor = 1;
    _startSize = null;
  }

  @override
  void didUpdateWidget(TextMorph old) {
    super.didUpdateWidget(old);
    _c.duration = widget.duration;
    _readMotionSetting();
    if (widget.text == _to) {
      // Same words, new styling: restyle in place, no exchange.
      _toSpan = widget.span;
      return;
    }
    final flying = _c.value < 1 && !_reduced ? _painter : null;
    var keep = false;
    if (flying != null) {
      final p = _c.value;
      // Cut short with two values on the screen: the one that is more there
      // is the one that leaves now, and gives its shared letters to the new
      // value. The other finishes leaving behind it.
      keep = flying.mostlyLeaving(p);
      _startSize = flying.sizeAt(p);
      _startDecor = flying.decorAt(p, ofLeaving: keep);
      _stances = flying.stancesAt(p, ofLeaving: keep);
      final other = keep ? _shown : _leaving;
      final (kept, gone) = flying.tracesAt(p, ofLeaving: !keep);
      _traces = kept;
      for (final t in gone) {
        t.text.dispose();
      }
      other.release();
    }
    if (!keep) {
      _from = _to;
      _fromStyle = old.style;
      _fromSpan = _toSpan;
      _leaving.take(_shown);
    }
    _to = widget.text;
    _toSpan = widget.span;
    _cut = null;
    if (_reduced) {
      _forgetFlight();
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    _shown.clear();
    _forgetFlight();
    super.dispose();
  }

  /// Where a text reading [dir] sits in the box.
  Alignment _alignFor(TextDirection dir, TextAlign? ambient) {
    final explicit = widget.alignment;
    if (explicit != null) return explicit.resolve(dir);
    final rtl = dir == TextDirection.rtl;
    final x = switch (widget.textAlign ?? ambient ?? TextAlign.start) {
      TextAlign.left => -1.0,
      TextAlign.right => 1.0,
      TextAlign.center => 0.0,
      TextAlign.end => rtl ? -1.0 : 1.0,
      TextAlign.start || TextAlign.justify => rtl ? 1.0 : -1.0,
    };
    return Alignment(x, 0);
  }

  @override
  Widget build(BuildContext context) {
    final ambient = Directionality.maybeOf(context) ?? TextDirection.ltr;
    TextDirection directionOf(String text) =>
        widget.textDirection ?? ShapedText.directionOf(text) ?? ambient;
    final direction = directionOf(_to);
    final defaults = DefaultTextStyle.of(context);
    StrutStyle? strutOf(TextStyle style) => widget.pinLineHeight
        ? StrutStyle.fromTextStyle(style, forceStrutHeight: true)
        : null;
    final label = widget.semanticsLabel ?? _to;
    Widget spoken(Widget child) => Semantics(
          label: label,
          textDirection:
              widget.textDirection ?? ShapedText.directionOf(label) ?? ambient,
          child: ExcludeSemantics(child: child),
        );
    if (_reduced) {
      // The same line box in the same place as with motion: at its own width,
      // [alignment] and all, running over on the side the text runs to.
      final style = defaults.style.merge(widget.style);
      final rich = _toSpan;
      return spoken(Listener(
        behavior: HitTestBehavior.opaque, // all of the box, as with motion
        child: OverflowBox(
          alignment: _alignFor(direction, defaults.textAlign),
          minWidth: 0,
          maxWidth: double.infinity,
          minHeight: 0,
          maxHeight: double.infinity,
          fit: OverflowBoxFit.deferToChild,
          child: rich == null
              ? Text(
                  _to,
                  style: style,
                  strutStyle: strutOf(style),
                  maxLines: 1,
                  textDirection: direction,
                )
              : Text.rich(
                  rich,
                  style: style,
                  strutStyle: strutOf(style),
                  maxLines: 1,
                  textDirection: direction,
                ),
        ),
      ));
    }
    final bold = MediaQuery.boldTextOf(context);
    final scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final locale = Localizations.maybeLocaleOf(context);
    ShapeSpec specOf(String text, TextStyle? own, InlineSpan? rich) {
      var style = defaults.style.merge(own);
      if (bold) {
        style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
      }
      return ShapeSpec(
        span: rich == null
            ? TextSpan(text: text, style: style)
            : TextSpan(style: style, children: [rich]),
        text: text,
        direction: directionOf(text),
        unit: widget.unit,
        scaler: scaler,
        maxLines: 1,
        strut: strutOf(style),
        locale: locale,
        heightBehavior: defaults.textHeightBehavior ??
            DefaultTextHeightBehavior.maybeOf(context),
      );
    }

    var stale = _shown.sync(specOf(_to, widget.style, _toSpan));
    final to = _shown.text!;
    final ShapedText from;
    if (_c.value < 1) {
      stale |= _leaving.sync(specOf(_from, _fromStyle, _fromSpan));
      from = _leaving.text!;
      final cut = (from.units.length, to.units.length);
      if (_cut != cut) {
        // The start of the exchange, or cut into other units since (words for
        // letters, a font with other ligatures).
        _cut = cut;
        _diff = MorphDiff.between(from, to);
        // How the old ones stood says nothing about these.
        if (_stances?.length != cut.$1) _stances = null;
      }
    } else {
      from = to; // at rest: one text, never measured letter by letter
    }

    final painter = _MorphPainter(
      from: from,
      to: to,
      diff: widget.keepShared ? _diff : MorphDiff.nothing,
      style: widget.morph,
      progress: _c,
      align: _alignFor(direction, defaults.textAlign),
      fromAlign: _alignFor(directionOf(_from), defaults.textAlign),
      widthCurve: widget.widthCurve,
      startSize: _startSize,
      startDecor: _startDecor,
      stances: _stances,
      traces: _traces,
      stale: stale,
    );
    final held = _painter;
    final live = held == null || painter.shouldRepaint(held) ? painter : held;
    _painter = live;

    return spoken(_MorphBox(
      painter: live,
      child: CustomPaint(painter: live),
    ));
  }
}

/// A [ShapedText] kept in step with what it was shaped from: shaped again when
/// the text would be set differently, re-inked when only its colour changed.
class _Shaped {
  ShapeSpec? _spec;
  ShapedText? text;

  /// Follow [next]; true when the picture changed.
  bool sync(ShapeSpec next) {
    final held = text;
    final change =
        held == null ? RenderComparison.layout : next.compareTo(_spec!);
    if (change == RenderComparison.identical) return false;
    _spec = next;
    if (change == RenderComparison.layout) {
      held?.dispose();
      text = next.shape();
    } else {
      held!.reink(next.span);
    }
    return true;
  }

  /// Take over what [other] holds.
  void take(_Shaped other) {
    clear();
    _spec = other._spec;
    text = other.text;
    other.release();
  }

  /// Let go of the text without disposing it: someone else has it now.
  void release() {
    text = null;
    _spec = null;
  }

  void clear() {
    text?.dispose();
    release();
  }
}

/// How a letter stands in an exchange: its pose, and the light on it.
class _Stance extends UnitPose {
  Color? glint;

  @override
  void reset() {
    super.reset();
    glint = null;
  }

  /// Stand as [other] does — or no more so than [rest] (1 → 0) says.
  void follow(_Stance other, [double rest = 1]) {
    dx = other.dx * rest;
    dy = other.dy * rest;
    scale = lerp(1, other.scale, rest);
    scaleY = lerp(1, other.scaleY, rest);
    opacity = lerp(1, other.opacity, rest);
    blur = other.blur * rest;
    rotation = other.rotation * rest;
    rotateX = other.rotateX * rest;
    rotateY = other.rotateY * rest;
    pivot = other.pivot;
    glint = other.glint;
    dim(rest);
  }

  /// Leave [by] (1 → 0) of the light.
  void dim(double by) {
    final light = glint;
    if (light != null) glint = light.withValues(alpha: light.a * by);
  }

  /// Put [light] on top of the light there is.
  void shine(Color? light) {
    if (light == null) return;
    final under = glint;
    glint = under == null ? light : Color.alphaBlend(light, under);
  }
}

/// Letters of a value that was on the screen when an exchange was cut short,
/// and that the next one does not take over: they finish leaving on their own.
class _Trace {
  _Trace(this.text, this.units, this.stances, this.decor, this.align);

  final ShapedText text;

  /// The letters still there.
  final List<int> units;

  /// How each unit of [text] stood when it was cut short.
  final List<_Stance> stances;

  /// How much of its underline was there then.
  final double decor;

  /// Where [text] sits in the box.
  final Alignment align;

  late final List<_Stance> poses =
      List.generate(text.units.length, (_) => _Stance());
}

/// The box round a morph: as wide as the exchange has got, laid out again only
/// when that moves, with the new text's baseline.
class _MorphBox extends SingleChildRenderObjectWidget {
  const _MorphBox({required this.painter, required super.child});

  final _MorphPainter painter;

  @override
  _RenderMorphBox createRenderObject(BuildContext context) =>
      _RenderMorphBox(painter);

  @override
  void updateRenderObject(BuildContext context, _RenderMorphBox renderObject) {
    renderObject.painter = painter;
  }
}

class _RenderMorphBox extends RenderProxyBox {
  _RenderMorphBox(this._painter);

  _MorphPainter _painter;
  set painter(_MorphPainter value) {
    if (identical(value, _painter)) return;
    if (attached) _painter.progress.removeListener(_onProgress);
    _painter = value;
    if (attached) _painter.progress.addListener(_onProgress);
    markNeedsLayout();
  }

  Size _laidOut = Size.zero;

  /// [size], for whoever asks for the baseline: an ancestor in the middle of
  /// its own layout may not have it read for it.
  Size _box = Size.zero;

  Size get _wanted => _painter.sizeAt(_painter.progress.value);

  void _onProgress() {
    if (_wanted != _laidOut) markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _painter.progress.addListener(_onProgress);
  }

  @override
  void detach() {
    _painter.progress.removeListener(_onProgress);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  double computeMinIntrinsicWidth(double height) => _wanted.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _wanted.width;

  @override
  double computeMinIntrinsicHeight(double width) => _wanted.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _wanted.height;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_wanted);

  @override
  double? computeDryBaseline(
          BoxConstraints constraints, TextBaseline baseline) =>
      _painter.baselineIn(computeDryLayout(constraints));

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _painter.baselineIn(_box);

  @override
  void performLayout() {
    _laidOut = _wanted;
    size = _box = constraints.constrain(_laidOut);
    child!.layout(BoxConstraints.tight(size));
  }
}

/// One exchange. Made once and painted every frame of it; made again only when
/// what is exchanged, or how, changes.
class _MorphPainter extends CustomPainter {
  _MorphPainter({
    required this.from,
    required this.to,
    required this.diff,
    required this.style,
    required this.progress,
    required this.align,
    required this.fromAlign,
    required this.widthCurve,
    required this.startSize,
    required this.startDecor,
    required this.stances,
    required this.traces,
    required this.stale,
  })  : _fromSize = startSize ?? from.size,
        _toSize = to.size,
        super(repaint: progress);

  /// The leaving text; [to] itself while nothing moves. Let go of once it has
  /// left: past the end of the run only the numbers taken from it are good.
  final ShapedText from;
  final ShapedText to;
  final MorphDiff diff;
  final MorphStyle style;
  final Animation<double> progress;

  /// Where the new text sits in the box.
  final Alignment align;

  /// Where the old text sits in the box.
  final Alignment fromAlign;
  final Curve widthCurve;

  /// How large the box was when this exchange cut another one short.
  final Size? startSize;

  /// How much of [from]'s underline was there then: all of it, unless this
  /// exchange cut another one short.
  final double startDecor;

  /// How each letter of [from] stood when this exchange cut another one short.
  final List<_Stance>? stances;

  /// What else was on the screen then, the oldest first.
  final List<_Trace> traces;

  /// Whether a text was shaped or inked anew since the last painter.
  final bool stale;

  // Everything below is worked out by the first frame that moves.

  /// Which way a numeric exchange turns.
  late final bool up = () {
    final a = firstNumberIn(from.text);
    final b = firstNumberIn(to.text);
    return a == null || b == null || b >= a;
  }();
  late final List<_Stance> _fromPoses =
      List.generate(from.units.length, (_) => _Stance());
  late final List<_Stance> _toPoses =
      List.generate(to.units.length, (_) => _Stance());
  late final List<int> _fromMid = _middleOf(from);
  late final List<int> _toMid = _middleOf(to);
  late final List<int> _outRanks = _sweepRanks(from, _fromMid);
  late final List<int> _inRanks = _sweepRanks(to, _toMid);
  late final List<List<int>> _traceRanks = [
    for (final t in traces) _sweepRanks(t.text, t.units),
  ];

  /// The units of [s] the two texts do not share.
  List<int> _middleOf(ShapedText s) => [
        for (var i = diff.prefix; i < s.units.length - diff.suffix; i++) i,
      ];

  List<int> _sweepRanks(ShapedText shaped, List<int> indices) {
    final morph = style;
    final direction = morph is SheenMorph ? morph.sweepDirection : null;
    if (direction == null) {
      final slice = UnitSlice(indices);
      return List.generate(indices.length, (k) => slice.rank(k, style.order));
    }
    final visual = List<int>.generate(indices.length, (k) => k);
    visual.sort((a, b) {
      final x = shaped.units[indices[a]].rect.center.dx.compareTo(
        shaped.units[indices[b]].rect.center.dx,
      );
      final sorted = x == 0 ? a.compareTo(b) : x;
      return direction == TextDirection.ltr ? sorted : -sorted;
    });
    final ranks = List<int>.filled(indices.length, 0);
    for (var rank = 0; rank < visual.length; rank++) {
      ranks[visual[rank]] = rank;
    }
    return ranks;
  }

  // --- the box ---------------------------------------------------------------

  final Size _fromSize;
  final Size _toSize;

  /// The size the box asks for at [p].
  Size sizeAt(double p) {
    if (p >= 1) return _toSize;
    final e = widthCurve.transform(p);
    return Size(
      lerp(_fromSize.width, _toSize.width, e),
      lerp(_fromSize.height, _toSize.height, e),
    );
  }

  /// The size it was last painted at: what it was given may be less.
  Size? _painted;

  Size _boxAt(double p) => _painted ?? sizeAt(p);

  /// The baseline of the new text in a box of [size]: the alphabetic one, the
  /// one a [Text] has.
  double baselineIn(Size size) =>
      _origin(to, size, align).dy + to.baselineOffset(TextBaseline.alphabetic);

  static Offset _origin(ShapedText s, Size box, Alignment a) => Offset(
        (box.width - s.width) * (a.x + 1) / 2,
        (box.height - s.height) * (a.y + 1) / 2,
      );

  // --- the letters -----------------------------------------------------------

  double get _lineHeight =>
      to.lines.isEmpty ? to.height : to.lines.first.height;

  double _outAt(double p) => (p / style.exitEnd).clamp(0.0, 1.0);

  double _inAt(double p) => style.enterStart >= 1
      ? 0
      : ((p - style.enterStart) / (1 - style.enterStart)).clamp(0.0, 1.0);

  /// Put the leaving letters where they are at [p].
  void _poseLeaving(double p) =>
      // The new text draws the letters the two share.
      _exit(p, _fromPoses, _fromMid, _outRanks, stances);

  /// Put [units] on their way out at [p], from their [stances] if they were
  /// cut short, and every other unit of the text out of sight.
  void _exit(
    double p,
    List<_Stance> poses,
    List<int> units,
    List<int> ranks,
    List<_Stance>? stances,
  ) {
    for (final pose in poses) {
      pose
        ..reset()
        ..opacity = 0;
    }
    final outP = _outAt(p);
    final n = units.length;
    for (var k = 0; k < n; k++) {
      final i = units[k];
      final pose = poses[i];
      stances == null ? pose.reset() : pose.follow(stances[i]);
      final local = staggered(outP, ranks[k], n, style.stagger);
      style.exit(pose, style.exitCurve.transform(local), _lineHeight, up);
      pose
        ..dim(1 - local)
        ..shine(style.glint(local, ranks[k], n));
    }
  }

  /// Put the new text's letters where they are at [p], in a box of [size]:
  /// the shared ones glide from where they were, the others arrive.
  void _poseArriving(double p, Size size) {
    for (final pose in _toPoses) {
      pose.reset();
    }
    final n = _toPoses.length;
    if (n > _toMid.length) {
      final shift = _shiftIn(size);
      final rest = 1 - KineticEase.arrive.transform(p);
      for (var i = 0; i < n; i++) {
        if (i == diff.prefix) i += _toMid.length;
        if (i >= n) break;
        final j = _sharedWith(i);
        final pose = _toPoses[i];
        if (stances != null) pose.follow(stances![j], rest);
        pose
          ..dx += (shift.dx + from.units[j].rect.left - to.units[i].rect.left) *
              rest
          ..dy += shift.dy * rest;
      }
    }
    final inP = _inAt(p);
    final m = _toMid.length;
    for (var k = 0; k < m; k++) {
      final pose = _toPoses[_toMid[k]];
      final local = staggered(inP, _inRanks[k], m, style.stagger);
      style.enter(pose, style.enterCurve.transform(local), _lineHeight, up);
      pose.shine(style.glint(local, _inRanks[k], m));
    }
  }

  /// From a place in [to] to the same place in [from], both sitting in a box
  /// of [size] — the same place on the line: down to its baseline.
  Offset _shiftIn(Size size) =>
      _origin(from, size, fromAlign) -
      _origin(to, size, align) +
      Offset(0, from.lines.first.baseline - to.lines.first.baseline);

  /// The unit of [from] that unit [i] of [to] was, for a shared one.
  int _sharedWith(int i) =>
      i < diff.prefix ? i : from.units.length - (to.units.length - i);

  /// How much of the underlines and backgrounds is the new text's at [p]. They
  /// cross-fade, at the pace of the box they lie in.
  double _decorAt(double p) =>
      p >= 1 ? 1 : widthCurve.transform(p).clamp(0.0, 1.0);

  // --- being cut short -------------------------------------------------------

  /// Whether, at [p], what is leaving is still more there than what is
  /// arriving.
  bool mostlyLeaving(double p) {
    if (_fromMid.isEmpty || _toMid.isEmpty) return false;
    _poseLeaving(p);
    _poseArriving(p, _boxAt(p));
    double presence(List<UnitPose> poses, List<int> of) =>
        of.fold<double>(0, (sum, i) => sum + poses[i].opacity) / of.length;
    return presence(_fromPoses, _fromMid) > presence(_toPoses, _toMid);
  }

  /// How much of the underline of [from], or of [to], is there at [p].
  double decorAt(double p, {required bool ofLeaving}) =>
      ofLeaving ? startDecor * (1 - _decorAt(p)) : _decorAt(p);

  /// How every letter of one of the two texts stands at [p]: [from], or [to].
  List<_Stance> stancesAt(double p, {required bool ofLeaving}) {
    final size = _boxAt(p);
    _poseArriving(p, size);
    if (!ofLeaving) return _toPoses;
    _poseLeaving(p);
    // The shared letters are drawn as the new text's: seen from the old one.
    for (var i = 0; i < _toPoses.length; i++) {
      if (i == diff.prefix) i += _toMid.length;
      if (i >= _toPoses.length) break;
      final j = _sharedWith(i);
      final shift = _shiftIn(size);
      _fromPoses[j]
        ..follow(_toPoses[i])
        ..dx += to.units[i].rect.left - from.units[j].rect.left - shift.dx
        ..dy -= shift.dy;
    }
    return _fromPoses;
  }

  /// What the next exchange has to see out besides its own leaving text, once
  /// [stancesAt] has said how that stands: the traces this one was seeing out,
  /// and the letters of [from], or [to], that are not shared. Then the traces
  /// there is nothing left of.
  (List<_Trace>, List<_Trace>) tracesAt(double p, {required bool ofLeaving}) {
    final all = <_Trace>[];
    for (var i = 0; i < traces.length; i++) {
      final t = traces[i];
      _exit(p, t.poses, t.units, _traceRanks[i], t.stances);
      all.add(_Trace(
          t.text, t.units, t.poses, t.decor * (1 - _decorAt(p)), t.align));
    }
    final decor = decorAt(p, ofLeaving: ofLeaving);
    if (ofLeaving) {
      _poseLeaving(p);
      all.add(_Trace(from, _fromMid, _fromPoses, decor, fromAlign));
    } else {
      all.add(_Trace(to, _toMid, _toPoses, decor, align));
    }
    bool there(_Trace t) =>
        (t.text.hasDecorations && t.decor > 0.02) ||
        t.units.any((u) => t.stances[u].opacity > 0.02);
    final kept = all.where(there).toList();
    // A label that changes every frame: the oldest are the faintest.
    while (kept.length > _mostTraces) {
      kept.removeAt(0);
    }
    return (
      kept,
      [
        for (final t in all)
          if (!kept.contains(t)) t
      ]
    );
  }

  static const int _mostTraces = 3;

  @override
  void paint(Canvas canvas, Size size) {
    _painted = size;
    final p = progress.value;
    final toOrigin = _origin(to, size, align);
    if (p >= 1) {
      to.painter.paint(canvas, toOrigin);
      return;
    }
    _paintDecorations(canvas, size, p);
    void letters(ShapedText s, List<_Stance> poses, Offset origin) {
      final frame = TextFrame(shaped: s, progress: p, time: 0, poses: poses);
      for (var i = 0; i < poses.length; i++) {
        final glint = poses[i].glint;
        if (glint == null || glint.a <= 0) continue;
        frame.ink.add(InkPass(
          units: [i],
          color: glint,
          blendMode: BlendMode.srcATop,
        ));
      }
      paintLetters(canvas, frame, origin);
    }

    for (var i = 0; i < traces.length; i++) {
      final t = traces[i];
      _exit(p, t.poses, t.units, _traceRanks[i], t.stances);
      letters(t.text, t.poses, _origin(t.text, size, t.align));
    }
    if (_fromMid.isNotEmpty) {
      _poseLeaving(p);
      letters(from, _fromPoses, _origin(from, size, fromAlign));
    }
    _poseArriving(p, size);
    letters(to, _toPoses, toOrigin);
  }

  /// The underlines and backgrounds lie under the letters and do not move with
  /// them: the old ones fade into the new. Added up, not laid over one
  /// another, so where both are the same nothing shows of it.
  void _paintDecorations(Canvas canvas, Size size, double p) {
    final e = _decorAt(p);
    final all = [
      for (final t in traces) (t.text, t.align, t.decor * (1 - e)),
      (from, fromAlign, startDecor * (1 - e)),
      (to, align, e),
    ].where((d) => d.$1.hasDecorations && d.$3 > 0).toList();
    if (all.isEmpty) return;
    var bounds = Rect.zero;
    for (final (text, align, _) in all) {
      bounds = bounds
          .expandToInclude(text.paintBounds.shift(_origin(text, size, align)));
    }
    canvas.saveLayer(bounds, Paint());
    for (final (text, align, weight) in all) {
      final origin = _origin(text, size, align);
      canvas.saveLayer(
          bounds,
          Paint()
            ..color = Color.fromRGBO(0, 0, 0, weight)
            ..blendMode = BlendMode.plus);
      canvas.translate(origin.dx, origin.dy);
      text.paintDecorations(canvas);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MorphPainter oldDelegate) =>
      stale ||
      oldDelegate.from != from ||
      oldDelegate.to != to ||
      oldDelegate.diff.prefix != diff.prefix ||
      oldDelegate.diff.suffix != diff.suffix ||
      oldDelegate.progress != progress ||
      oldDelegate.style != style ||
      oldDelegate.align != align ||
      oldDelegate.fromAlign != fromAlign ||
      oldDelegate.widthCurve != widthCurve ||
      oldDelegate.startSize != startSize ||
      oldDelegate.startDecor != startDecor ||
      !identical(oldDelegate.stances, stances) ||
      !identical(oldDelegate.traces, traces);
}
