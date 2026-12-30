import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

/// The grain of a piece of kinetic text — what a stagger counts, what a pose
/// moves, what an ink pass paints.
enum TextUnit {
  /// One user-perceived character (a grapheme cluster): `e`, `é`, a joined
  /// Arabic letter, a flag emoji. Whitespace is never a unit — it has no ink.
  /// Characters the font draws as ONE glyph (a ligature) are one unit, so a
  /// moving letter never carries half a glyph.
  grapheme,

  /// A run of non-whitespace graphemes.
  word,

  /// One laid-out line.
  line,
}

/// One unit of a [ShapedText]: its code-unit range, its physical box, and the
/// line it sits on. Units are numbered in READING order (by text offset), so a
/// stagger over `index` reads first-to-last in every script, while `rect` is
/// physical — the leftmost box of an Arabic line is its LAST unit.
class UnitBox {
  /// A unit at [index] covering `[start, end)` of the text, laid out in [rect]
  /// on [line].
  const UnitBox({
    required this.index,
    required this.start,
    required this.end,
    required this.rect,
    required this.line,
    required this.direction,
  });

  /// Position in reading order, `0 ≤ index < units.length`.
  final int index;

  /// Code-unit range in the plain text, `[start, end)`.
  final int start;

  /// End (exclusive) of the code-unit range.
  final int end;

  /// The union of the unit's glyph boxes, in the painter's coordinate space.
  /// The last unit of a truncated text takes the ellipsis with it.
  final Rect rect;

  /// Zero-based line the unit is laid out on — the first, for a long word
  /// broken over several.
  final int line;

  /// Direction of the unit's own run (a Latin word inside an Arabic sentence
  /// is LTR).
  final TextDirection direction;

  /// The centre of [rect].
  Offset get center => rect.center;

  /// The width of [rect].
  double get width => rect.width;

  @override
  String toString() => 'UnitBox#$index[$start,$end) line $line $rect';
}

/// One line of a shaped paragraph — where its units sit and where an
/// underline goes.
class LineBand {
  /// Line [index] spanning [top]..[bottom] and [left]..[right], with its
  /// [baseline].
  const LineBand({
    required this.index,
    required this.top,
    required this.bottom,
    required this.baseline,
    required this.left,
    required this.right,
  });

  /// Zero-based line number.
  final int index;

  /// Top edge of the line box.
  final double top;

  /// Bottom edge of the line box.
  final double bottom;

  /// The alphabetic baseline, in the same space as [top].
  final double baseline;

  /// Left edge of the line's ink.
  final double left;

  /// Right edge of the line's ink.
  final double right;

  /// `bottom - top`.
  double get height => bottom - top;

  /// The line box as a rect.
  Rect get rect => Rect.fromLTRB(left, top, right, bottom);
}

/// A paragraph shaped ONCE — one [TextPainter] for the whole text, so cursive
/// joins, ligatures, kerning and bidi ordering are all resolved by the engine
/// that knows how — plus the box of every unit inside it, so an effect can
/// move, fade, scale or recolour a single cluster. That is what keeps an
/// animated Kurdish or Arabic label joined: nothing is ever laid out as a
/// separate string.
///
/// ## Glyph-exact units
///
/// A glyph's ink does not stop at its box. The tail of a Kurdish `ڕ` and the
/// small V under it reach past the letter's advance, into the next letter's
/// box and below the line; so do an italic `f`, a swash, a stacked Arabic
/// mark. Cutting a moving letter out along its box would slice that ink off
/// the letter and leave it behind on its neighbour.
///
/// So every unit is drawn from a CLASS TWIN: the same paragraph laid out again
/// with the same metrics, in which only one class of units keeps its ink and
/// every other code unit is transparent. Units of one class are never near
/// each other ([classOf]), so clipping a class twin to a generous cell
/// ([cellOf], the unit's box plus [overhang] on every side) yields exactly
/// that unit's glyphs — their tails and marks included, none of their
/// neighbours'. The twins stack back into the original pixel for pixel, and
/// they are built lazily, the first time a unit moves.
///
/// ## What it costs
///
/// One layout to build. The units are measured the first time something asks
/// for them, so a text that only ever rests never pays for them. Each class
/// twin is laid out and recorded once; every frame after that replays the
/// recordings, so a frame costs the same however long the paragraph a letter
/// belongs to.
///
/// Immutable after construction. Re-shape only when an input changes, and
/// [dispose] it when done — it owns native paragraphs and pictures.
class ShapedText {
  /// How many times [shape] has run — a test hook for asserting that a
  /// rebuild did NOT re-lay the paragraph out.
  @visibleForTesting
  static int debugShapeCount = 0;

  /// How far a unit's ink may reach past its box and still move whole, as a
  /// fraction of its line's height (of its font size, on a line lower than
  /// that) — on each side, and below or above its line. Generous for tails and
  /// marks (a `ڕ` reaches ~0.2 of a line), small enough that a class needs only
  /// a handful of twins.
  static const double overhang = 0.4;

  ShapedText._({
    required this.painter,
    required this.text,
    required this.unit,
    required this.direction,
    required this.runRanges,
    required double maxWidth,
    required _Lay lay,
  })  : _lay = lay,
        _maxWidth = maxWidth,
        _decorated = _isDecorated(painter.text!);

  /// Shape [span] between [minWidth] and [maxWidth] and index its units.
  ///
  /// [span] may carry children with their own styles ([KineticText.rich]);
  /// [text] must be its plain concatenation. [runRanges] are the code-unit
  /// ranges of the caller's runs, if any, so [unitsOfRun] can resolve them.
  /// [ellipsis] is applied where the painter would apply it (a [maxLines]
  /// overflow).
  factory ShapedText.shape({
    required InlineSpan span,
    required String text,
    required TextDirection direction,
    TextUnit unit = TextUnit.grapheme,
    TextScaler scaler = TextScaler.noScaling,
    TextAlign align = TextAlign.start,
    int? maxLines,
    String? ellipsis,
    double minWidth = 0,
    double maxWidth = double.infinity,
    StrutStyle? strut,
    Locale? locale,
    TextHeightBehavior? textHeightBehavior,
    List<(int, int)> runRanges = const [],
  }) {
    debugShapeCount++;
    TextPainter lay(InlineSpan s, {bool free = false, double? width}) =>
        TextPainter(
          text: s,
          textDirection: direction,
          textScaler: scaler,
          textAlign: free ? TextAlign.left : align,
          maxLines: free ? null : maxLines,
          ellipsis: free ? null : ellipsis,
          strutStyle: strut,
          locale: locale,
          textHeightBehavior: textHeightBehavior,
        )..layout(
            minWidth: free ? 0 : math.min(minWidth, width ?? minWidth),
            maxWidth: free ? double.infinity : width ?? maxWidth,
          );
    final shaped = ShapedText._(
      painter: lay(span),
      maxWidth: maxWidth,
      text: text,
      unit: unit,
      direction: direction,
      runRanges: List.unmodifiable(runRanges),
      lay: lay,
    );
    if (!_measureWhenAsked) {
      shaped
        ..units
        ..lines;
    }
    return shaped;
  }

  /// Set while one of this package's own widgets shapes a text: they measure
  /// it only once something acts on its letters. Anyone else gets it measured,
  /// and can go on reading it after [dispose].
  static bool _measureWhenAsked = false;

  /// The one laid-out painter the resting text is drawn from.
  final TextPainter painter;

  final _Lay _lay;
  final double _maxWidth;

  /// Whether any span carries a decoration or a background.
  bool _decorated;

  /// The plain text.
  final String text;

  /// The grain the units were cut at.
  final TextUnit unit;

  /// The paragraph's direction.
  final TextDirection direction;

  /// The caller's run ranges (code units), in order.
  final List<(int, int)> runRanges;

  late final List<ui.LineMetrics> _metrics = painter.computeLineMetrics();

  /// Every laid-out line, top to bottom.
  late final List<LineBand> lines =
      painter.ellipsis != null && painter.didExceedMaxLines
          ? List.unmodifiable([
              ..._bands.take(_bands.length - 1),
              _withEllipsis(_bands.last),
            ])
          : _bands;

  /// The lines as the engine measures them, an ellipsis left out.
  late final List<LineBand> _bands = List.unmodifiable([
    for (final (i, m) in _metrics.indexed)
      LineBand(
        index: i,
        top: m.baseline - m.ascent,
        bottom: m.baseline - m.ascent + m.height,
        baseline: m.baseline,
        left: m.left,
        right: m.left + m.width,
      ),
  ]);

  LineBand _withEllipsis(LineBand band) {
    var LineBand(:left, :right) = band;
    for (final u in units) {
      for (final (line, rect)
          in _geometry.pieces[u.index] ?? [(u.line, u.rect)]) {
        if (line != band.index) continue;
        left = math.min(left, rect.left);
        right = math.max(right, rect.right);
      }
    }
    return LineBand(
      index: band.index,
      top: band.top,
      bottom: band.bottom,
      baseline: band.baseline,
      left: left,
      right: right,
    );
  }

  late final _Geometry _geometry = _Measure(this).read();

  /// Every unit, in reading order.
  List<UnitBox> get units => _geometry.units;

  /// How many classes the units fall into — how many twins a frame with a
  /// moving unit draws the resting text from.
  int get classCount => _geometry.members.length;

  /// The laid-out size.
  Size get size => painter.size;

  /// The laid-out width — the widest line, within the layout's max width.
  double get width => painter.width;

  /// The laid-out height.
  double get height => painter.height;

  /// The narrowest width the text could be laid out at (its longest word).
  double get minIntrinsicWidth => painter.minIntrinsicWidth;

  /// The width the text wants with no wrapping.
  double get maxIntrinsicWidth => painter.maxIntrinsicWidth;

  /// True for an RTL paragraph.
  bool get isRtl => direction == TextDirection.rtl;

  /// Distance from the top of the paragraph to its first [baseline].
  double baselineOffset(TextBaseline baseline) =>
      painter.computeDistanceToActualBaseline(baseline);

  /// The line a unit sits on.
  LineBand lineOf(UnitBox u) => lines[u.line];

  /// The class of unit [index]: units of one class are far enough apart that
  /// none reaches into another's [cellOf].
  int classOf(int index) => _geometry.classes[index];

  /// Indices of the units that overlap the code-unit range `[start, end)`.
  List<int> unitsInRange(int start, int end) => [
        for (final u in units)
          if (u.start < end && u.end > start) u.index,
      ];

  /// Indices of the units of the caller's [runIndex]-th run.
  List<int> unitsOfRun(int runIndex) {
    final (s, e) = runRanges[runIndex];
    return unitsInRange(s, e);
  }

  /// The tightest rect around a set of units, or [Rect.zero] when empty.
  Rect boundsOf(Iterable<int> indices) {
    final units = this.units;
    return _around(indices, (i) => units[i].rect);
  }

  /// The rect around the [cellOf] every unit of [indices] — all the ink they
  /// can own — or [Rect.zero] when empty.
  Rect cellsOf(Iterable<int> indices) {
    final cells = _geometry.cells;
    return _around(indices, (i) => cells[i]);
  }

  static Rect _around(Iterable<int> indices, Rect Function(int i) rectOf) {
    var left = double.infinity;
    var top = double.infinity;
    var right = double.negativeInfinity;
    var bottom = double.negativeInfinity;
    for (final i in indices) {
      final r = rectOf(i);
      if (r.left < left) left = r.left;
      if (r.top < top) top = r.top;
      if (r.right > right) right = r.right;
      if (r.bottom > bottom) bottom = r.bottom;
    }
    return left > right ? Rect.zero : Rect.fromLTRB(left, top, right, bottom);
  }

  /// The units of [indices] grouped by line, each group's tight rect — what a
  /// highlight or an underline draws, one piece per wrapped line.
  List<(LineBand, Rect)> lineRectsOf(Iterable<int> indices) {
    final byLine = <int, Rect>{};
    void add(int line, Rect rect) {
      final r = byLine[line];
      byLine[line] = r == null ? rect : r.expandToInclude(rect);
    }

    for (final i in indices) {
      final pieces = _geometry.pieces[i];
      if (pieces == null) {
        add(units[i].line, units[i].rect);
      } else {
        for (final (line, rect) in pieces) {
          add(line, rect);
        }
      }
    }
    final keys = byLine.keys.toList()..sort();
    return [for (final k in keys) (lines[k], byLine[k]!)];
  }

  /// The cell a unit's ink is cut from: its box plus [overhang] on each side,
  /// grown by [scale] about its centre, and its line plus [overhang] above
  /// and below — open a full line past the paragraph's top and bottom edges,
  /// where nothing else lives.
  Rect cellOf(UnitBox u, {double scale = 1}) {
    final cell = _geometry.cells[u.index];
    if (scale <= 1) return cell;
    final hw = cell.width / 2 * scale;
    final cx = cell.center.dx;
    return Rect.fromLTRB(cx - hw, cell.top, cx + hw, cell.bottom);
  }

  late final double _tallestLine =
      _bands.fold(0.0, (h, l) => math.max(h, l.height));

  /// Bounds generous enough for a resting paragraph and every cell: the
  /// paragraph plus a line height on every side. The compositor grows this
  /// further for whatever the current frame's poses actually reach.
  Rect get paintBounds => Rect.fromLTRB(-_tallestLine, -_tallestLine,
      width + _tallestLine, height + _tallestLine);

  /// The direction the units of [indices] READ in — the direction of their
  /// first strong character (a letter), or the paragraph's direction when
  /// they hold none (figures, symbols). A Kurdish word in an English label
  /// reads right to left; a sweep over it should too.
  TextDirection readingDirectionOf(Iterable<int> indices) {
    for (final i in indices) {
      final d = _geometry.directionOfUnit(i, text);
      if (d != null) return d;
    }
    return direction;
  }

  // --- twins -----------------------------------------------------------------

  /// Twins asked for by name ([classTwin]); the compositor only keeps [_inks].
  final Map<int, TextPainter> _twins = {};

  /// Per class: its twin's drawing, recorded once and replayed every frame.
  /// Walking a paragraph costs its whole length; replaying a recording under a
  /// clip costs the letters inside the clip.
  final Map<int, ui.Picture> _inks = {};
  ui.Picture? _decorInk;

  /// Outlines by stroke, the least recently drawn first. A few are kept at
  /// once — two words traced in two colours, a focus ring under a reveal — and
  /// a stroke whose colour is animated from outside never piles up.
  final Map<(double, Color?), _Stroke> _strokes = {};
  static const int _maxStrokes = 4;

  /// The paragraph with only class [cls]'s units inked — each in its own
  /// style — and every other code unit transparent. Same layout, same joins.
  TextPainter classTwin(int cls) => _twins[cls] ??= _layTwin(cls);

  /// The same paragraph laid out again with every glyph's ink replaced by a
  /// stroke of [width] — in [color], or in each span's own ink when [color]
  /// is null — so an effect can draw a unit's OUTLINE. Built once per (width,
  /// colour) and owned by this object.
  TextPainter strokedTwin({required double width, Color? color}) {
    final stroke = _strokeOf(width, color);
    return stroke.twin ??= _layStroke(null, width, color);
  }

  TextPainter _layTwin(int cls) => _layInk(
      _Reink(codeClasses: _geometry.codeClasses, cls: cls, plain: _decorated));

  TextPainter _layStroke(int? cls, double width, Color? color) =>
      _layInk(_Reink(
        codeClasses: cls == null ? null : _geometry.codeClasses,
        cls: cls ?? 0,
        stroke: width,
        strokeColor: color,
        plain: true,
      ));

  /// Lay the text out again in other [ink].
  ///
  /// The engine adds up the letters of a line in the pieces they are inked in,
  /// so the sum may differ in its last digit — and in a box that is exactly as
  /// wide as the text, that digit decides whether the last word still fits. A
  /// twin that breaks its lines elsewhere gets a hair more room, or less.
  TextPainter _layInk(_Reink ink) {
    final span = ink.span(painter.text!, _Ink.root);
    final twin = _lay(span);
    if (_breaksLikeText(twin)) return twin;
    final width = _maxWidth.isFinite ? _maxWidth : painter.maxIntrinsicWidth;
    for (final hair in const [0.01, -0.01]) {
      final other = _lay(span, width: width + hair);
      if (_breaksLikeText(other)) {
        twin.dispose();
        return other;
      }
      other.dispose();
    }
    return twin;
  }

  /// Whether any of the text is letter-spaced. It is the spacing that makes the
  /// sums come out otherwise.
  late final bool _spaced = _isSpaced(painter.text!);

  static bool _isSpaced(InlineSpan span) =>
      (span.style?.letterSpacing ?? 0) != 0 ||
      (span.style?.wordSpacing ?? 0) != 0 ||
      span is TextSpan && (span.children?.any(_isSpaced) ?? false);

  /// Whether lines are moved over to where they belong, rather than left where
  /// every line starts out: on the left.
  bool get _aligned => switch (painter.textAlign) {
        TextAlign.left => false,
        TextAlign.start || TextAlign.justify => isRtl,
        TextAlign.end => !isRtl,
        TextAlign.right || TextAlign.center => true,
      };

  bool _breaksLikeText(TextPainter twin) {
    final cut = painter.didExceedMaxLines;
    if (twin.height != painter.height || twin.didExceedMaxLines != cut) {
      return false;
    }
    if (!_spaced || _metrics.length == 1 && !cut) return true;
    final lines = twin.computeLineMetrics();
    if (lines.length != _metrics.length) return false;
    for (var i = 0; i < lines.length; i++) {
      if ((lines[i].width - _metrics[i].width).abs() > 0.1) return false;
    }
    return true;
  }

  _Stroke _strokeOf(double width, Color? color) {
    final key = (width, color);
    final stroke = _strokes.remove(key) ?? _Stroke();
    _strokes[key] = stroke; // the most recently drawn goes last
    if (_strokes.length > _maxStrokes) {
      _strokes.remove(_strokes.keys.first)!.dispose();
    }
    return stroke;
  }

  ui.Picture _inkOf(int cls) {
    final kept = _inks[cls];
    if (kept != null) return kept;
    final twin = _twins[cls];
    return _inks[cls] =
        twin != null ? _record(twin, cls) : _recordOnce(_layTwin(cls), cls);
  }

  ui.Picture _strokeInkOf(int? cls, double width, Color? color) {
    final stroke = _strokeOf(width, color);
    return stroke.inks[cls] ??= cls == null && stroke.twin != null
        ? _record(stroke.twin!, null)
        : _recordOnce(_layStroke(cls, width, color), cls);
  }

  /// Record [twin], which inks the units of class [cls] or, when that is null,
  /// all there is.
  ui.Picture _record(TextPainter twin, int? cls) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final byShift = cls == null ? null : _byShift(twin, cls);
    if (byShift == null) {
      twin.paint(canvas, Offset.zero);
    } else {
      for (final MapEntry(key: dx, value: area) in byShift.entries) {
        canvas.save();
        // Nothing else has ink here: moved as one, there is nothing to cut.
        if (byShift.length > 1) canvas.clipPath(area, doAntiAlias: false);
        twin.paint(canvas, Offset(dx, 0));
        canvas.restore();
      }
    }
    return recorder.endRecording();
  }

  /// Record [twin] and let it go: the recording holds the glyphs it needs.
  ui.Picture _recordOnce(TextPainter twin, int? cls) {
    final picture = _record(twin, cls);
    twin.dispose();
    return picture;
  }

  /// How far [twin] has to be moved for the units of class [cls] to stand where
  /// the text has them, and which cells go with each distance — or null when
  /// they do stand there, which is all but always.
  ///
  /// The engine puts half of the letter spacing before a line that fills its
  /// box to the last digit, and none before one it has to align. Whether a line
  /// does is the same matter of rounding as in [_layInk].
  Map<double, Path>? _byShift(TextPainter twin, int cls) {
    if (!_spaced || !_aligned) return null;
    final lines = twin.computeLineMetrics();
    if (lines.length != _metrics.length) return null;
    final shifts = [
      for (final (i, m) in lines.indexed) _metrics[i].left - m.left
    ];
    if (shifts.every((dx) => dx.abs() < 0.01)) return null;
    final areas = <double, Path>{};
    for (final i in _geometry.members[cls]) {
      (areas[shifts[units[i].line]] ??= Path()).addRect(_geometry.cells[i]);
    }
    return areas;
  }

  /// Decorations and backgrounds only — no glyph ink — in the original's own
  /// style blocks, so an underline or a highlight colour behind moving
  /// letters is drawn once, exactly, and stays on the line.
  void _paintDecorations(Canvas canvas) {
    if (!_decorated) return;
    canvas.drawPicture(
        _decorInk ??= _recordOnce(_layInk(_Reink(decorOnly: true)), null));
  }

  /// Paint exactly the ink of the units of [indices], at rest — their tails
  /// and marks included, none of their neighbours'. With [stroke], their
  /// outline instead, in [strokeColor] or their own ink.
  void paintUnits(
    Canvas canvas,
    Iterable<int> indices, {
    double? stroke,
    Color? strokeColor,
  }) {
    final geometry = _geometry;
    final seen = Uint8List(geometry.units.length);
    final byClass = <int, List<int>>{};
    var count = 0;
    for (final i in indices) {
      if (seen[i] != 0) continue;
      seen[i] = 1;
      (byClass[geometry.classes[i]] ??= <int>[]).add(i);
      count++;
    }
    if (count == 0) return;
    if (count == seen.length) {
      if (stroke != null) {
        canvas.drawPicture(_strokeInkOf(null, stroke, strokeColor));
        return;
      }
      if (!_decorated) {
        painter.paint(canvas, Offset.zero);
        return;
      }
    }
    for (final MapEntry(key: cls, value: members) in byClass.entries) {
      final ink =
          stroke == null ? _inkOf(cls) : _strokeInkOf(cls, stroke, strokeColor);
      if (members.length == geometry.members[cls].length) {
        canvas.drawPicture(ink); // the whole class: nothing to cut away
        continue;
      }
      canvas.save();
      // Hard edges throughout: no ink of this class crosses one, and an
      // aligned rect without antialiasing costs the GPU nothing to clip to.
      if (members.length == 1) {
        canvas.clipRect(geometry.cells[members.first], doAntiAlias: false);
      } else {
        final area = Path();
        for (final i in members) {
          area.addRect(geometry.cells[i]);
        }
        canvas.clipPath(area, doAntiAlias: false);
      }
      canvas.drawPicture(ink);
      canvas.restore();
    }
  }

  /// Paint the whole paragraph at rest except the units marked in [skip]
  /// (indexed by unit) — every class twin with those units' cells cut out,
  /// plus the decorations. Null or all-false [skip] is one plain paint.
  void paintExcept(Canvas canvas, List<bool>? skip) {
    if (skip == null || !skip.contains(true)) {
      painter.paint(canvas, Offset.zero);
      return;
    }
    _paintDecorations(canvas);
    _paintTwins(canvas, skip);
  }

  void _paintTwins(Canvas canvas, List<bool>? skip) {
    final geometry = _geometry;
    for (var c = 0; c < geometry.members.length; c++) {
      final members = geometry.members[c];
      var cut = 0;
      for (final i in members) {
        if (skip != null && skip[i]) cut++;
      }
      if (cut == members.length) continue; // the whole class is elsewhere
      if (cut == 0) {
        canvas.drawPicture(_inkOf(c));
        continue;
      }
      canvas.save();
      for (final i in members) {
        if (skip![i]) {
          canvas.clipRect(geometry.cells[i],
              clipOp: ui.ClipOp.difference, doAntiAlias: false);
        }
      }
      canvas.drawPicture(_inkOf(c));
      canvas.restore();
    }
  }

  void _dropInk() {
    for (final p in _twins.values) {
      p.dispose();
    }
    _twins.clear();
    for (final p in _inks.values) {
      p.dispose();
    }
    _inks.clear();
    _decorInk?.dispose();
    _decorInk = null;
    for (final s in _strokes.values) {
      s.dispose();
    }
    _strokes.clear();
  }

  /// Free the native paragraphs and pictures. The object must not be painted
  /// afterwards.
  void dispose() {
    painter.dispose();
    _dropInk();
  }

  // --- direction -------------------------------------------------------------

  /// The direction [text] reads in by the Unicode paragraph rule (the HTML
  /// `dir="auto"` rule): that of its first strong character — a letter, or a
  /// left-to-right or right-to-left mark — skipping isolated runs. Null when
  /// the text holds no strong character (figures, symbols, emoji), so the
  /// caller can fall back to its surroundings.
  static TextDirection? directionOf(String text) {
    var isolated = 0;
    for (final r in text.runes) {
      switch (r) {
        case 0x2066 || 0x2067 || 0x2068: // LRI, RLI, FSI
          isolated++;
          continue;
        case 0x2069: // PDI
          if (isolated > 0) isolated--;
          continue;
        case 0x200E: // LRM
          if (isolated == 0) return TextDirection.ltr;
          continue;
        case 0x200F || 0x061C: // RLM, ALM
          if (isolated == 0) return TextDirection.rtl;
          continue;
      }
      if (isolated > 0 || !_isLetter(r)) continue;
      return _isRtlBlock(r) ? TextDirection.rtl : TextDirection.ltr;
    }
    return null;
  }

  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);

  static bool _isLetter(int r) {
    if (r < 0x80) return (r | 0x20) >= 0x61 && (r | 0x20) <= 0x7A;
    return _letter.hasMatch(String.fromCharCode(r));
  }

  /// Blocks whose letters are all right-to-left: Hebrew through Arabic
  /// Extended-A, the Hebrew and Arabic presentation forms, and the
  /// supplementary right-to-left planes.
  static bool _isRtlBlock(int r) =>
      (r >= 0x0590 && r <= 0x08FF) ||
      (r >= 0xFB1D && r <= 0xFDFF) ||
      (r >= 0xFE70 && r <= 0xFEFF) ||
      (r >= 0x10800 && r <= 0x10FFF) ||
      (r >= 0x1E800 && r <= 0x1EFFF);

  /// Every span counts, one that only carries a style for its children too.
  static bool _isDecorated(InlineSpan span) {
    final style = span.style;
    if (style != null &&
        ((style.decoration != null &&
                style.decoration != TextDecoration.none) ||
            style.background != null ||
            style.backgroundColor != null)) {
      return true;
    }
    return span is TextSpan && (span.children?.any(_isDecorated) ?? false);
  }
}

/// What this package's own widgets ask of a [ShapedText] and nobody else needs
/// to. Hidden from the package's exports.
extension ShapedTextInternals on ShapedText {
  /// What [shape] makes, measured only once something asks for its units: a
  /// text that just rests never pays for them.
  static ShapedText lazily(ShapedText Function() shape) {
    ShapedText._measureWhenAsked = true;
    try {
      return shape();
    } finally {
      ShapedText._measureWhenAsked = false;
    }
  }

  /// Whether an underline or a background is drawn apart from the letters.
  bool get hasDecorations => _decorated;

  /// Paint the underlines and backgrounds alone.
  void paintDecorations(Canvas canvas) => _paintDecorations(canvas);

  /// [ShapedText.paintExcept] without the underlines and backgrounds.
  void paintBare(Canvas canvas, List<bool>? skip) => _paintTwins(canvas, skip);

  /// The font size each unit is set in, before any text scaling.
  List<double> get fontSizes => _fontSizesOf(units, painter.text!);

  /// The height of the tallest line.
  double get tallestLine => _tallestLine;

  /// Paint one unit at rest, whole: [ShapedText.paintUnits] for the letter
  /// that is about to move, with nothing to collect or group.
  void paintUnit(Canvas canvas, int index) {
    canvas.save();
    canvas.clipRect(_geometry.cells[index], doAntiAlias: false);
    canvas.drawPicture(_inkOf(_geometry.classes[index]));
    canvas.restore();
  }

  /// Lay the text out for another width and tell whether every glyph stayed
  /// where it was — a one-line label in a box that is resizing. When it did,
  /// units and recordings are all still good; when it did not, this object is
  /// spent and the text must be shaped again.
  bool refit({required double minWidth, required double maxWidth}) {
    final before = _metrics; // read before the painter moves on
    painter.layout(minWidth: minWidth, maxWidth: maxWidth);
    return listEquals(painter.computeLineMetrics(), before);
  }

  /// Take on the ink of [span], which differs from the current one in paint
  /// only (a colour, a decoration). Nothing is measured again.
  void reink(InlineSpan span) {
    assert(
      painter.text!.compareTo(span).index <= RenderComparison.paint.index,
      'only paint may differ',
    );
    painter.text = span;
    _decorated = ShapedText._isDecorated(span);
    _dropInk();
  }
}

/// The font size each of [units] of [span] is set in, before any text scaling —
/// the largest in it, for a word or a line that has several.
List<double> _fontSizesOf(List<UnitBox> units, InlineSpan span) {
  final sizes = List<double>.filled(units.length, 0);
  var offset = 0;
  var next = 0; // the first unit that goes on past [offset]
  void walk(InlineSpan span, double above) {
    final size = span.style?.fontSize ?? above;
    offset += span is TextSpan ? span.text?.length ?? 0 : 1;
    for (var i = next; i < units.length && units[i].start < offset; i++) {
      sizes[i] = math.max(sizes[i], size);
      if (units[i].end <= offset) next = i + 1;
    }
    if (span is! TextSpan) return;
    for (final c in span.children ?? const <InlineSpan>[]) {
      walk(c, size);
    }
  }

  walk(span, kDefaultFontSize);
  return sizes;
}

/// Lays a span out as the text it stands for was, if need be in another
/// [width] — or [free] of everything that wraps, cuts or aligns it, to see how
/// wide its letters are by themselves.
typedef _Lay = TextPainter Function(InlineSpan span,
    {bool free, double? width});

/// One stroke's outlines: the whole text's twin if it was asked for by name,
/// and a recording per class (null = the whole text).
class _Stroke {
  TextPainter? twin;
  final Map<int?, ui.Picture> inks = {};

  void dispose() {
    twin?.dispose();
    for (final p in inks.values) {
      p.dispose();
    }
  }
}

/// Where everything is: the units, the cells their ink is cut from and the
/// classes that keep neighbours apart.
class _Geometry {
  _Geometry({
    required this.units,
    required this.pieces,
    required this.cells,
    required this.classes,
    required this.members,
    required this.codeClasses,
  }) : _directions = Uint8List(units.length);

  final List<UnitBox> units;

  /// The units laid out over several lines, as one rect per line.
  final Map<int, List<(int, Rect)>> pieces;
  final List<Rect> cells;

  /// Per unit, its class.
  final List<int> classes;

  /// Per class, its units.
  final List<List<int>> members;

  /// Per code unit of the text, the class that inks it, or -1.
  final Int32List codeClasses;

  /// Per unit: 0 not looked at yet, 1 no letter, 2 left to right, 3 right to
  /// left. Only the first letters of a slice are ever asked.
  final Uint8List _directions;

  TextDirection? directionOfUnit(int i, String text) {
    if (_directions[i] == 0) {
      final d =
          ShapedText.directionOf(text.substring(units[i].start, units[i].end));
      _directions[i] = d == null ? 1 : (d == TextDirection.ltr ? 2 : 3);
    }
    return switch (_directions[i]) {
      2 => TextDirection.ltr,
      3 => TextDirection.rtl,
      _ => null,
    };
  }
}

/// Reads a [_Geometry] off a laid-out paragraph.
class _Measure {
  _Measure(this.shaped)
      : painter = shaped.painter,
        text = shaped.text,
        lines = shaped._bands;

  final ShapedText shaped;
  final TextPainter painter;
  final String text;
  final List<LineBand> lines;
  final List<UnitBox> units = [];
  final Map<int, List<(int, Rect)>> pieces = {};

  _Geometry read() {
    switch (shaped.unit) {
      case TextUnit.grapheme:
        _graphemes();
        _joinLigatures();
      case TextUnit.word:
        _words();
      case TextUnit.line:
        _lines();
    }
    _adoptEllipsis();
    final sizes = _fontSizesOf(units, painter.text!);
    final cells = [
      for (final (i, u) in units.indexed)
        _cellFor(u, painter.textScaler.scale(sizes[i])),
    ];
    if (_loneEllipsis case final rect?) {
      cells.last = cells.last.expandToInclude(rect);
    }
    final classes = _classify(cells);
    final members = <List<int>>[];
    for (var i = 0; i < classes.length; i++) {
      while (members.length <= classes[i]) {
        members.add(<int>[]);
      }
      members[classes[i]].add(i);
    }
    // Everything up to the next unit goes with this one: the space after it
    // (which has no ink), a mark with no width of its own, and the ellipsis,
    // which the engine sets in the style of the last character it follows.
    final codeClasses = Int32List(text.length)..fillRange(0, text.length, -1);
    for (var i = 0; i < units.length; i++) {
      final start = i == 0 ? 0 : units[i].start;
      final end = i + 1 < units.length ? units[i + 1].start : text.length;
      codeClasses.fillRange(start, end, classes[i]);
    }
    return _Geometry(
      units: List.unmodifiable(units),
      pieces: pieces,
      cells: cells,
      classes: classes,
      members: members,
      codeClasses: codeClasses,
    );
  }

  List<ui.TextBox> _boxes(int start, int end) {
    final boxes = _boxesAsGiven(start, end);
    if (_slips.isEmpty) return boxes;
    return [for (final b in boxes) _inPlace(b)];
  }

  List<ui.TextBox> _boxesAsGiven(int start, int end) =>
      painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: ui.BoxHeightStyle.max,
      );

  /// The lines on which the engine boxes letters further to the right than it
  /// draws them: from where on, and how far.
  ///
  /// What hangs out of a line, the space it wraps at or a line break, takes no
  /// room when it is drawn. But where it is not the rightmost of its line, as
  /// in text that reads right to left, the boxes to the right of it are moved
  /// on by its width — a line break's being that of whatever the font has for a
  /// character it does not know.
  late final Map<int, ({double from, double by})> _slips = () {
    final slips = <int, ({double from, double by})>{};
    if (lines.length < 2 &&
        !painter.didExceedMaxLines &&
        !_lineBreak.hasMatch(text)) {
      return slips;
    }
    if (shaped.direction == TextDirection.ltr && !_rtl.hasMatch(text)) {
      return slips;
    }
    // Most lines are boxed as far as they go, and nothing is wrong with them.
    final beyond = <int>{};
    for (final b in _boxesAsGiven(0, text.length)) {
      final line = _lineAt(b.toRect());
      if (b.right > lines[line].right + 0.01) beyond.add(line);
    }
    _lineHint = 0;
    if (beyond.isEmpty) return slips;
    final ranges = _lineRanges();
    for (final (i, (start, end)) in ranges.indexed) {
      final last = i + 1 == ranges.length;
      final next = last ? text.length : ranges[i + 1].$1;
      if (end == next || last && _endsInEllipsis(end)) continue;
      final letters = _boxesAsGiven(start, end);
      if (letters.isEmpty) continue;
      final line = _lineAt(letters.first.toRect());
      if (!beyond.contains(line)) continue;
      final by =
          letters.fold(0.0, (x, b) => math.max(x, b.right)) - lines[line].right;
      if (by <= 0.01) continue; // it is what hangs out that goes further
      var from = double.infinity;
      for (final b in _boxesAsGiven(end, next)) {
        if (_lineAt(b.toRect()) == line) from = math.min(from, b.left);
      }
      slips[line] = (from: from - 0.01, by: by);
    }
    _lineHint = 0;
    return slips;
  }();

  /// Right-to-left letters and marks, as code units.
  static final RegExp _rtl = RegExp('[\u0590-\u08FF\u200F\u202B\u202E\u2067'
      '\uFB1D-\uFDFF\uFE70-\uFEFF\uD802\uD803\uD83A\uD83B]');

  /// Whether the last line shown is cut off with an ellipsis after [end]. One
  /// that has a line break on it is not, whatever comes after.
  bool _endsInEllipsis(int end) {
    if (painter.ellipsis == null || !painter.didExceedMaxLines) return false;
    var at = end;
    while (
        at < text.length && (_isSpace(text[at]) || _marks.hasMatch(text[at]))) {
      if (_lineBreak.hasMatch(text[at])) {
        final two = text.startsWith('\r\n', at); // boxed only as a pair
        return _boxesAsGiven(at, at + (two ? 2 : 1)).isEmpty;
      }
      at++;
    }
    return true;
  }

  static final RegExp _lineBreak =
      RegExp('[\n\u000B\u000C\r\u0085\u2028\u2029]');

  ui.TextBox _inPlace(ui.TextBox b) {
    final slip = _slips[_lineAt(b.toRect())];
    if (slip == null || b.left < slip.from) return b;
    return ui.TextBox.fromLTRBD(
        b.left - slip.by, b.top, b.right - slip.by, b.bottom, b.direction);
  }

  /// Add the unit `[start, end)`, or return false when it has no box of its
  /// own: it is past the last line shown, or it has no width.
  bool _add(int start, int end) {
    final boxes = _boxesOfLetters(start, end);
    if (boxes.isEmpty) return false;
    var rect = boxes.first.toRect();
    var line = _lineAt(rect);
    if (boxes.length > 1) {
      final byLine = <int, Rect>{line: rect};
      for (final b in boxes.skip(1)) {
        final r = b.toRect();
        rect = rect.expandToInclude(r);
        byLine.update(_lineAt(r), (held) => held.expandToInclude(r),
            ifAbsent: () => r);
      }
      if (byLine.length > 1) {
        // A long word broken over several lines.
        final held = byLine.keys.toList()..sort();
        line = held.first;
        pieces[units.length] = [for (final l in held) (l, byLine[l]!)];
      }
    }
    if (rect.width <= 0) {
      pieces.remove(units.length);
      return false;
    }
    units.add(UnitBox(
      index: units.length,
      start: start,
      end: end,
      rect: rect,
      line: line,
      direction: boxes.first.direction,
    ));
    return true;
  }

  /// The boxes of `[start, end)` but for the direction marks in it.
  ///
  /// A mark at the front of a word may stand at the far end of the line,
  /// wherever the change of direction has put it, or on the line before. Nor
  /// can its box be told by having no width: in spaced text it is spaced too.
  List<ui.TextBox> _boxesOfLetters(int start, int end) {
    if (!_marked) return _boxes(start, end);
    final boxes = <ui.TextBox>[];
    var at = start;
    for (final m in _marks.allMatches(text.substring(start, end))) {
      if (start + m.start > at) boxes.addAll(_boxes(at, start + m.start));
      at = start + m.end;
    }
    if (end > at) boxes.addAll(_boxes(at, end));
    return boxes;
  }

  late final bool _marked = _marks.hasMatch(text);

  /// Direction marks, embeddings and isolates, and the joiners and spaces that
  /// have no width: nothing that is ever seen, or moves.
  static final RegExp _marks = RegExp('[\u061C\u200B\u200E\u200F'
      '\u202A-\u202E\u2060-\u2069\uFEFF]+');

  /// How many units in a row may come back without a box before the rest of
  /// the text is taken to be past the last line shown.
  static const int _patience = 16;

  void _graphemes() {
    final truncated = painter.didExceedMaxLines;
    var offset = 0;
    var missing = 0;
    // Where a letter without a box of its own began, until one with a box
    // comes along. Some fonts set a letter with no width, on its neighbour;
    // some engines box a cluster only as a whole. It moves with whatever has
    // the box: no letter is without a unit.
    int? open;
    for (final g in text.characters) {
      final start = offset;
      offset += g.length;
      if (_isSpace(g)) {
        open = null;
        continue;
      }
      if (_marked && _marks.matchAsPrefix(g) != null) continue;
      if (_add(open ?? start, offset)) {
        open = null;
        missing = 0;
      } else if (truncated) {
        if (++missing >= _patience) return;
      } else if (!_format.hasMatch(g) && !_extend(start, offset)) {
        open ??= start;
      }
    }
  }

  /// Characters that say how the text is to be set, most of them unseen. One
  /// without a box is no part of the letter it is written beside.
  static final RegExp _format = RegExp(r'^\p{Cf}+$', unicode: true);

  /// Take `[start, end)` into the unit right before it; false when there is
  /// none, or when it has no box even so.
  bool _extend(int start, int end) {
    if (units.isEmpty || units.last.end != start) return false;
    final last = units.removeLast();
    final held = pieces.remove(last.index);
    if (_add(last.start, end)) return true;
    units.add(last);
    if (held != null) pieces[last.index] = held;
    return false;
  }

  void _words() {
    final truncated = painter.didExceedMaxLines;
    var offset = 0;
    var missing = 0;
    int? wordStart;
    // False once the rest of the text is hidden.
    bool close(int end) {
      final start = wordStart;
      wordStart = null;
      if (start == null || _add(start, end)) {
        if (start != null) missing = 0;
        return true;
      }
      return !truncated || ++missing < _patience;
    }

    for (final g in text.characters) {
      final start = offset;
      offset += g.length;
      if (!_isSpace(g)) {
        wordStart ??= start;
      } else if (!close(start)) {
        return;
      }
    }
    close(offset);
  }

  void _lines() {
    for (final (start, end) in _lineRanges()) {
      if (end > start) _add(start, end);
    }
  }

  /// Every line shown that has a character in it, without the spaces at its
  /// end.
  List<(int, int)> _lineRanges() {
    final ranges = <(int, int)>[];
    // In text order. Asked for by a point in its middle, a short right-to-left
    // line that ends in a line break is taken for the one below it.
    var at = 0;
    while (at < text.length) {
      var range = painter.getLineBoundary(TextPosition(offset: at));
      if (!range.isValid) break; // past the last line shown
      if (range.end <= at) {
        // Where a line wraps, older web engines count the place to the line
        // before: ask a step further on. If none starts here all the same, it
        // is a line break, and belongs to no line.
        range = painter.getLineBoundary(TextPosition(offset: at + 1));
        if (range.start != at || range.end <= at) {
          at++;
          continue;
        }
      }
      // Trim trailing whitespace so the box hugs the ink.
      var end = range.end;
      while (end > range.start && _isSpace(text[end - 1])) {
        end--;
      }
      ranges.add((range.start, end));
      at = range.end;
    }
    return ranges;
  }

  static bool _isSpace(String grapheme) {
    if (grapheme.length == 1) {
      final c = grapheme.codeUnitAt(0);
      if (c > 0x20 && c < 0x7F) return false;
    }
    return grapheme.trim().isEmpty;
  }

  int _lineHint = 0;

  int _lineAt(Rect r) {
    final cy = r.center.dy;
    // Units come in reading order: the line of the last one, or the next.
    for (var i = math.max(0, _lineHint - 1); i < lines.length; i++) {
      if (cy >= lines[i].top && cy < lines[i].bottom) return _lineHint = i;
    }
    // Between bands (rounding) or past the last: nearest by centre.
    var best = 0;
    var bestD = double.infinity;
    for (final l in lines) {
      final d = ((l.top + l.bottom) / 2 - cy).abs();
      if (d < bestD) {
        bestD = d;
        best = l.index;
      }
    }
    return best;
  }

  // --- ligatures -------------------------------------------------------------

  /// Graphemes the font set as ONE glyph (`ffi`, a lam-alef) are one unit:
  /// split, each would carry a slice of the others.
  ///
  /// The engine does not say which graphemes share a glyph: it gives each a
  /// box of its own, cut from the glyph's width one way or another. But it can
  /// be asked, by setting the text again a little differently. Most words show
  /// at once that there is no such glyph in them; the others are gone through
  /// letter by letter.
  void _joinLigatures() {
    // Letters side by side, as first and last unit.
    final spaced = <(int, int)>[];
    final cursive = <(int, int)>[];
    for (var i = 0; i + 1 < units.length; i++) {
      final first = i;
      while (i + 1 < units.length && _sideBySide(units[i], units[i + 1])) {
        i++;
      }
      if (i == first) continue;
      final rtl = units[first].direction == TextDirection.rtl;
      (rtl ? cursive : spaced).add((first, i));
    }
    final ends = <int, int>{}; // first unit of a glyph → its last
    if (spaced.isNotEmpty) _bySpacing(spaced, ends);
    if (cursive.isNotEmpty) _byTurningOff(cursive, ends);
    if (ends.isEmpty) return;

    final merged = <UnitBox>[];
    for (var i = 0; i < units.length; i++) {
      final first = units[i];
      final last = ends[i] ?? i;
      var rect = first.rect;
      while (i < last) {
        rect = rect.expandToInclude(units[++i].rect);
      }
      merged.add(UnitBox(
        index: merged.length,
        start: first.start,
        end: units[last].end,
        rect: rect,
        line: first.line,
        direction: first.direction,
      ));
    }
    units
      ..clear()
      ..addAll(merged);
  }

  static bool _sideBySide(UnitBox a, UnitBox b) =>
      a.end == b.start && a.line == b.line && a.direction == b.direction;

  /// Letter spacing is added once to a glyph, and shared out between the
  /// letters in it. Set one pixel closer, a word is a pixel narrower for every
  /// letter — but the two of an `fi` give up only one between them, and so do
  /// the three of an `ffi`: letters that make up one pixel are one glyph.
  void _bySpacing(List<(int, int)> rows, Map<int, int> ends) {
    final closer = shaped._lay(_spacedOut(_loose), free: true);
    rows.retainWhere((row) {
      final (from, to) = row;
      var width = 0.0;
      for (var i = from; i <= to; i++) {
        // Set as two glyphs, a letter and its mark give up a pixel each, and
        // make up for the one an `fi` keeps.
        if (units[i].end - units[i].start > 1) return true;
        width += units[i].width;
      }
      width -= _widthIn(closer, units[from].start, units[to].end);
      return (width.abs() - (to - from + 1)).abs() > 0.05;
    });
    if (rows.isNotEmpty) {
      final change = _Change(units, shaped._lay(_loose, free: true), closer);
      for (final (from, to) in rows) {
        for (var i = from; i < to; i++) {
          var last = i;
          var sum = change.of(i);
          for (var k = i; k < to && sum > 0.01 && sum < 0.99;) {
            sum += change.of(++k);
            if ((sum - 1).abs() < 0.01) last = k;
          }
          while (last < to && change.gap(last, last + 1) < -0.01) {
            last++;
          }
          if (last > i) ends[i] = last;
          i = last;
        }
      }
      change.before.dispose();
    }
    closer.dispose();
  }

  /// Letters that join are not to be spaced, and newer engines do not. But
  /// with ligatures turned off for ONE letter its glyph falls apart: every
  /// letter that was in it takes a width of its own, and no other changes.
  ///
  /// Off for all of them, first. A letter that keeps its width then is part of
  /// no glyph but its own; mostly that is every letter, and the end of it.
  void _byTurningOff(List<(int, int)> rows, Map<int, int> ends) {
    final apart = shaped._lay(
      _without(_ligatures, _loose, const [(0, _everything)]),
      free: true,
    );
    rows.retainWhere((row) {
      final (from, to) = row;
      for (var i = from; i <= to; i++) {
        if ((_widthOf(units[i], apart) - units[i].width).abs() > 0.01) {
          return true;
        }
      }
      return false;
    });
    var left = <(int, int)>[];
    if (rows.isNotEmpty) {
      // A font may also set letters otherwise beside one another, each its own
      // glyph, for the same reason: their widths are no parts of a whole.
      final change = _Change(units, shaped._lay(_loose, free: true), apart);
      final alone = _widthsAlone(rows);
      for (final (from, to) in rows) {
        var first = from;
        for (var i = from; i <= to + 1; i++) {
          final changes = i <= to && change.of(i) > 0.01;
          if (changes && i > first && _partsOfOne(change, i - 1, i, alone)) {
            continue;
          }
          if (i - first == 2 && !_alike(apart, first, i - 1, alone)) {
            ends[first] = i - 1; // apart, they are no longer parts of a whole
          } else if (i - first > 1) {
            left.add((first, i - 1));
          }
          first = changes ? i : i + 1;
        }
      }
      change.before.dispose();
    }
    apart.dispose();
    if (left.isEmpty) return;

    // One letter at a time: the first of every such row at once, and the first
    // past the glyph that is in.
    final sample = _Sample(this, left);
    var going = sample.rows;
    while (going.isNotEmpty) {
      final off = shaped._lay(
        _without(_ligatures, sample.span, [
          for (final (from, _, shift) in going)
            (units[from].start + shift, units[from].end + shift),
        ]),
        free: true,
      );
      final change = _Change(units, sample.set, off);
      final rest = <(int, int, int)>[];
      for (final (from, to, shift) in going) {
        var last = from;
        while (last < to && change.of(last + 1, shift) > 0.01) {
          last++;
        }
        if (last > from) ends[from] = last;
        if (last + 1 < to) rest.add((last + 1, to, shift));
      }
      off.dispose();
      going = rest;
    }
    sample.set.dispose();
  }

  /// How wide each unit of [rows] is all by itself, as the font has it before
  /// any two letters are seen side by side.
  Map<int, double> _widthsAlone(List<(int, int)> rows) {
    // A text in one style has few letters, however long it is.
    final root = painter.text!;
    final plain = root is TextSpan && (root.children?.isEmpty ?? true);
    final known = <String, int>{};
    final ranges = <(int, int)>[];
    final placeOf = <int, int>{}; // unit → its range
    for (final (from, to) in rows) {
      for (var i = from; i <= to; i++) {
        final (start, end) = (units[i].start, units[i].end);
        final letter = plain ? text.substring(start, end) : '';
        final place = plain ? known[letter] : null;
        placeOf[i] = place ?? ranges.length;
        if (place != null) continue;
        known[letter] = ranges.length;
        ranges.add((start, end));
      }
    }
    final set = shaped._lay(
      _without(
        const [..._ligatures, 'calt', 'kern', 'isol'],
        _cut(root, ranges, between: ' '),
        const [(0, _everything)],
      ),
      free: true,
    );
    var at = 0;
    final widths = [
      for (final (start, end) in ranges)
        _widthIn(set, at, (at += end - start + 1) - 1),
    ];
    set.dispose();
    return {for (final i in placeOf.keys) i: widths[placeOf[i]!]};
  }

  static const int _everything = 1 << 30;

  /// The text, to be set free of lines. A very long one is broken here and
  /// there all the same, at a space: thousands of letters along a single line,
  /// the engine's numbers are too coarse to tell a hundredth of a pixel.
  late final InlineSpan _loose =
      text.length > _long ? _broken(painter.text!) : painter.text!;
  static const int _long = 1000;

  static InlineSpan _broken(InlineSpan span) {
    var offset = 0;
    var due = _long;
    InlineSpan walk(InlineSpan s) {
      if (s is! TextSpan) {
        offset += 1;
        return s;
      }
      var t = s.text ?? '';
      while (due - offset < t.length) {
        final at = t.indexOf(' ', math.max(0, due - offset));
        if (at < 0) break;
        t = t.replaceRange(at, at + 1, '\n');
        due = offset + at + _long;
      }
      offset += t.length;
      return TextSpan(
        text: t,
        style: s.style,
        locale: s.locale,
        children: [
          for (final c in s.children ?? const <InlineSpan>[]) walk(c),
        ],
      );
    }

    return walk(span);
  }

  /// Whether units [i] and [j], side by side, may be parts of one glyph. Letters
  /// of their own never overlap; its parts may, where one carries a mark.
  bool _partsOfOne(_Change change, int i, int j, Map<int, double> alone) {
    final gap = change.gap(i, j);
    return gap.abs() > 0.01 ? gap < 0 : _alike(change.before, i, j, alone);
  }

  /// Whether the widths units [i] and [j] have in [painter] are such as one
  /// glyph's is divided into. Engines go by the letters' length in UTF-8, or by
  /// how wide each is [alone] (from Flutter 3.52).
  bool _alike(TextPainter painter, int i, int j, Map<int, double> alone) {
    final a = _widthOf(units[i], painter);
    final b = _widthOf(units[j], painter);
    final even = a / _utf8Length(units[i].start, units[i].end) -
        b / _utf8Length(units[j].start, units[j].end);
    return even.abs() < 0.005 || (a / alone[i]! - b / alone[j]!).abs() < 0.001;
  }

  int _utf8Length(int start, int end) {
    var n = 0;
    for (final r in text.substring(start, end).runes) {
      n += r < 0x80 ? 1 : (r < 0x800 ? 2 : (r < 0x10000 ? 3 : 4));
    }
    return n;
  }

  /// The width of [u] in [painter], where its text stands [shift] code units
  /// further on.
  static double _widthOf(UnitBox u, TextPainter painter, [int shift = 0]) =>
      _widthIn(painter, u.start + shift, u.end + shift);

  static double _widthIn(TextPainter painter, int start, int end) => painter
      .getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: end))
      .fold(0, (w, b) => w + b.right - b.left);

  /// [span] with a pixel more letter spacing — or less, where it has none:
  /// the engine sets no ligatures in text that is spaced out, so spacing that
  /// is not there must not appear.
  static InlineSpan _spacedOut(InlineSpan span) {
    InlineSpan walk(InlineSpan s, {required bool root}) {
      if (s is! TextSpan) return s;
      final own = s.style?.letterSpacing;
      return TextSpan(
        text: s.text,
        style: root || own != null
            ? (s.style ?? const TextStyle())
                .copyWith(letterSpacing: (own ?? 0) + ((own ?? 0) > 0 ? 1 : -1))
            : s.style,
        locale: s.locale,
        children: [
          for (final c in s.children ?? const <InlineSpan>[])
            walk(c, root: false),
        ],
      );
    }

    return walk(span, root: true);
  }

  static const List<String> _ligatures = [
    'liga', 'clig', 'rlig', 'dlig', 'hlig', //
  ];

  /// [span] with [features] turned off for the code units in [ranges] (in
  /// order, not overlapping), whatever features its styles set.
  static InlineSpan _without(
    List<String> features,
    InlineSpan span,
    List<(int, int)> ranges,
  ) {
    var offset = 0;
    InlineSpan walk(InlineSpan s, List<ui.FontFeature> inherited) {
      if (s is! TextSpan) {
        offset += 1;
        return s;
      }
      final own = s.style?.fontFeatures ?? inherited;
      final off = TextStyle(fontFeatures: [
        ...own,
        for (final f in features) ui.FontFeature.disable(f),
      ]);
      final children = <InlineSpan>[];
      final t = s.text ?? '';
      final start = offset;
      final end = offset += t.length;
      var at = start;
      void take(int to, TextStyle? style) {
        if (to <= at) return;
        children.add(
            TextSpan(text: t.substring(at - start, to - start), style: style));
        at = to;
      }

      for (final (from, to) in ranges) {
        if (to <= at || from >= end) continue;
        take(from, null);
        take(math.min(to, end), off);
      }
      take(end, null);
      for (final c in s.children ?? const <InlineSpan>[]) {
        children.add(walk(c, own));
      }
      return TextSpan(style: s.style, locale: s.locale, children: children);
    }

    return walk(span, const []);
  }

  // --- the ellipsis ----------------------------------------------------------

  /// The ellipsis has no characters in the text. It belongs to the last unit
  /// and moves with it. The engine counts it into the box of the last character
  /// shown: mostly that is a letter, but it can be the space after one.
  void _adoptEllipsis() {
    if (units.isEmpty) return;
    final last = units.last;
    var at = last.end;
    while (at > last.start && _marks.hasMatch(text[at - 1])) {
      at--;
    }
    if (!_endsInEllipsis(at)) return;
    var shown = const <ui.TextBox>[];
    for (; at < text.length; at++) {
      final boxes = _boxes(at, at + 1);
      if (boxes.isEmpty) break;
      shown = boxes;
    }
    final held = pieces[last.index] ?? [(last.line, last.rect)];
    final byLine = {for (final (l, r) in held) l: r};
    var grown = false;
    for (final b in shown) {
      final r = b.toRect();
      if (r.width <= 0) continue;
      byLine.update(_lineAt(r), (had) => had.expandToInclude(r),
          ifAbsent: () => r);
      grown = true;
    }
    if (!grown) return;
    final keys = byLine.keys.toList()..sort();
    if (keys.length > 1) {
      pieces[last.index] = [for (final l in keys) (l, byLine[l]!)];
    }
    units.last = UnitBox(
      index: last.index,
      start: last.start,
      end: last.end,
      rect: byLine.values.reduce((a, b) => a.expandToInclude(b)),
      line: keys.first,
      direction: last.direction,
    );
  }

  /// Where there may be an ellipsis with nothing else on its line, which the
  /// engine does not box at all: the text was cut after an empty line. It goes
  /// with the last unit too, but does not count for where that one's middle is.
  Rect? get _loneEllipsis {
    if (units.isEmpty || painter.ellipsis == null) return null;
    if (!painter.didExceedMaxLines) return null;
    final last = units.last;
    final line = lines.last;
    if ((pieces[last.index]?.last.$1 ?? last.line) == line.index) return null;
    final reach = line.height * painter.ellipsis!.length;
    return Rect.fromLTRB(line.left - line.height, line.top,
        line.left + line.height + reach, line.bottom + line.height);
  }

  // --- cells and classes -----------------------------------------------------

  /// The cell of [u], whose letters are [size] high: room for the ink that
  /// reaches out of its box. A `TextStyle.height` can have a line lower than
  /// the letters on it, and then the letters go by.
  Rect _cellFor(UnitBox u, double size) {
    final first = lines[u.line];
    final last = lines[pieces[u.index]?.last.$1 ?? u.line];
    final m = math.max(math.max(first.height, last.height), size) *
        ShapedText.overhang;
    final top = first.index == 0 ? first.top - first.height : first.top - m;
    final bottom = last.index == lines.length - 1
        ? last.bottom + last.height
        : last.bottom + m;
    return Rect.fromLTRB(
      u.rect.left - m,
      math.min(top, first.baseline - size * 1.3),
      u.rect.right + m,
      math.max(bottom, last.baseline + size * 0.65),
    );
  }

  /// Greedy colouring: a unit takes the lowest class no earlier unit whose
  /// cell overlaps its own already holds. On one line that is optimal (an
  /// interval graph); across lines it stays small.
  ///
  /// A grid as coarse as the largest cell finds the neighbours without asking
  /// every other unit: no cell touches more than two squares each way.
  static List<int> _classify(List<Rect> cells) {
    final n = cells.length;
    final classes = List<int>.filled(n, 0);
    if (n < 2) return classes;
    final left = Float64List(n);
    final top = Float64List(n);
    final right = Float64List(n);
    final bottom = Float64List(n);
    var x0 = double.infinity;
    var y0 = double.infinity;
    var x1 = double.negativeInfinity;
    var y1 = double.negativeInfinity;
    var stepX = 1.0;
    var stepY = 1.0;
    for (var i = 0; i < n; i++) {
      final c = cells[i];
      x0 = math.min(x0, left[i] = c.left);
      y0 = math.min(y0, top[i] = c.top);
      x1 = math.max(x1, right[i] = c.right);
      y1 = math.max(y1, bottom[i] = c.bottom);
      stepX = math.max(stepX, c.width);
      stepY = math.max(stepY, c.height);
    }
    final columns = (x1 - x0) ~/ stepX + 1;
    // Each square's units as a chain of entries, the latest first; entry 0
    // ends a chain.
    final first = Int32List(columns * ((y1 - y0) ~/ stepY + 1));
    final unit = Int32List(4 * n + 1);
    final next = Int32List(4 * n + 1);
    var entries = 0;
    // taken[k] == i + 1: class k is held by a neighbour of unit i.
    var taken = Int32List(16);
    for (var i = 0; i < n; i++) {
      final l = left[i];
      final t = top[i];
      final r = right[i];
      final b = bottom[i];
      final fromX = (l - x0) ~/ stepX;
      final toX = (r - x0) ~/ stepX;
      final fromY = (t - y0) ~/ stepY;
      final toY = (b - y0) ~/ stepY;
      for (var y = fromY; y <= toY; y++) {
        for (var x = fromX; x <= toX; x++) {
          for (var e = first[y * columns + x]; e != 0; e = next[e]) {
            final j = unit[e];
            if (left[j] < r && right[j] > l && top[j] < b && bottom[j] > t) {
              taken[classes[j]] = i + 1;
            }
          }
        }
      }
      var k = 0;
      while (k < taken.length && taken[k] == i + 1) {
        k++;
      }
      if (k == taken.length) taken = Int32List(k * 2)..setAll(0, taken);
      classes[i] = k;
      for (var y = fromY; y <= toY; y++) {
        for (var x = fromX; x <= toX; x++) {
          final square = y * columns + x;
          unit[++entries] = i;
          next[entries] = first[square];
          first[square] = entries;
        }
      }
    }
    return classes;
  }
}

/// What becomes of the letters of a text between two ways of setting it, both
/// of them free of lines: in the text itself an ellipsis may be counted into a
/// letter, or the end of a line come after it.
class _Change {
  _Change(this.units, this.before, this.after);

  final List<UnitBox> units;
  final TextPainter before;
  final TextPainter after;

  /// By how much the width of unit [i] changes, its text standing [shift] code
  /// units further on.
  double of(int i, [int shift = 0]) =>
      (_Measure._widthOf(units[i], after, shift) -
              _Measure._widthOf(units[i], before, shift))
          .abs();

  /// The room there is [before] between units [i] and [j], side by side.
  double gap(int i, int j) {
    final (left: a, right: b) = _reach(units[i]);
    final (left: c, right: d) = _reach(units[j]);
    return units[i].direction == TextDirection.ltr ? c - b : a - d;
  }

  ({double left, double right}) _reach(UnitBox u) {
    var left = double.infinity;
    var right = double.negativeInfinity;
    for (final b in before.getBoxesForSelection(
        TextSelection(baseOffset: u.start, extentOffset: u.end))) {
      left = math.min(left, b.left);
      right = math.max(right, b.right);
    }
    return (left: left, right: right);
  }
}

/// The words of a text that some rows of its letters are part of, set apart
/// from the rest. A letter is as wide there as in the whole text, and a few
/// words are laid out in a fraction of the time a paragraph takes.
class _Sample {
  _Sample(_Measure of, List<(int, int)> rows) {
    final text = of.text;
    final words = <(int, int)>[];
    var length = 0;
    for (final (from, to) in rows) {
      var start = of.units[from].start;
      if (words.isEmpty || start >= words.last.$2) {
        while (start > 0 && !_Measure._isSpace(text[start - 1])) {
          start--;
        }
        var end = of.units[to].end;
        while (end < text.length && !_Measure._isSpace(text[end])) {
          end++;
        }
        if (end < text.length) end++; // the space that keeps it to itself
        words.add((start, end));
        length += end - start;
      }
      this.rows.add((from, to, length - words.last.$2));
    }
    span = _cut(of.painter.text!, words);
    set = of.shaped._lay(span, free: true);
  }

  late final InlineSpan span;
  late final TextPainter set;

  /// The rows, as first and last unit, and how far on in [span] than in the
  /// whole text they stand.
  final List<(int, int, int)> rows = [];
}

/// [span] with only the code units in [ranges], which are in order and apart,
/// in the styles they have, and [between] after each.
InlineSpan _cut(
  InlineSpan span,
  List<(int, int)> ranges, {
  String between = '',
}) {
  var offset = 0;
  var next = 0; // the first range that does not end before [offset]
  InlineSpan walk(InlineSpan s) {
    if (s is! TextSpan) {
      offset += 1;
      return const TextSpan();
    }
    final t = s.text ?? '';
    final start = offset;
    final end = offset += t.length;
    final kept = StringBuffer();
    while (next < ranges.length && ranges[next].$1 < end) {
      final (from, to) = ranges[next];
      kept.write(t.substring(
          math.max(from, start) - start, math.min(to, end) - start));
      if (to > end) break; // it goes on in the next span
      kept.write(between);
      next++;
    }
    return TextSpan(
      text: kept.toString(),
      style: s.style,
      locale: s.locale,
      children: [
        for (final c in s.children ?? const <InlineSpan>[]) walk(c),
      ],
    );
  }

  return walk(span);
}

/// The ink a span resolves to, carried down the tree so a stroked twin can
/// outline each span in its own colour and a decoration twin can keep an
/// underline in the colour it had.
@immutable
class _Ink {
  const _Ink(this.color, this.shader, this.decorationColor);

  static const _Ink root = _Ink(Color(0xFF000000), null, null);

  final Color color;
  final Shader? shader;
  final Color? decorationColor;

  _Ink merge(TextStyle? s) {
    if (s == null) return this;
    final fg = s.foreground;
    return _Ink(
      fg?.color ?? s.color ?? color,
      fg != null ? fg.shader : (s.color != null ? null : shader),
      s.decorationColor ?? decorationColor,
    );
  }
}

/// Rebuilds a span tree with its ink re-assigned, keeping every metric: the
/// code units of class [cls] keep their ink (or trade it for a [stroke]); the
/// rest turn transparent. Only paint attributes change, so the engine shapes
/// the twin exactly as it shaped the original — same glyphs, same joins, same
/// positions.
class _Reink {
  _Reink({
    this.codeClasses,
    this.cls = 0,
    this.stroke,
    this.strokeColor,
    this.plain = false,
    this.decorOnly = false,
  });

  /// Per code unit, the class that inks it. Null = every code unit keeps its
  /// ink.
  final Int32List? codeClasses;

  /// The class that keeps its ink.
  final int cls;
  final double? stroke;
  final Color? strokeColor;

  /// Drop decorations and backgrounds from the inked code units (the decor
  /// twin draws them).
  final bool plain;

  /// Keep decorations and backgrounds only; every glyph transparent.
  final bool decorOnly;

  int _offset = 0;

  static final Paint _clearPaint = Paint()..color = const Color(0x00000000);
  static final TextStyle _clear = TextStyle(
    foreground: _clearPaint,
    background: _clearPaint,
    decoration: TextDecoration.none,
    shadows: const [],
  );
  static final TextStyle _undecorated = TextStyle(
    background: _clearPaint,
    decoration: TextDecoration.none,
  );

  TextStyle? _inked(_Ink ink) {
    final w = stroke;
    if (w == null) return plain ? _undecorated : null;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = strokeColor ?? ink.color;
    if (strokeColor == null && ink.shader != null) paint.shader = ink.shader;
    return TextStyle(
      foreground: paint,
      background: _clearPaint,
      decoration: TextDecoration.none,
      shadows: const [],
    );
  }

  InlineSpan span(InlineSpan s, _Ink inherited) {
    if (s is! TextSpan) {
      _offset += 1; // a placeholder is one object-replacement character
      return s;
    }
    final ink = inherited.merge(s.style);
    final children = <InlineSpan>[];
    final t = s.text;
    if (t != null && t.isNotEmpty) {
      final start = _offset;
      _offset += t.length;
      if (decorOnly) {
        children.add(TextSpan(
          text: t,
          style: TextStyle(
            foreground: _clearPaint,
            shadows: const [],
            decorationColor: ink.decorationColor ?? ink.color,
          ),
        ));
      } else {
        final inked = _inked(ink);
        final of = codeClasses;
        bool isOn(int i) =>
            of == null || (start + i < of.length && of[start + i] == cls);
        var a = 0;
        var on = isOn(0);
        for (var i = 1; i <= t.length; i++) {
          if (i < t.length && isOn(i) == on) continue;
          children.add(TextSpan(
            text: t.substring(a, i),
            style: on ? inked : _clear,
          ));
          a = i;
          on = !on;
        }
      }
    }
    for (final c in s.children ?? const <InlineSpan>[]) {
      children.add(span(c, ink));
    }
    return TextSpan(style: s.style, children: children, locale: s.locale);
  }
}
