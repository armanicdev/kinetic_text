# Contributing to kinetic_text

## The bar

Every effect is drawn from ONE shaped paragraph. A change that lays out a
substring as its own `Text` or `TextPainter` — however convenient — breaks
cursive joins in Arabic, Kurdish, Persian and Urdu, and will not be merged.
The rule of the engine: shape once, then re-draw units of that one layout
from its class twins (the same layout with only one class of units inked),
clipped to their cells, so every letter moves with all of its ink. Twins
change paint attributes only — never anything that could re-shape the text.
`test/whole_letters_test.dart` checks it in pixels: a letter that moves is the
letter at rest, moved, and what moves and what rests make the whole text.

A frame costs what moves in it. Record once and replay; never walk a paragraph
per letter.

Directional work reads the text, not the page: a sweep, a marker or a
cursor takes its direction from `frame.directionOf(slice)` (or a unit's own
`direction`), never from `Directionality` alone.

Effects are immutable and compare by value. A new effect needs `==` and
`hashCode` over every field, or a parent rebuild will re-shape the text for
no reason. The test in `test/effect_test.dart` ("effects compare by value")
is where it gets asserted.

## Setup

```bash
flutter pub get
dart format lib example/lib
flutter analyze --fatal-infos
flutter test
```

`flutter test` must stay green on the floor Flutter in `pubspec.yaml` as well
as on stable; CI runs both.

## Adding an effect

1. Extend `TextEffect` (or `StaggeredEffect` for a one-shot reveal).
2. Read `TextFrame.progress` for a one-shot, `TextFrame.time` for a loop —
   and report `continuous => true` for a loop, so the host keeps a clock. A
   loop that rests overrides `nextChange`, so the host can let go of it; the
   test in `test/idle_test.dart` ("no loop changes before it said it would")
   holds it to its word.
3. Decide `motionOnly`: a fill or a marker is not motion and should survive
   reduced motion; anything that moves should not.
4. Write poses (`frame.pose(i)`), ink passes (`frame.ink`) or decor
   (`frame.behind` / `frame.over`). Never paint glyphs yourself.
5. Add `==` / `hashCode`, a doc comment with the tuned defaults, a CHANGELOG
   line and a test.

## Reporting a bug

A minimal `KineticText` (text, style, effects, direction) and what you saw.
RTL and mixed-script reports are especially welcome — include the exact
string.
