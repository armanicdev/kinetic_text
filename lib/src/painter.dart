import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'effect.dart';
import 'frame.dart';
import 'internal.dart';
import 'shaped_text.dart';

/// Build the [TextFrame] for one paint: reset [poses], let every bound effect
/// write into it (skipping motion under [reduced]).
TextFrame composeFrame({
  required ShapedText shaped,
  required List<(TextEffect, UnitSlice)> effects,
  required double progress,
  required double time,
  required bool reduced,
  required List<UnitPose> poses,
}) {
  for (final p in poses) {
    p.reset();
  }
  final frame = TextFrame(
    shaped: shaped,
    progress: reduced ? 1.0 : progress,
    time: time,
    poses: poses,
  );
  for (final (e, slice) in effects) {
    if (reduced && e.motionOnly) continue;
    e.apply(frame, slice);
  }
  return frame;
}

/// Paint a composed [frame]: decor behind, the glyphs, decor over.
void paintFrame(Canvas canvas, TextFrame frame, {Offset origin = Offset.zero}) {
  if (origin != Offset.zero) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
  }
  for (final d in frame.behind) {
    d(canvas, frame);
  }
  paintGlyphs(canvas, frame);
  for (final d in frame.over) {
    d(canvas, frame);
  }
  if (origin != Offset.zero) canvas.restore();
}

/// The glyphs of [frame], every unit whole.
///
/// A frame at rest with no ink pass is ONE plain paint of the paragraph, so a
/// finished reveal costs no more than a [Text]. Otherwise:
///
/// * the units at rest are drawn from the class twins with the moving and
///   recoloured units' cells cut out ([ShapedText.paintExcept]), with the
///   passes that cover the whole text applied over them in one layer;
/// * units at rest under a pass of their own are drawn exactly
///   ([ShapedText.paintUnits]) into a layer per set of passes;
/// * every moving unit is drawn exactly, at rest, into its own layer whose
///   image filter carries the pose, with its passes applied inside. Neighbours
///   that move as one — a word gliding, a line fading in — share one layer, so
///   letters that join stay joined: faded one by one, the overlap of every
///   join would show through as a darker seam.
///
/// Drawing a moving glyph at rest and resampling the raster through a matrix
/// filter (the trick behind `Transform.filterQuality`) keeps it smooth at any
/// fraction of a pixel; under a raw canvas transform the engine would snap it
/// to the pixel grid and re-rasterize it at every scale, so a slow drift or a
/// slight grow would step. Settled text is crisp vector text.
void paintGlyphs(Canvas canvas, TextFrame frame,
    {Offset origin = Offset.zero}) {
  final plan = _Plan(frame);
  if (plan.atRest) {
    frame.shaped.painter.paint(canvas, origin);
    return;
  }
  if (origin != Offset.zero) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
  }
  _paintPlan(canvas, plan);
  if (origin != Offset.zero) canvas.restore();
}

/// [paintGlyphs] without the underlines and backgrounds of the text, for a
/// host that draws those itself. Hidden from the package's exports.
void paintLetters(Canvas canvas, TextFrame frame, Offset origin) {
  if (!frame.shaped.hasDecorations) {
    paintGlyphs(canvas, frame, origin: origin);
    return;
  }
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  _paintPlan(canvas, _Plan(frame), bare: true);
  canvas.restore();
}

/// The glyphs of [frame] for the units of [only] alone, posed and inked as in
/// [paintGlyphs] — what a glow blurs, what a custom decor can trace.
///
/// Pass [soft] when the result is about to be blurred: a moving letter is then
/// drawn straight through the canvas instead of through a layer of its own.
/// The hair of smoothness that loses is far below what a blur hides, and a halo
/// round a line of moving letters costs one layer instead of one per letter.
void paintGlyphsOf(
  Canvas canvas,
  TextFrame frame,
  Iterable<int> only, {
  bool soft = false,
}) {
  final marked = Uint8List(frame.unitCount);
  for (final u in only) {
    if (u >= 0 && u < marked.length) marked[u] = 1;
  }
  _paintPlan(canvas, _Plan(frame), only: marked, soft: soft);
}

/// Who draws what in one frame.
class _Plan {
  _Plan(this.frame)
      : shaped = frame.shaped,
        _paints = List<Paint?>.filled(frame.ink.length, null) {
    // A text with nothing posed and no pass never asks for its units.
    if (frame.ink.isEmpty && !frame.anyPosed) return;
    _sortPasses();
    final n = shaped.units.length;
    special = List<bool>.filled(n, false);
    for (var u = 0; u < n; u++) {
      final pose = frame.pose(u);
      final set = _setOf?[u] ?? 0;
      if (!pose.isIdentity && !_looksAtRest(shaped, shaped.units[u], pose)) {
        posed.add(u);
        special[u] = true;
      } else if (set != 0) {
        (groups[set] ??= <int>[]).add(u);
        special[u] = true;
      } else {
        resting++;
      }
    }
  }

  final TextFrame frame;
  final ShapedText shaped;

  /// Every set of passes some unit is under, as pass indices in the frame's
  /// order. Set 0 is the passes that cover the whole text: every other set is
  /// those plus the ones that single its units out.
  final List<List<int>> sets = [<int>[]];

  /// Per unit, its set — or null when no pass singles any unit out.
  Int32List? _setOf;

  /// Per unit: drawn somewhere other than the resting paint.
  List<bool> special = const [];

  /// Units off their resting pose, in reading order.
  final List<int> posed = [];

  /// Units at rest under passes of their own, keyed by their set.
  final Map<int, List<int>> groups = {};

  /// How many units the resting paint draws.
  int resting = 0;

  /// Nothing moves and nothing is recoloured: one plain paint.
  bool get atRest => special.isEmpty || (posed.isEmpty && frame.ink.isEmpty);

  final List<Paint?> _paints;

  /// Give every unit its set. Each pass sends the units it touches on from the
  /// set they were in to that set plus itself, so the work is the size of the
  /// passes, however many letters have one of their own.
  void _sortPasses() {
    final ink = frame.ink;
    final n = shaped.units.length;
    // seen[u] == i + 1: pass i has met unit u already.
    Int32List? seen;
    for (var i = 0; i < ink.length; i++) {
      final units = ink[i].units;
      if (units == null) {
        _addToAll(i);
        continue;
      }
      if (units.length == 1) {
        final u = units.first;
        if (n == 1) {
          _addToAll(i);
        } else if (u >= 0 && u < n) {
          final setOf = _setOf ??= Int32List(n);
          setOf[u] = _addSet(setOf[u], i);
        }
        continue;
      }
      final met = seen ??= Int32List(n);
      var count = 0;
      for (final u in units) {
        if (u < 0 || u >= n || met[u] == i + 1) continue;
        met[u] = i + 1;
        count++;
      }
      if (count == n) {
        _addToAll(i);
        continue;
      }
      if (count == 0) continue;
      final setOf = _setOf ??= Int32List(n);
      final next = Int32List(sets.length); // old set → new, 0 = not yet
      for (final u in units) {
        if (u < 0 || u >= n || met[u] != i + 1) continue;
        met[u] = 0; // a unit listed twice is sent on once
        final from = setOf[u];
        if (next[from] == 0) next[from] = _addSet(from, i);
        setOf[u] = next[from];
      }
    }
  }

  void _addToAll(int pass) {
    for (final s in sets) {
      s.add(pass);
    }
  }

  int _addSet(int from, int pass) {
    sets.add([...sets[from], pass]);
    return sets.length - 1;
  }

  int setOf(int unit) => _setOf?[unit] ?? 0;

  /// Apply [passes] over the ink in the current layer, which lies inside
  /// [cover] — inside [box], but for a tail or a mark.
  void applyPasses(Canvas canvas, List<int> passes, Rect cover, Rect box) {
    var held = false;
    for (final i in passes) {
      canvas.drawRect(cover, paintOf(i));
      final mode = frame.ink[i].blendMode;
      held |= mode == BlendMode.srcATop || mode == BlendMode.srcIn;
    }
    // A recolouring marks the layer as drawn on by itself; a mask does not.
    if (!held) holdWhole(canvas, box, shaped.tallestLine);
  }

  /// The paint of pass [i], its shader resolved once per frame.
  Paint paintOf(int i) {
    final held = _paints[i];
    if (held != null) return held;
    final pass = frame.ink[i];
    final paint = Paint()..blendMode = pass.blendMode;
    final g = pass.gradient;
    if (g != null) {
      paint.shader = g.createShader(
        pass.bounds ??
            shaped.boundsOf(
                pass.units ?? Iterable<int>.generate(shaped.units.length)),
        textDirection: pass.textDirection ?? shaped.direction,
      );
    } else {
      paint.color = pass.color!;
    }
    return _paints[i] = paint;
  }
}

/// Whether a unit in [pose] cannot be told from the unit at rest: every corner
/// within a hundredth of a pixel of home, and opaque to the last of 256 levels.
/// The long tail of an ease lands here well before it ends, and the letter is
/// back to being crisp, free text that much sooner.
bool _looksAtRest(ShapedText shaped, UnitBox unit, UnitPose pose) {
  const hair = 0.01;
  if (pose.opacity < 1 - 1 / 512 || pose.blur > hair) return false;
  if (pose.dx.abs() > hair || pose.dy.abs() > hair) return false;
  final reach = math.max(unit.rect.width, unit.rect.height);
  return ((pose.scale - 1).abs() +
              (pose.scaleY - 1).abs() +
              pose.rotation.abs() +
              pose.rotateX.abs() +
              pose.rotateY.abs()) *
          reach <=
      hair;
}

void _paintPlan(
  Canvas canvas,
  _Plan plan, {
  Uint8List? only,
  bool soft = false,
  bool bare = false,
}) {
  final shaped = plan.shaped;
  if (plan.special.isEmpty) {
    // Nothing moves and nothing is recoloured.
    if (only != null) {
      shaped.paintUnits(canvas, _marked(only));
    } else if (bare) {
      shaped.paintBare(canvas, null);
    } else {
      shaped.painter.paint(canvas, Offset.zero);
    }
    return;
  }

  // 1. The text at rest, with the passes that cover all of it. Nothing to
  // draw, no layer: early in a reveal every letter is on its way.
  final still = only == null
      ? null
      : [
          for (final u in _marked(only))
            if (!plan.special[u]) u,
        ];
  if (still == null
      ? plan.resting > 0 || (shaped.hasDecorations && !bare)
      : still.isNotEmpty) {
    final passes = plan.sets.first;
    final cover = shaped.paintBounds;
    if (passes.isNotEmpty) canvas.saveLayer(cover, Paint());
    if (still != null) {
      shaped.paintUnits(canvas, still);
    } else if (bare) {
      shaped.paintBare(canvas, plan.special);
    } else {
      shaped.paintExcept(canvas, plan.special);
    }
    if (passes.isNotEmpty) {
      plan.applyPasses(canvas, passes, cover, Offset.zero & shaped.size);
      canvas.restore();
    }
  }

  // 2. Units at rest under passes of their own, one layer per set of passes.
  for (final MapEntry(key: set, value: group) in plan.groups.entries) {
    final units = only == null
        ? group
        : [
            for (final u in group)
              if (only[u] != 0) u,
          ];
    if (units.isEmpty) continue;
    final cover = shaped.cellsOf(units);
    canvas.saveLayer(cover, Paint());
    shaped.paintUnits(canvas, units);
    plan.applyPasses(canvas, plan.sets[set], cover, shaped.boundsOf(units));
    canvas.restore();
  }

  // 3. Moving units, each whole, in a posed layer — one for a run of
  // neighbours that move as one.
  final posed = plan.posed;
  var i = 0;
  while (i < posed.length) {
    final u = posed[i++];
    if (only != null && only[u] == 0) continue;
    final pose = plan.frame.pose(u);
    if (pose.opacity <= 0) continue;
    final unit = shaped.units[u];
    final motion = _Motion.of(shaped, unit, pose);
    final together = <int>[u];
    if (motion.plain) {
      while (i < posed.length &&
          posed[i] == together.last + 1 &&
          (only == null || only[posed[i]] != 0) &&
          plan.setOf(posed[i]) == plan.setOf(u) &&
          shaped.units[posed[i]].line == unit.line &&
          motion.carries(shaped, shaped.units[posed[i]],
              plan.frame.pose(posed[i]), pose)) {
        together.add(posed[i++]);
      }
    }
    _paintPosed(canvas, plan, together, pose, motion, soft: soft);
  }
}

Iterable<int> _marked(Uint8List only) sync* {
  for (var u = 0; u < only.length; u++) {
    if (only[u] != 0) yield u;
  }
}

/// Draw [units], which all move by [motion] under [pose], through one layer.
void _paintPosed(
  Canvas canvas,
  _Plan plan,
  List<int> units,
  UnitPose pose,
  _Motion motion, {
  required bool soft,
}) {
  final shaped = plan.shaped;
  final passes = plan.sets[plan.setOf(units.first)];
  void draw() {
    if (units.length == 1) {
      shaped.paintUnit(canvas, units.first);
    } else {
      shaped.paintUnits(canvas, units);
    }
  }

  if (soft && passes.isEmpty && pose.blur <= 0 && pose.opacity > 0.999) {
    canvas.save();
    canvas.transform(motion.storage);
    draw();
    canvas.restore();
    return;
  }

  final cell = shaped.cellsOf(units);
  final paint = Paint()
    ..color = Color.fromRGBO(0, 0, 0, pose.opacity.clamp(0.0, 1.0));
  ui.ImageFilter? filter;
  var reach = cell;
  if (pose.blur > 0) {
    filter = ui.ImageFilter.blur(
      sigmaX: pose.blur,
      sigmaY: pose.blur,
      tileMode: TileMode.decal,
    );
    reach = reach.inflate(pose.blur * 3);
  }
  // Covers the resting glyph (what is drawn) and where the pose takes it.
  var bounds = reach;
  if (pose.moves) {
    final matrix = ui.ImageFilter.matrix(
      motion.storage,
      // Mipmaps are for a letter shrunk to a fraction of itself; for one that
      // travels or swells they would be built every frame and never read.
      filterQuality: motion.shrinks ? FilterQuality.medium : FilterQuality.low,
    );
    filter = filter == null
        ? matrix
        : ui.ImageFilter.compose(outer: matrix, inner: filter);
    bounds = bounds.expandToInclude(motion.apply(reach));
  }
  paint.imageFilter = filter;
  canvas.saveLayer(bounds, paint);
  draw();
  plan.applyPasses(canvas, passes, cell, shaped.boundsOf(units));
  canvas.restore();
}

/// Where a pose takes a unit. Nearly every pose only travels and scales, and
/// then four numbers say it all: cheap to work out, and cheap to compare with
/// the next letter's.
class _Motion {
  _Motion._(this._sx, this._sy, this._tx, this._ty) : _full = null;
  _Motion._turned(Matrix4 this._full)
      : _sx = 1,
        _sy = 1,
        _tx = 0,
        _ty = 0;

  factory _Motion.of(ShapedText shaped, UnitBox unit, UnitPose pose) {
    if (pose.rotation != 0 || pose.rotateX != 0 || pose.rotateY != 0) {
      return _Motion._turned(poseMatrix(shaped, unit, pose));
    }
    final (sx, sy, tx, ty) = _travel(shaped, unit, pose);
    return _Motion._(sx, sy, tx, ty);
  }

  final double _sx, _sy, _tx, _ty;
  final Matrix4? _full;

  /// Travel and scale only.
  bool get plain => _full == null;

  /// Whether the unit may be drawn much smaller than it was set: squeezed,
  /// folded, or tilted away.
  bool get shrinks => _full != null || _sx.abs() < 0.75 || _sy.abs() < 0.75;

  /// Scale about the pivot, then travel: `x → sx·x + tx`, `y → sy·y + ty`.
  static (double, double, double, double) _travel(
    ShapedText shaped,
    UnitBox unit,
    UnitPose pose,
  ) {
    final sx = pose.scale;
    final sy = pose.scale * pose.scaleY;
    if (sx == 1 && sy == 1) return (1, 1, pose.dx, pose.dy);
    final pivot = _pivotOf(shaped, unit, pose);
    return (
      sx,
      sy,
      pivot.dx * (1 - sx) + pose.dx,
      pivot.dy * (1 - sy) + pose.dy,
    );
  }

  /// Whether [other] in [pose] moves exactly as the unit this motion was made
  /// for moves in [lead] — to within what can be seen.
  bool carries(
    ShapedText shaped,
    UnitBox other,
    UnitPose pose,
    UnitPose lead,
  ) {
    if ((pose.opacity - lead.opacity).abs() > 1e-3 ||
        (pose.blur - lead.blur).abs() > 1e-3 ||
        pose.rotation != 0 ||
        pose.rotateX != 0 ||
        pose.rotateY != 0) {
      return false;
    }
    final (sx, sy, tx, ty) = _travel(shaped, other, pose);
    return (sx - _sx).abs() < 1e-6 &&
        (sy - _sy).abs() < 1e-6 &&
        (tx - _tx).abs() < 1e-3 &&
        (ty - _ty).abs() < 1e-3;
  }

  Float64List get storage {
    final full = _full;
    if (full != null) return full.storage;
    return Float64List(16)
      ..[0] = _sx
      ..[5] = _sy
      ..[10] = 1
      ..[12] = _tx
      ..[13] = _ty
      ..[15] = 1;
  }

  /// The bounds of [r] once moved.
  Rect apply(Rect r) {
    final full = _full;
    if (full != null) return MatrixUtils.transformRect(full, r);
    final x0 = _sx * r.left + _tx;
    final x1 = _sx * r.right + _tx;
    final y0 = _sy * r.top + _ty;
    final y1 = _sy * r.bottom + _ty;
    return Rect.fromLTRB(
      math.min(x0, x1),
      math.min(y0, y1),
      math.max(x0, x1),
      math.max(y0, y1),
    );
  }
}

Offset _pivotOf(ShapedText shaped, UnitBox unit, UnitPose pose) {
  final c = unit.rect.center;
  return switch (pose.pivot) {
    UnitPivot.center => c,
    UnitPivot.baseline => Offset(c.dx, shaped.lineOf(unit).baseline),
    UnitPivot.top => Offset(c.dx, unit.rect.top),
    UnitPivot.bottom => Offset(c.dx, unit.rect.bottom),
  };
}

/// The matrix that carries [unit] from its resting place into [pose]: the
/// travel, then the turn, tilt and scale about the pose's pivot. A 3D tilt is
/// seen in perspective from three unit-heights away, so a letter flipping
/// over foreshortens like a card, not a squash.
Matrix4 poseMatrix(ShapedText shaped, UnitBox unit, UnitPose pose) {
  final pivot = _pivotOf(shaped, unit, pose);
  final m =
      Matrix4.translationValues(pivot.dx + pose.dx, pivot.dy + pose.dy, 0);
  if (pose.rotateX != 0 || pose.rotateY != 0) {
    final depth = 3 * math.max(unit.rect.width, shaped.lineOf(unit).height);
    m.multiply(Matrix4.identity()..setEntry(3, 2, -1 / depth));
  }
  if (pose.rotation != 0) m.multiply(Matrix4.rotationZ(pose.rotation));
  if (pose.rotateX != 0) m.multiply(Matrix4.rotationX(pose.rotateX));
  if (pose.rotateY != 0) m.multiply(Matrix4.rotationY(pose.rotateY));
  final sx = pose.scale;
  final sy = pose.scale * pose.scaleY;
  if (sx != 1 || sy != 1) m.multiply(Matrix4.diagonal3Values(sx, sy, 1));
  m.multiply(Matrix4.translationValues(-pivot.dx, -pivot.dy, 0));
  return m;
}

/// A [CustomPainter] over a [ShapedText] — the compositor as a painter, for a
/// host that owns its own layout. [KineticText] uses a render object with the
/// same pipeline (plus intrinsics and a baseline); this is for custom hosts.
class KineticPainter extends CustomPainter {
  /// Paint [shaped] under [effects], driven by [progress] and [clock].
  KineticPainter({
    required this.shaped,
    required this.effects,
    required this.progress,
    required this.clock,
    required this.reduced,
  }) : super(repaint: Listenable.merge([progress, clock]));

  /// The shaped paragraph.
  final ShapedText shaped;

  /// Each effect with the slice it acts on.
  final List<(TextEffect, UnitSlice)> effects;

  /// The one-shot progress, 0 → 1.
  final Animation<double> progress;

  /// Seconds since the host mounted.
  final ValueListenable<double> clock;

  /// Reduced motion: one-shots at their end state, motion-only effects skipped.
  final bool reduced;
  late final List<UnitPose> _poses =
      List.generate(shaped.units.length, (_) => UnitPose());

  @override
  void paint(Canvas canvas, Size size) {
    final frame = composeFrame(
      shaped: shaped,
      effects: effects,
      progress: progress.value,
      time: clock.value,
      reduced: reduced,
      poses: _poses,
    );
    paintFrame(canvas, frame);
  }

  @override
  bool shouldRepaint(KineticPainter oldDelegate) =>
      oldDelegate.shaped != shaped ||
      oldDelegate.progress != progress ||
      oldDelegate.clock != clock ||
      oldDelegate.reduced != reduced ||
      !listEquals(oldDelegate.effects, effects);
}
