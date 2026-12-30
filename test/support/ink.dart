// Real glyphs and their pixels, for the tests that look at what is drawn.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:kinetic_text/kinetic_text.dart';

const _font = 'test/fonts/Leraw.ttf';

/// The published package leaves the font out; these tests are skipped there.
final bool haveLeraw = File(_font).existsSync();

/// Load Leraw under the family name [as].
Future<void> loadLeraw({String as = 'Leraw'}) async {
  if (!haveLeraw) return;
  final bytes = File(_font).readAsBytesSync();
  await (FontLoader(as)..addFont(Future.value(ByteData.sublistView(bytes))))
      .load();
}

const TextStyle leraw =
    TextStyle(fontFamily: 'Leraw', fontSize: 26, color: Color(0xFF000000));

ShapedText shape(
  String text, {
  TextStyle style = leraw,
  InlineSpan? span,
  TextUnit unit = TextUnit.grapheme,
  TextDirection? direction,
  TextAlign align = TextAlign.start,
  double maxWidth = double.infinity,
  int? maxLines,
  String? ellipsis,
}) =>
    ShapedText.shape(
      span: span ?? TextSpan(text: text, style: style),
      text: text,
      direction: direction ?? ShapedText.directionOf(text) ?? TextDirection.ltr,
      align: align,
      unit: unit,
      maxWidth: maxWidth,
      maxLines: maxLines,
      ellipsis: ellipsis,
    );

/// A frame of [s] with every unit where [pose] puts it.
TextFrame posed(ShapedText s, void Function(int unit, UnitPose pose) pose) {
  final poses = List.generate(s.units.length, (_) => UnitPose());
  for (var i = 0; i < poses.length; i++) {
    pose(i, poses[i]);
  }
  return TextFrame(shaped: s, progress: 1, time: 0, poses: poses);
}

/// What [draw] leaves on a transparent canvas round [s], two device pixels to
/// a logical one.
Future<Pixels> render(ShapedText s, void Function(Canvas canvas) draw) async {
  const pad = 40.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(2)
    ..translate(pad, pad);
  draw(canvas);
  final picture = recorder.endRecording();
  final width = ((s.width + pad * 2) * 2).ceil();
  final height = ((s.height + pad * 2) * 2).ceil();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return Pixels(width, height, data!.buffer.asUint8List());
}

/// Premultiplied RGBA pixels.
class Pixels {
  const Pixels(this.width, this.height, this.bytes);
  final int width;
  final int height;
  final Uint8List bytes;

  /// The amount of ink, in fully covered pixels.
  int get ink {
    var sum = 0;
    for (var i = 3; i < bytes.length; i += 4) {
      sum += bytes[i];
    }
    return sum ~/ 255;
  }

  /// The largest difference from [other] in any channel of any pixel.
  int worstAgainst(Pixels other) {
    var worst = 0;
    for (var i = 0; i < bytes.length; i++) {
      final d = (bytes[i] - other.bytes[i]).abs();
      if (d > worst) worst = d;
    }
    return worst;
  }

  /// How dark it is on a white page, in fully black pixels.
  double get darkness {
    var sum = 0;
    for (var i = 0; i < bytes.length; i += 4) {
      sum += bytes[i + 3] - bytes[i + 1];
    }
    return sum / 255;
  }

  /// The longest stretch of red in any row, in logical pixels.
  double get redWidth {
    var longest = 0;
    var run = 0;
    for (var i = 0; i < bytes.length; i += 4) {
      if (i ~/ 4 % width == 0) run = 0;
      final red = bytes[i] > 100 && bytes[i + 1] < 60 && bytes[i + 3] > 100;
      run = red ? run + 1 : 0;
      if (run > longest) longest = run;
    }
    return longest / 2;
  }

  /// The first and the last column with ink in it, in logical pixels.
  (double, double) get inkSpan {
    var first = width;
    var last = -1;
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] < 60) continue;
      final x = i ~/ 4 % width;
      if (x < first) first = x;
      if (x > last) last = x;
    }
    return (first / 2, last / 2);
  }

  /// How much ink is somewhere else in [other], in fully covered pixels.
  /// Weighed in blocks of 4 × 4: a letter resampled from another fraction of a
  /// pixel has its edges shaded otherwise, and has not moved.
  double movedTo(Pixels other) {
    var sum = 0;
    for (var y = 0; y + 4 <= height; y += 4) {
      for (var x = 0; x + 4 <= width; x += 4) {
        var d = 0;
        for (var row = y; row < y + 4; row++) {
          for (var at = (row * width + x) * 4 + 3, end = at + 16;
              at < end;
              at += 4) {
            d += bytes[at] - other.bytes[at];
          }
        }
        sum += d.abs();
      }
    }
    return sum / 255;
  }

  /// [top] drawn over this.
  Pixels under(Pixels top) {
    final out = Uint8List(bytes.length);
    for (var i = 0; i < bytes.length; i += 4) {
      final rest = 1 - top.bytes[i + 3] / 255;
      for (var c = 0; c < 4; c++) {
        out[i + c] =
            (top.bytes[i + c] + bytes[i + c] * rest).round().clamp(0, 255);
      }
    }
    return Pixels(width, height, out);
  }

  /// This at [opacity].
  Pixels faded(double opacity) => Pixels(
        width,
        height,
        Uint8List.fromList([for (final b in bytes) (b * opacity).round()]),
      );
}

/// Counts what is asked of a canvas, remembers the paragraphs and the rounded
/// rects, and draws nothing.
class CountingCanvas implements Canvas {
  final Map<Symbol, int> _calls = {};
  final List<ui.Paragraph> paragraphs = [];
  final List<RRect> rounded = [];

  int count(Symbol method) => _calls[method] ?? 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    _calls.update(invocation.memberName, (n) => n + 1, ifAbsent: () => 1);
    if (invocation.memberName == #drawParagraph) {
      paragraphs.add(invocation.positionalArguments.first as ui.Paragraph);
    }
    if (invocation.memberName == #drawRRect) {
      rounded.add(invocation.positionalArguments.first as RRect);
    }
    return null;
  }
}
