// Helpers shared by the effects. Deliberately NOT exported from the package
// barrel: `lerpDouble` would collide with the one `package:flutter/painting`
// re-exports from dart:ui, and the rest are implementation detail.
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// 2π.
const double tau = 2 * math.pi;

/// Keep the text just drawn into the current layer whole, and one: [box] is
/// its line box, [lineHeight] the height of its line.
///
/// One sliver down the middle, far too faint to change a pixel, against two
/// liberties a renderer takes with a layer that holds nothing but text:
///
/// * A layer is cropped to the outlines of its glyphs, but where the font
///   engine hints, a letter is drawn up to a pixel above or below its
///   outline. The top of an `o` was shaved off for as long as it moved, and
///   grew back as it landed. The sliver makes the layer as tall as the line
///   and its deepest tails.
/// * On the web a translucent layer round one run of text is folded into the
///   text: each glyph is then blended by itself, and every join of a cursive
///   word shows as a darker tick. A layer that holds two things is kept.
void holdWhole(Canvas canvas, Rect box, double lineHeight) {
  if (!_needsHolding) return;
  final x = box.center.dx;
  final margin = lineHeight * 0.3;
  canvas.drawRect(
    Rect.fromLTRB(x, box.top - margin, x + 0.5, box.bottom + margin),
    _faint,
  );
}

/// Apple's own font engine never hints, and its layers are never folded.
final bool _needsHolding = kIsWeb ||
    (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS);

/// The web keeps colours in eight bits, and drops a draw that rounds to clear:
/// there it is the least that does not.
final Paint _faint = Paint()
  ..blendMode = BlendMode.srcATop
  ..color = const Color.from(
    alpha: kIsWeb ? 1 / 255 : 1e-4,
    red: 0.5,
    green: 0.5,
    blue: 0.5,
  );

/// Linear interpolation without dart:ui's nullable signature.
double lerp(double a, double b, double t) => a + (b - a) * t;

/// A cheap deterministic hash → 0..1, for seeded scatter.
double hash01(int a, int b) {
  var h = (a * 374761393 + b * 668265263) & 0x7fffffff;
  h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
  return ((h ^ (h >> 16)) & 0xffffff) / 0xffffff;
}

/// The first number in [s], reading Western and Arabic-Indic digits (with
/// thousands commas and a decimal point), or null. Decides which way a roll
/// or a ticker turns.
double? firstNumberIn(String s) {
  final m = _digits.firstMatch(s);
  if (m == null) return null;
  final buf = StringBuffer();
  for (final r in m.group(0)!.runes) {
    if (r == 0x2C) continue; // thousands comma
    if (r == 0x2E) {
      buf.write('.');
    } else if (r >= 0x30 && r <= 0x39) {
      buf.writeCharCode(r);
    } else if (r >= 0x660 && r <= 0x669) {
      buf.writeCharCode(r - 0x660 + 0x30);
    } else if (r >= 0x6F0 && r <= 0x6F9) {
      buf.writeCharCode(r - 0x6F0 + 0x30);
    }
  }
  return double.tryParse(buf.toString());
}

final RegExp _digits = RegExp(r'[0-9٠-٩۰-۹]+(?:[.,][0-9٠-٩۰-۹]+)*');
