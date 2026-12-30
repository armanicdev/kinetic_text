# Changelog

## 1.3.0

Every letter really does move whole, a moving letter costs the same in a
paragraph as in a word, and a label standing still costs nothing.

### Faster

Measured in release builds, against 1.2.1:

- **Frames.** Each moving letter used to walk its whole paragraph again, so a
  frame grew with the square of the text. The class twins are now recorded
  once and replayed: a frame of 25 moving letters takes a third of the UI
  thread's time, one of 165 letters about a tenth.
- **Letters that travel or fade together share one layer** — a `Rise` with
  `stagger: 0`, a cross-fade: one layer a line instead of one a letter.
  Letters that grow, turn or take a tint of their own still have one each. A
  `Glow` round letters that only move adds one layer, not one a letter.
- **Loops rest.** A `Shimmer` or `Spotlight` between sweeps, a `Typewriter`
  cursor between blinks, a `Flicker` or `Sparkle` between glints let go of the
  frame clock until they next move: a blinking cursor draws four frames a
  second instead of sixty. A label with nothing to play is still at once.
- **`TextMorph`** builds an exchange once instead of every frame, and shapes
  each text once: half the work on mount and on every change.
- **Shaping** is two to three times faster for Latin text, up to twice for
  Kurdish, and about as fast as it was for Arabic full of ligatures, which are
  now found and kept whole. It is skipped altogether for a new colour (a theme
  fading from light to dark) and for a box that resizes without moving a
  letter. Letters are only measured once something acts on them.

### Fixed

What is drawn:

- **Kurdish and Arabic labels of more than one line.** On a line that ends in a
  line break the letters were cut to pieces as they moved, and an `Underline`
  or a `Highlight` was drawn beside its words: the engine boxes such letters
  some way off their ink. They move whole now, and are marked where they are.
  So are the words beside a Latin one that a right-to-left line wraps after.
- **Ligatures are one unit**, as 1.0.0 said they were. The three letters of an
  `ffi` and the two of a lam-alef each flew off with a slice of the glyph, in
  every font that has them, Roboto included.
- **A moving letter is as tall as a resting one.** Where the font engine hints
  (FreeType: Linux, Android, the web's WebAssembly renderer) round letters
  could lose a row of pixels, top and bottom, for as long as they moved.
- **No seams.** Joined letters fading together showed a dark tick at every
  join.
- **The ellipsis** of a text cut after a space vanished while anything moved.
  It belongs to the last letter now, and moves with it.
- A word broken over several lines moves with all of its lines.
- A word set apart by a direction mark, as a name in a sentence that reads the
  other way should be, is highlighted and turns where it stands. Its box went
  on to wherever the mark had been put.
- **Letter-spaced text in a box exactly as wide**, as in a dialog or a `Row`,
  keeps still but for what moves. Centred, all of it could jump by half of the
  spacing as an effect set in, or its last word to the next line.
- Letters keep their tops and tails on lines set lower than they are, with a
  `height` below 1.
- `TextUnit.line` gives every line its unit. A short right-to-left line before
  a line break had none, and was missing until the end.
- An underline or a background on the base style of a `KineticText.rich` stays
  on the line. It used to break up and fly off with the letters.
- `MorphStyle.fold` leaves no hairlines above and below the text.
- `Scramble` sets its stand-ins in the full style of nested spans.
- A `Typewriter`'s cursor waits where its first letter will come. On one run of
  a sentence it waited at the start of the sentence.
- `ShapedText.lines` reach as far as their ellipsis does.

`KineticText`, `TextMorph` and `TickerText`:

- **A font that loads late** (`google_fonts`, a web font) is picked up, by the
  stand-in letters of a `Scramble` too. The text used to stay in the fallback
  font for good.
- **iOS's "Reduce Motion" is honoured.** Only Android's "Remove animations"
  was: iOS says it another way.
- `reduceMotion` takes effect when it changes on a live widget.
- They line up with a `Text` whichever baseline a row asks for. `Text` answers
  with its alphabetic one even where the ideographic one is wanted.
- A screen reader is told the direction of the label it speaks: right to left
  for a Kurdish `semanticsLabel`, though the figure it stands for has none.

`KineticText`:

- A `KineticController` survives a keyed replacement of its label. The new
  label attached it, then the old one's disposal silently detached it.
- A controller has its way with a label still waiting for its `delay`. Played
  by hand, the label used to play again when the delay ran out.
- `onEnd` may call `setState` under reduced motion and with a `duration` of
  zero; it used to be called in the middle of a build. Under reduced motion it
  is called when the run would have ended, for a replay too, whatever a
  controller does to the run on the way. It is never called for a label that
  does not play: one with `autoplay: false`, or with a `progress` of its own.
- The ambient `DefaultTextStyle.softWrap` and `DefaultTextHeightBehavior`, and
  a style's own `overflow`, are honoured as `Text` honours them.
- `StaggerOrder.center` starts at once on an even number of units. Two words
  used to wait for more than half the run.

`TextMorph`:

- **A new value mid-flight picks every letter up from where it is.** The value
  it interrupted used to jump into place first, and the box to its width.
- **Joined letters stay joined.** From گەشت to گەشتەکان the last letter of the
  word opens up to join the next. It used to take its new form at once and
  jump off, leaving a gap in the word; now the two forms are exchanged.
- The value on its way out keeps its own look. One without a `style` took on
  that of the value replacing it.
- A letter in another size is another letter, and is exchanged. One the two
  values share used to jump from the one size to the other.
- The old underline fades into the new. Both used to be there in full from the
  first frame, however far past the box.
- The box eases from one height to another; it used to stay as tall as the
  taller of the two.
- Under reduced motion it sits where it sits with motion: the same height, the
  same `alignment`.
- It reports a text baseline, starts its `intro` from nothing on the first
  frame, and reads the bold-text setting and the locale.

`TickerText`:

- A turn is the same at every frame rate. The spring is solved rather than
  stepped, and the first frame counts for as long as it was.
- A digit with five steps to go turns the way the figure does: from 2 to 7 it
  passes 3, 4, 5 and 6. It used to go down through 1, 0, 9 and 8.
- A sign that a new digit pushes along — the `$` of $99 to $100 — fades out
  where it stood. It used to vanish.
- A slot eases to the width of its new character. What stood beyond it used to
  jump when a narrow one made way for a wide one, or when one was dropped just
  after it had come.
- Its width eases in an `IntrinsicWidth` too.
- A new colour mid-roll no longer snaps the width, and a new line height is
  laid out even where the figure is no wider for it.
- It reads the bold-text setting and the locale.

### New

- `TextEffect.nextChange` — how a loop of your own says that it is resting,
  and until when. Without it an effect is drawn every frame, as before.
- `KineticText.softWrap`.
- `paintGlyphsOf(soft: true)`, for glyphs about to be blurred.

### Worth knowing

- A `TextMorph` in a baseline-aligned `Row` now sits on the baseline, where it
  used to hang from the top of the row.
- A text with ligatures has fewer units than it had, so its stagger is spread
  over fewer steps.
- On an iPhone with "Reduce Motion" on, labels now stand still, as they do on
  an Android phone without animations. `reduceMotion: false` makes one move all
  the same.
- Under reduced motion `onEnd` comes after `delay` and `duration`, no longer
  the moment the label is built. A test that counted on that has to wait.
- An effect that `implements TextEffect` rather than extending it needs a
  `nextChange`; `=> time` is always right.

## 1.2.1

- `TickerText` keeps its digits in order when its `anchor` changes on a live
  widget, as it does when the app switches between a right-to-left and a
  left-to-right language. The wheels were rebuilt under the old anchor, so
  the figure read backwards until it remounted.

## 1.2.0

`TickerText` turns like a real counter.

- **Spring wheels.** Every character's wheel rides a damped spring instead of
  chasing its target on an exponential curve. A digit gathers speed, then
  lands with the faintest settle, within `duration`, where it used to crawl
  through a long tail. A new value mid-roll keeps the speed the wheel has, so
  a run of changes reads as one continuous motion.
- **Motion blur.** A fast-turning glyph smears along its travel in proportion
  to its speed, as a shutter would see it; settled glyphs stay crisp.
  `motionBlur: false` turns it off, and reduced motion never smears.
- **The ripple.** `stagger` (24 ms by default) sets each moving wheel off a
  beat after the one nearer the anchor edge, a carry rippling up the figure.
  Only a wheel at rest waits; one already turning redirects at once.
  `Duration.zero` sets every wheel off together.
- **New digits roll in.** A digit that joins the figure (999 to 1,000) arrives
  one step back on its own wheel and rolls into place as it fades in, the way
  the figure turns.

## 1.1.0

- **`SheenMorph.sweepDirection`.** The sheen's physical sweep can now be set
  apart from the text's layout: `ltr` sweeps left to right, `rtl` right to
  left, mixed-script labels included. Exit and arrival both follow it, and the
  first sheen colour starts at its origin. Left null, each text keeps sweeping
  in its own reading order.

## 1.0.0

The engine is finished: every letter moves whole, every sweep reads the way
its words do, and ten new effects.

### Every letter moves whole

- **Glyph-exact units.** A glyph's ink does not stop at its box: the tail of a
  Kurdish `ڕ` and the V under it, an italic overhang, a stacked mark all reach
  into the next letter's box or below the line. Units used to be cut out along
  their boxes, so a moving letter lost those parts and left them behind on its
  neighbour (the shimmer artefact on `ڕ`). Now every unit is drawn from a
  *class twin* — the same paragraph laid out again with only one class of
  units inked — clipped to a generous cell, so a moving letter carries all of
  its ink and leaves none behind. The twins stack back into the original
  pixel for pixel; they are built lazily, the first time something moves, and
  a text at rest is still one plain paint.
- **Ink passes are exact too.** A tint, a sheen or a mask applies inside each
  moving letter's own layer, and over exactly the glyphs of its slice.
- **Ligatures are one unit.** Characters the font sets as one glyph (`fi`, a
  lam-alef) move together instead of each carrying half a glyph.
- Underlines and span backgrounds stay on the line under moving letters,
  drawn once and exactly; an ellipsis survives while a letter moves.

### Direction and alignment from the text itself

- **`KineticText` and `TextMorph` read in the text's own direction.** With no
  `textDirection` given, a paragraph takes the direction of its first letter
  (the HTML `dir="auto"` rule): an English label on a Kurdish page reads left
  to right, its `!` on the right; a Kurdish label on an English page right to
  left, aligned right. Text with no letter (a figure) follows the ambient
  `Directionality`. Pass `textDirection` to pin a label to the page.
- **Every sweep follows the words it runs over.** `Shimmer`, `Spotlight`,
  `GradientInk` (and its flow), `Highlight`, `Underline`, `Wipe`, `Sway`, the
  `Typewriter` cursor and the `Outline` trace take their direction from their
  own slice: a Kurdish word inside an English line shimmers right to left.
- **`SweepOrigin`** — `reading` (the default), `end`, `left`, `right`,
  `center` (out from the middle, two bands) and `edges` (in from both sides)
  — on `Shimmer`, `Spotlight` and `Wipe`.
- **`TextMorph.textAlign`.** `alignment` is now optional: when set it wins;
  otherwise `textAlign` (or the ambient `DefaultTextStyle.textAlign`) places
  each text — start by default, the start of that text's own direction.
- `ShapedText.directionOf`, `ShapedText.readingDirectionOf`,
  `TextFrame.directionOf` / `readsRtl`, `InkPass.textDirection`.

### Better motion

- **`Outline` traces in the text's own colour by default.** `color` is now
  optional; `colors` runs the rings through a gradient along the reading
  order, `Outline.rainbow()` through every hue; `fill: false` leaves the text
  outlined. The trace turns clockwise for a left-to-right letter and
  anticlockwise for a right-to-left one.
- `Shimmer` lifts its letters from the baseline instead of swelling them
  about their middle; `Bounce` and `Squeeze` land on the baseline.
- Poses gained `rotation`, `rotateX` and `rotateY` (a 3D tilt seen in
  perspective) and a `pivot` (`UnitPivot.center`, `baseline`, `top`,
  `bottom`); `poseMatrix` exposes the transform.
- `TickerText` resamples a turning glyph through a matrix filter (smooth at
  any fraction of a pixel, like every other moving glyph), never clips a
  glyph to its slot, and turns Arabic-Indic (`٠–٩`) and Persian (`۰–۹`)
  digits on their own rings.

### New effects

- **`Prism`** — the rainbow intro: letters rise in washed in the spectrum and
  settle into their own ink.
- **`Wipe`** — a soft edge uncovers the text, from any `SweepOrigin`.
- **`Flip`** — letters flip up in 3D perspective, about the baseline or about
  their middle.
- **`Tumble`** — letters drop in turned and land upright.
- **`Glow`** — a neon halo from a blurred copy of the ink; follows moving
  letters and any ink pass; still or breathing.
- **`Sway`** — letters swing on a pin, a beat apart.
- `Shimmer.rainbow`, `Glint.rainbow`, `Outline.rainbow`, and
  `rainbowColors` / `colorAround` for your own.
- `paintGlyphsOf` — draw a subset of a frame's letters, posed and inked (what
  `Glow` blurs).

### Breaking

- `paintUnit`, `paintResting` and `paintInk` are gone; `paintFrame`,
  `paintGlyphs` and `paintGlyphsOf` draw frames, and `ShapedText.paintUnits`
  / `paintExcept` draw units exactly.
- `ShapedText.cellOf` now includes the overhang margin (`ShapedText.overhang`
  of a line height on every side).
- `paintFrame` translates its decor by `origin` as well as its glyphs.
- The default direction change above: pass `textDirection:
  Directionality.of(context)` where a label must follow the page.

## 0.3.0

- **New: `TextMorph.keepShared`.** True by default, as before: the letters the
  two texts share at their start and end stay put. Set it false to exchange
  every unit, so the old value leaves whole and the new one arrives whole; with
  `unit: TextUnit.word` a value swaps word by word, no letter left standing
  because it happened to match.
- **New: `TextMorph.rich`.** One line in several styles, a name in full ink
  and a code after it in a quieter one, morphed as one: each unit keeps its
  span's style while it moves, and the diff reads the plain text. A new style
  on the same words restyles in place without an exchange.

- **`TextMorph` holds its leading edge.** `alignment` now defaults to
  `AlignmentDirectional.centerStart` (was `Alignment.center`). Centred, each
  text rode the middle of a box whose width was easing between the two
  values, so a word sliding up or down also drifted sideways; pinned to the
  start it moves only on the morph's own axis, in LTR and RTL. Pass
  `alignment: Alignment.center` to keep a centred label centred.

## 0.2.0

- **New: `TickerText`** — an odometer figure. One continuous wheel per
  character slot, chasing its target with frame-rate-independent exponential
  smoothing; retarget mid-roll and the wheels redirect without a reset.
  Digits take the shorter way round the 0–9 ring, other characters turn one
  step; eased width, per-slot fade for characters that come and go, a text
  baseline, reduced-motion snap, `TickerAnchor` (right for figures, left for
  labels) and `RollDirection` (auto from the number in the text, up, down).
- **`MorphStyle.roll` rebuilt on the same drum.** The leaving and arriving
  glyphs turn over a cylinder on one clock — foreshortened and dimmed by their
  angle, fully off past the drum's window — instead of sliding under a band
  clip that left a sliver of the old glyph showing. New `KineticEase.chase`
  (the ticker's exponential settle). The `travel` parameter is gone.
- **Moving letters are resampled, not re-placed.** A posed unit is drawn at
  rest into a layer whose matrix image filter carries the pose (the trick
  behind `Transform.filterQuality`), so a 1 px drift or a 0.92→1 grow is
  smooth at any fraction of a pixel. Under a raw canvas transform Impeller
  snapped glyph y to whole pixels and re-rasterized the atlas at each scale,
  which made a slow `Float` or `Glint` step pixel by pixel. Settled text is
  still crisp vector text.
- **Ten more effects.** Reveals `Bounce`, `Squeeze`, `Outline` (a stroke
  sweeps round each letter from a stroked twin of the same paragraph, then
  the fill rises), `Scramble`; loops `Wave`, `Pulse`, `Spotlight` (the
  shimmer's band as an alpha mask in one ink pass, the line held at `dim`,
  an optional `focus` outline under the band),
  `Flicker`; morph styles `fold` (split-flap) and `wipe`.
- `ShapedText.strokedTwin` — the same layout with a stroked ink, cached.
- `UnitPose.scaleY` — a vertical squash effects can compose with `scale`.
- `MorphStyle.exitEnd` / `enterStart` — where each leg of a morph runs; the
  band-clip hook (`clipToBand`) is removed.

## 0.1.0

First release.

- `KineticText` — text shaped once, animated per grapheme, word or line. Rich
  runs (`KineticText.rich`) scope effects to one span.
- Reveals: `Rise` (cascade, fade, pop), `Glint` (sheen draw-on), `Blur`,
  `Typewriter` (with a blinking cursor).
- Loops: `Shimmer` (sheen sweep with a letter pop, reading-order aware for
  RTL), `Sparkle`, `Float`.
- Ink: `GradientInk` (incl. `rainbow`, static or flowing), `Tint`.
- Decor: `Highlight` (marker sweep), `Underline` and `Underline.strike`
  (draw-on).
- `TextMorph` — a label that rewrites itself in place; shared letters stay,
  changed letters exchange in `sheen`, `slide`, `roll` (odometer) or
  `crossfade` style; the width eases underneath.
- `KineticController`, external `progress`, `replayKey`, a cancellable
  `delay`, reduced-motion handling, stagger orders (`reading`, `reverse`,
  `center`, `edges`, `scatter`).
- Lays out like `Text`: a render object with intrinsic sizes, a text
  baseline, `textAlign` / `maxLines` / `overflow` / `locale` /
  `strutStyle` / `textHeightBehavior`, the ambient `DefaultTextStyle` and
  bold-text accessibility setting.
- Effects and morph styles compare by value; a rebuild never re-shapes.
- `ShapedText`, `TextFrame`, `TextEffect` — the engine is open for your own
  effects.
