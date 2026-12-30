import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'shaped_text.dart';

/// Everything a re-shape depends on — and nothing an effect changes, so a new
/// effect list never re-lays the paragraph out.
@immutable
class ShapeSpec {
  /// What to shape, and how.
  const ShapeSpec({
    required this.span,
    required this.text,
    required this.direction,
    required this.scaler,
    this.runRanges = const [],
    this.align = TextAlign.start,
    this.maxLines,
    this.ellipsis,
    this.strut,
    this.locale,
    this.heightBehavior,
    this.unit = TextUnit.grapheme,
  });

  /// The styled text.
  final InlineSpan span;

  /// Its plain text.
  final String text;

  /// The code-unit ranges of the caller's runs.
  final List<(int, int)> runRanges;

  /// The paragraph's direction.
  final TextDirection direction;

  /// The text scale.
  final TextScaler scaler;

  /// How lines align.
  final TextAlign align;

  /// The most lines shown.
  final int? maxLines;

  /// What ends a truncated text.
  final String? ellipsis;

  /// The strut.
  final StrutStyle? strut;

  /// The locale glyphs are picked for.
  final Locale? locale;

  /// How line height applies to the first and last line.
  final TextHeightBehavior? heightBehavior;

  /// The grain of the units.
  final TextUnit unit;

  /// A painter of this text, not laid out yet — for measuring.
  TextPainter painter() => TextPainter(
        text: span,
        textDirection: direction,
        textScaler: scaler,
        textAlign: align,
        maxLines: maxLines,
        ellipsis: ellipsis,
        strutStyle: strut,
        locale: locale,
        textHeightBehavior: heightBehavior,
      );

  /// Shape it, to be measured once something acts on its letters.
  ShapedText shape({double minWidth = 0, double maxWidth = double.infinity}) =>
      ShapedTextInternals.lazily(() => ShapedText.shape(
            span: span,
            text: text,
            direction: direction,
            unit: unit,
            scaler: scaler,
            align: align,
            maxLines: maxLines,
            ellipsis: ellipsis,
            minWidth: minWidth,
            maxWidth: maxWidth,
            strut: strut,
            locale: locale,
            textHeightBehavior: heightBehavior,
            runRanges: runRanges,
          ));

  /// How far this text is from [other]: the same, the same but for its paint
  /// (a colour animating through a theme change), or laid out differently.
  RenderComparison compareTo(ShapeSpec other) {
    if (identical(this, other)) return RenderComparison.identical;
    if (other.text != text ||
        !listEquals(other.runRanges, runRanges) ||
        other.direction != direction ||
        other.scaler != scaler ||
        other.align != align ||
        other.maxLines != maxLines ||
        other.ellipsis != ellipsis ||
        other.strut != strut ||
        other.locale != locale ||
        other.heightBehavior != heightBehavior ||
        other.unit != unit) {
      return RenderComparison.layout;
    }
    return span == other.span
        ? RenderComparison.identical
        : span.compareTo(other.span);
  }
}
