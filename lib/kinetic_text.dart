/// Kinetic typography for Flutter — per-letter, per-word and per-line text
/// motion from one shaped paragraph, every letter moving whole.
///
/// Start with [KineticText] (a label with effects), [TextMorph] (a label
/// that rewrites itself in place) and [TickerText] (a figure whose digits
/// turn like an odometer).
///
/// Reveals: [Rise], [Glint], [Blur], [Typewriter], [Bounce], [Squeeze],
/// [Outline], [Scramble], [Prism], [Wipe], [Flip], [Tumble]. Loops:
/// [Shimmer], [Sparkle], [Float], [Wave], [Sway], [Pulse], [Spotlight],
/// [Flicker], [Glow]. Ink: [GradientInk], [Tint]. Decor: [Highlight],
/// [Underline]. Build your own on [TextEffect] over a [ShapedText].
library;

export 'src/easing.dart';
export 'src/effect.dart';
export 'src/effects/decor.dart';
export 'src/effects/ink.dart';
export 'src/effects/loops.dart';
export 'src/effects/reveals.dart';
export 'src/frame.dart' hide TextFrameInternals;
export 'src/kinetic_text_widget.dart';
export 'src/morph.dart';
export 'src/painter.dart' hide paintLetters;
export 'src/shaped_text.dart' hide ShapedTextInternals;
export 'src/ticker.dart';
