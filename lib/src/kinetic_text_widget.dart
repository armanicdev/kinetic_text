import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'effect.dart';
import 'frame.dart';
import 'loop_clock.dart';
import 'painter.dart';
import 'shape_spec.dart';
import 'shaped_text.dart';

/// A piece of a [KineticText.rich] label: text, an optional style override,
/// and effects that apply to THIS run's units only — a rainbow on one word, a
/// highlight under another.
@immutable
class TextRun {
  /// A run of [text] with its own [style] and [effects].
  const TextRun(this.text, {this.style, this.effects = const []});

  /// The run's text.
  final String text;

  /// Merged over the label's base style.
  final TextStyle? style;

  /// Effects scoped to this run. They stagger over the run's own units, so a
  /// cascade on one word starts at that word's first letter.
  final List<TextEffect> effects;

  @override
  bool operator ==(Object other) =>
      other is TextRun &&
      other.text == text &&
      other.style == style &&
      listEquals(other.effects, effects);

  @override
  int get hashCode => Object.hash(text, style, Object.hashAll(effects));
}

/// Drives a [KineticText]'s one-shot progress from outside: play, replay,
/// finish, reverse. Attach one to a widget through [KineticText.controller].
class KineticController {
  _KineticTextState? _state;

  /// The progress animation, once attached.
  Animation<double>? get progress => _state?._progress;

  /// True while a [KineticText] is mounted with this controller.
  bool get isAttached => _state != null;

  /// Play from the start.
  TickerFuture? play() => _state?._play(from: 0);

  /// Same as [play] — reads better at a call site that has already played.
  TickerFuture? replay() => play();

  /// Continue from where it stopped.
  TickerFuture? resume() => _state?._play();

  /// Run the reveal backwards from wherever it is.
  TickerFuture? reverse() => _state?._reverse();

  /// Stop where it is.
  void stop() => _state?._progress.stop();

  /// Jump to the resolved end state.
  void finish() => _state?._progress.value = 1;

  /// Jump to the unrevealed start state.
  void reset() => _state?._progress.value = 0;

  /// Let go of [state] — unless another widget has taken this controller over
  /// since. A keyed replacement mounts the new label before it disposes the
  /// old one.
  void _detach(_KineticTextState state) {
    if (identical(_state, state)) _state = null;
  }
}

/// Text with motion — shaped once, animated per letter, word or line.
///
/// ```dart
/// KineticText(
///   'Fresh harvest, every morning',
///   style: theme.headline,
///   unit: TextUnit.word,
///   effects: const [Rise(distance: 10)],
/// )
///
/// KineticText.rich([
///   const TextRun('Pay '),
///   TextRun('12,000', effects: [Highlight(color: tint)]),
/// ], style: theme.body)
/// ```
///
/// One-shot effects ([Rise], [Glint], [Blur], [Typewriter], the sweep of a
/// [Highlight] or [Underline]) play over [duration] once on mount (or when
/// [replayKey] changes, or from a [KineticController]). Loops ([Shimmer],
/// [Sparkle], [Float], a flowing [GradientInk]) run on their own clock while
/// the widget is on screen, and let go of it whenever they rest: a label
/// standing still between two sweeps schedules no frames.
///
/// Lays out like a [Text]: it reads the ambient [DefaultTextStyle], text
/// scale and bold-text setting, wraps to its constraints, reports intrinsic
/// sizes and a text baseline, and speaks its plain text to assistive
/// technology. Unless told otherwise it reads in the text's OWN direction
/// (see [textDirection]), and every sweep, marker and cursor follows the
/// direction of the words it runs over.
///
/// Every letter moves whole: a moving letter carries all of its ink — the
/// tail and marks of a Kurdish `ڕ`, an italic overhang — and leaves nothing
/// of itself behind (see [ShapedText]).
///
/// Reduced motion (the platform flag, or [reduceMotion]) resolves every
/// one-shot to its end state, stops every loop, and keeps every fill, marker
/// and underline that is not motion.
class KineticText extends StatefulWidget {
  /// A plain label.
  const KineticText(
    String this.text, {
    super.key,
    this.style,
    this.effects = const [],
    this.unit = TextUnit.grapheme,
    this.textAlign,
    this.textDirection,
    this.maxLines,
    this.softWrap,
    this.overflow,
    this.locale,
    this.strutStyle,
    this.pinLineHeight = false,
    this.textHeightBehavior,
    this.autoplay = true,
    this.duration = const Duration(milliseconds: 900),
    this.delay = Duration.zero,
    this.controller,
    this.progress,
    this.replayKey,
    this.reduceMotion,
    this.semanticsLabel,
    this.onEnd,
  }) : runs = null;

  /// A label of several [TextRun]s, each with its own style and effects.
  const KineticText.rich(
    List<TextRun> this.runs, {
    super.key,
    this.style,
    this.effects = const [],
    this.unit = TextUnit.grapheme,
    this.textAlign,
    this.textDirection,
    this.maxLines,
    this.softWrap,
    this.overflow,
    this.locale,
    this.strutStyle,
    this.pinLineHeight = false,
    this.textHeightBehavior,
    this.autoplay = true,
    this.duration = const Duration(milliseconds: 900),
    this.delay = Duration.zero,
    this.controller,
    this.progress,
    this.replayKey,
    this.reduceMotion,
    this.semanticsLabel,
    this.onEnd,
  }) : text = null;

  /// The plain text, for the default constructor.
  final String? text;

  /// The runs, for [KineticText.rich].
  final List<TextRun>? runs;

  /// The base style, merged over the ambient [DefaultTextStyle]; a run's own
  /// style is merged over it.
  final TextStyle? style;

  /// Effects over the whole text. Run-scoped effects come from
  /// [TextRun.effects].
  final List<TextEffect> effects;

  /// What a stagger counts and a pose moves.
  final TextUnit unit;

  /// Null reads the ambient [DefaultTextStyle.textAlign], else start —
  /// where start is the start of the text's own direction ([textDirection]),
  /// so an unaligned Kurdish line sits right and an English one left.
  final TextAlign? textAlign;

  /// The direction the paragraph is laid out in. Null takes the text's OWN
  /// direction — that of its first letter, the HTML `dir="auto"` rule — so a
  /// Kurdish label in an English screen reads right to left (its full stop on
  /// the left, its start aligned right) and an English one in a Kurdish
  /// screen left to right; text with no letter (a figure, an emoji) follows
  /// the ambient [Directionality]. Pass `Directionality.of(context)` to pin a
  /// label to the page's direction instead.
  final TextDirection? textDirection;

  /// Null reads the ambient [DefaultTextStyle.maxLines].
  final int? maxLines;

  /// Whether the text wraps to the width it is given. False breaks only at
  /// its own line breaks. Null reads the ambient [DefaultTextStyle.softWrap].
  final bool? softWrap;

  /// How overflowing text is handled. Null reads the ambient
  /// [DefaultTextStyle.overflow]. [TextOverflow.ellipsis] ellipsizes the last
  /// line; [TextOverflow.visible] never clips; anything else clips to the box
  /// only when the text overflows it (an effect may still paint outside the
  /// box while it moves). [TextOverflow.fade] is treated as clip.
  final TextOverflow? overflow;

  /// Null reads the ambient [Localizations] locale.
  final Locale? locale;

  /// An explicit strut. Takes precedence over [pinLineHeight].
  final StrutStyle? strutStyle;

  /// Force the strut so the box height is the style's line height regardless
  /// of script — a Latin ↔ Arabic swap then never grows the box.
  final bool pinLineHeight;

  /// Null reads the ambient [DefaultTextStyle.textHeightBehavior].
  final TextHeightBehavior? textHeightBehavior;

  /// Play the one-shot effects once on mount.
  final bool autoplay;

  /// Length of the one-shot run.
  final Duration duration;

  /// Wait before the autoplay starts. Cancelled if the widget unmounts first.
  final Duration delay;

  /// External play control.
  final KineticController? controller;

  /// Drive the one-shot progress from outside instead of the internal clock —
  /// a scroll position, a parent's controller. [autoplay], [duration], [delay]
  /// and [controller] are ignored when set.
  final Animation<double>? progress;

  /// A change replays the one-shot effects.
  final Object? replayKey;

  /// Null reads the platform "disable animations" flag.
  final bool? reduceMotion;

  /// Null speaks the plain text.
  final String? semanticsLabel;

  /// Called when the one-shot run completes. Under reduced motion a run is
  /// over as soon as it starts, and is reported all the same — just after the
  /// frame, never during a build.
  final VoidCallback? onEnd;

  /// The plain text, whichever constructor was used.
  String get plainText => text ?? runs!.map((r) => r.text).join();

  /// Every effect that runs on its own clock.
  Iterable<TextEffect> get _loops sync* {
    for (final e in effects) {
      if (e.continuous) yield e;
    }
    for (final r in runs ?? const <TextRun>[]) {
      for (final e in r.effects) {
        if (e.continuous) yield e;
      }
    }
  }

  @override
  State<KineticText> createState() => _KineticTextState();
}

class _KineticTextState extends State<KineticText>
    with TickerProviderStateMixin {
  late final AnimationController _progress;
  late final LoopClock _clock = LoopClock(this, (time) {
    var next = double.infinity;
    for (final e in widget._loops) {
      final n = e.nextChange(time);
      if (n.isNaN || n <= time) return time;
      if (n < next) next = n;
    }
    return next;
  });

  /// What the last frame painted was made of.
  final _FrameReads _reads = _FrameReads();
  Timer? _delayTimer;
  bool _reduced = false;
  bool _autoplayed = false;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(
      vsync: this,
      duration: widget.duration,
      // Nothing to play is not a run that has ended: no onEnd.
      value: widget.autoplay && widget.progress == null ? 0 : 1,
    )
      ..addStatusListener(_onStatus)
      ..addListener(_onProgress);
    widget.controller?._state = this;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readMotionSetting();
    _scheduleAutoplay();
    _syncClock();
  }

  void _readMotionSetting() {
    final reduced = widget.reduceMotion ??
        MediaQuery.maybeDisableAnimationsOf(context) ??
        false;
    if (reduced == _reduced) return;
    _reduced = reduced;
    if (!reduced) return;
    // Whatever was playing, or about to, is over.
    final interrupted = _progress.isAnimating || _delayTimer != null;
    _cancelDelay();
    _settle(1, ended: interrupted);
  }

  void _scheduleAutoplay() {
    if (_autoplayed || !widget.autoplay || widget.progress != null) return;
    _autoplayed = true;
    if (_reduced || widget.delay == Duration.zero) {
      _play(from: 0);
    } else {
      _progress.value = 0;
      _delayTimer = Timer(widget.delay, () {
        _delayTimer = null;
        if (mounted) _play(from: 0);
      });
    }
  }

  void _cancelDelay() {
    _delayTimer?.cancel();
    _delayTimer = null;
  }

  @override
  void didUpdateWidget(KineticText old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?._detach(this);
      widget.controller?._state = this;
    }
    _progress.duration = widget.duration;
    _readMotionSetting();
    if (widget.replayKey != old.replayKey && widget.progress == null) {
      _cancelDelay();
      _play(from: 0);
    }
    if (!listEquals(old.effects, widget.effects) ||
        !listEquals(old.runs, widget.runs)) {
      _clock.refresh();
    }
    _syncClock();
  }

  TickerFuture _play({double? from}) {
    if (_reduced) {
      return _settle(1, ended: from != null || _progress.value < 1);
    }
    return _progress.forward(from: from);
  }

  TickerFuture _reverse() {
    if (_reduced) return _settle(0, ended: false);
    return _progress.reverse();
  }

  /// Under reduced motion: be at [value], now. A run that [ended] this way is
  /// reported like any other, a moment later — this may be a build, and the
  /// callback may well rebuild something.
  TickerFuture _settle(double value, {required bool ended}) {
    _settling = true;
    _progress.value = value;
    _settling = false;
    if (ended) {
      scheduleMicrotask(() {
        if (mounted) widget.onEnd?.call();
      });
    }
    return TickerFuture.complete();
  }

  bool _settling = false;

  void _onStatus(AnimationStatus s) {
    if (s == AnimationStatus.completed && !_settling) widget.onEnd?.call();
  }

  /// A run nothing on screen reads (a tint, a still gradient) and nobody waits
  /// for is cut short: it would only keep the display awake.
  void _onProgress() {
    if (_progress.isAnimating &&
        _reads.progress == false &&
        widget.onEnd == null &&
        widget.controller == null) {
      _progress.value = 1;
    }
  }

  /// Run the clock only while some effect needs it — a loop, or a cursor
  /// still blinking — and never under reduced motion.
  void _syncClock() {
    if (!_reduced && widget._loops.isNotEmpty) {
      _clock.start();
    } else {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _cancelDelay();
    widget.controller?._detach(this);
    _clock.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final defaults = DefaultTextStyle.of(context);
    var style = defaults.style.merge(widget.style);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final text = widget.plainText;
    final direction = widget.textDirection ??
        ShapedText.directionOf(text) ??
        Directionality.maybeOf(context) ??
        TextDirection.ltr;
    final scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final align = widget.textAlign ?? defaults.textAlign ?? TextAlign.start;
    final maxLines = widget.maxLines ?? defaults.maxLines;
    final overflow = widget.overflow ?? defaults.overflow;
    final locale = widget.locale ?? Localizations.maybeLocaleOf(context);
    final heightBehavior =
        widget.textHeightBehavior ?? defaults.textHeightBehavior;
    final strut = widget.strutStyle ??
        (widget.pinLineHeight
            ? StrutStyle.fromTextStyle(style, forceStrutHeight: true)
            : null);

    final runs = widget.runs;
    final InlineSpan span;
    final ranges = <(int, int)>[];
    final runEffects = <List<TextEffect>>[];
    if (runs == null) {
      span = TextSpan(text: widget.text, style: style);
    } else {
      var offset = 0;
      final children = <InlineSpan>[];
      for (final r in runs) {
        ranges.add((offset, offset + r.text.length));
        offset += r.text.length;
        children.add(TextSpan(text: r.text, style: r.style));
        runEffects.add(r.effects);
      }
      span = TextSpan(style: style, children: children);
    }

    return _KineticRenderWidget(
      spec: ShapeSpec(
        span: span,
        text: text,
        runRanges: ranges,
        direction: direction,
        scaler: scaler,
        align: align,
        maxLines: maxLines,
        ellipsis: overflow == TextOverflow.ellipsis ? '…' : null,
        strut: strut,
        locale: locale,
        heightBehavior: heightBehavior,
        unit: widget.unit,
      ),
      softWrap: widget.softWrap ?? defaults.softWrap,
      effects: widget.effects,
      runEffects: runEffects,
      progress: widget.progress ?? _progress,
      clock: _clock,
      reads: _reads,
      reduced: _reduced,
      clipOverflow: overflow != TextOverflow.visible,
      label: widget.semanticsLabel ?? text,
    );
  }
}

/// What the render object tells its state about the last frame it painted.
class _FrameReads {
  /// Whether the frame depended on the one-shot progress; null before there
  /// was one, and after the effects changed.
  bool? progress;
}

class _KineticRenderWidget extends LeafRenderObjectWidget {
  const _KineticRenderWidget({
    required this.spec,
    required this.softWrap,
    required this.effects,
    required this.runEffects,
    required this.progress,
    required this.clock,
    required this.reads,
    required this.reduced,
    required this.clipOverflow,
    required this.label,
  });

  final ShapeSpec spec;
  final bool softWrap;
  final List<TextEffect> effects;
  final List<List<TextEffect>> runEffects;
  final Animation<double> progress;
  final ValueListenable<double> clock;
  final _FrameReads reads;
  final bool reduced;
  final bool clipOverflow;
  final String label;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderKineticText(
        spec,
        softWrap,
        effects,
        runEffects,
        progress,
        clock,
        reads,
        reduced,
        clipOverflow,
        label,
      );

  @override
  void updateRenderObject(
      BuildContext context, _RenderKineticText renderObject) {
    renderObject
      ..spec = spec
      ..softWrap = softWrap
      ..effects = effects
      ..runEffects = runEffects
      ..progress = progress
      ..clock = clock
      ..reduced = reduced
      ..clipOverflow = clipOverflow
      ..label = label;
  }
}

/// The render object: owns the [ShapedText], re-shapes only when a shaping
/// input changes or a new width sets the lines differently, reports intrinsics
/// and a baseline like a paragraph, repaints on the progress and clock, and is
/// its own repaint boundary so a moving letter never re-records the surface
/// around it.
class _RenderKineticText extends RenderBox
    with RelayoutWhenSystemFontsChangeMixin {
  // Positional so the private fields can be initializing formals.
  _RenderKineticText(
    this._spec,
    this._softWrap,
    this._effects,
    this._runEffects,
    this._progress,
    this._clock,
    this._reads,
    this._reduced,
    this._clipOverflow,
    this._label,
  );

  final _FrameReads _reads;

  ShapedText? _shaped;
  double _shapedMinWidth = double.nan;
  double _shapedMaxWidth = double.nan;

  /// For intrinsics and dry layout: no unit boxes, laid out over and over.
  TextPainter? _measurer;

  /// Each effect with its slice; null until the next paint needs it.
  List<(TextEffect, UnitSlice)>? _bound;
  List<UnitPose> _poses = const [];

  ShapeSpec _spec;
  set spec(ShapeSpec value) {
    final change = value.compareTo(_spec);
    if (change == RenderComparison.identical) return;
    final direction = _spec.direction;
    _spec = value;
    if (change == RenderComparison.layout) {
      _dropShape();
      markNeedsLayout();
      if (value.direction != direction) markNeedsSemanticsUpdate();
      return;
    }
    // A new colour: the letters stay where they are.
    _measurer?.text = value.span;
    _shaped?.reink(value.span);
    markNeedsPaint();
  }

  bool _softWrap;
  set softWrap(bool value) {
    if (value == _softWrap) return;
    _softWrap = value;
    markNeedsLayout();
  }

  List<TextEffect> _effects;
  set effects(List<TextEffect> value) {
    if (listEquals(value, _effects)) return;
    _effects = value;
    _unbind();
  }

  List<List<TextEffect>> _runEffects;
  set runEffects(List<List<TextEffect>> value) {
    var same = value.length == _runEffects.length;
    for (var i = 0; same && i < value.length; i++) {
      same = listEquals(value[i], _runEffects[i]);
    }
    if (same) return;
    _runEffects = value;
    _unbind();
  }

  void _unbind() {
    _bound = null;
    _reads.progress = null;
    markNeedsPaint();
  }

  Animation<double> _progress;
  set progress(Animation<double> value) {
    if (identical(value, _progress)) return;
    if (attached) _progress.removeListener(_onProgress);
    _progress = value;
    if (attached) _progress.addListener(_onProgress);
    markNeedsPaint();
  }

  ValueListenable<double> _clock;
  set clock(ValueListenable<double> value) {
    if (identical(value, _clock)) return;
    if (attached) _clock.removeListener(markNeedsPaint);
    _clock = value;
    if (attached) _clock.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  bool _reduced;
  set reduced(bool value) {
    if (value == _reduced) return;
    _reduced = value;
    _unbind();
  }

  bool _clipOverflow;
  set clipOverflow(bool value) {
    if (value == _clipOverflow) return;
    _clipOverflow = value;
    markNeedsPaint();
  }

  String _label;
  set label(String value) {
    if (value == _label) return;
    _label = value;
    markNeedsSemanticsUpdate();
  }

  /// The run moved on. A frame that never read it would come out the same.
  void _onProgress() {
    if (_reads.progress != false) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(_onProgress);
    _clock.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress.removeListener(_onProgress);
    _clock.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void systemFontsDidChange() {
    super.systemFontsDidChange();
    _dropShape(); // measured in the font that stood in for the one just loaded
  }

  void _dropShape() {
    _shaped?.dispose();
    _shaped = null;
    _bound = null;
    _measurer?.dispose();
    _measurer = null;
  }

  @override
  void dispose() {
    _dropShape();
    super.dispose();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool hitTestSelf(Offset position) => true;

  /// The effects that act on this frame, each with its slice. A text nothing
  /// acts on is never measured letter by letter.
  List<(TextEffect, UnitSlice)> _bind(ShapedText shaped) {
    bool acts(TextEffect e) => !_reduced || !e.motionOnly;
    final whole = [
      for (final e in _effects)
        if (acts(e)) e
    ];
    final scoped = [
      for (var i = 0;
          i < _runEffects.length && i < shaped.runRanges.length;
          i++)
        for (final e in _runEffects[i])
          if (acts(e)) (e, i),
    ];
    if (whole.isEmpty && scoped.isEmpty) return const [];
    final n = shaped.units.length;
    if (_poses.length != n) _poses = List.generate(n, (_) => UnitPose());
    final all = UnitSlice(List.generate(n, (i) => i, growable: false));
    final slices = <int, UnitSlice>{};
    return [
      for (final e in whole) (e, all),
      for (final (e, run) in scoped)
        (e, slices[run] ??= UnitSlice(shaped.unitsOfRun(run))),
    ];
  }

  /// The width lines wrap at, for a box [maxWidth] wide.
  double _wrapAt(double maxWidth) =>
      _softWrap || _spec.ellipsis != null ? maxWidth : double.infinity;

  void _shape(double minWidth, double maxWidth) {
    final shaped = _shaped;
    if (shaped != null) {
      if (_shapedMinWidth == minWidth && _shapedMaxWidth == maxWidth) return;
      if (!shaped.refit(minWidth: minWidth, maxWidth: maxWidth)) {
        shaped.dispose();
        _shaped = null;
      }
    }
    if (_shaped == null) {
      _shaped = _spec.shape(minWidth: minWidth, maxWidth: maxWidth);
      _bound = null;
    }
    _shapedMinWidth = minWidth;
    _shapedMaxWidth = maxWidth;
  }

  TextPainter _measure(double minWidth, double maxWidth) =>
      (_measurer ??= _spec.painter())
        ..layout(minWidth: minWidth, maxWidth: _wrapAt(maxWidth));

  @override
  double computeMinIntrinsicWidth(double height) =>
      _measure(0, double.infinity).minIntrinsicWidth;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _measure(0, double.infinity).maxIntrinsicWidth;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _measure(width, width).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _measure(width, width).height;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints
      .constrain(_measure(constraints.minWidth, constraints.maxWidth).size);

  @override
  double? computeDryBaseline(
          BoxConstraints constraints, TextBaseline baseline) =>
      _measure(constraints.minWidth, constraints.maxWidth)
          .computeDistanceToActualBaseline(baseline);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _shaped?.baselineOffset(baseline);

  @override
  void performLayout() {
    _shape(constraints.minWidth, _wrapAt(constraints.maxWidth));
    size = constraints.constrain(_shaped!.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final shaped = _shaped!;
    final canvas = context.canvas;
    final clip = _clipOverflow &&
        (shaped.width > size.width || shaped.height > size.height);
    if (clip) {
      canvas.save();
      canvas.clipRect(offset & size, doAntiAlias: false);
    }
    final effects = _bound ??= _bind(shaped);
    if (effects.isEmpty) {
      shaped.painter.paint(canvas, offset);
      _reads.progress = false;
    } else {
      final frame = composeFrame(
        shaped: shaped,
        effects: effects,
        progress: _progress.value,
        time: _clock.value,
        reduced: _reduced,
        poses: _poses,
      );
      paintFrame(canvas, frame, origin: offset);
      _reads.progress = frame.readsProgress;
    }
    if (clip) canvas.restore();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..label = _label
      ..textDirection = _spec.direction;
  }
}
