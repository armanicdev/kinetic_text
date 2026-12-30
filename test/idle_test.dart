// A label standing still costs nothing: a loop says when it will next change,
// and the host lets go of the frame clock until then.
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/ink.dart';

const accent = Color(0xFF3366FF);
const tick = Duration(milliseconds: 10);

Widget host(Widget child) => MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: child),
      ),
    );

/// Moves for the first tenth of every second, and remembers when it was drawn.
class _Blip extends TextEffect {
  const _Blip(this.seen);
  final List<double> seen;

  @override
  bool get continuous => true;

  @override
  double nextChange(double time) =>
      time - time.floor() < 0.1 ? time : time.floorToDouble() + 1;

  @override
  void apply(TextFrame frame, UnitSlice slice) => seen.add(frame.time);
}

/// Answers [nextChange] with a fixed value, and counts how often it is drawn.
class _Answers extends TextEffect {
  const _Answers(this.answer, this.drawn);
  final double? answer;
  final List<double> drawn;

  @override
  bool get continuous => true;

  @override
  double nextChange(double time) => answer ?? super.nextChange(time);

  @override
  void apply(TextFrame frame, UnitSlice slice) => drawn.add(frame.time);
}

void main() {
  setUpAll(loadLeraw);

  test('no loop changes before it said it would', () async {
    final loops = <TextEffect>[
      const Shimmer(),
      const Shimmer(period: Duration(milliseconds: 900), rest: 0.8),
      const Shimmer(rest: 0, origin: SweepOrigin.center),
      const Spotlight(focus: accent),
      const Spotlight(period: Duration(milliseconds: 700), rest: 0.7),
      const Sparkle(color: accent, count: 1),
      const Sparkle(color: accent, count: 2, period: Duration(seconds: 1)),
      const Flicker(),
      const Flicker(count: 5, period: Duration(milliseconds: 1100)),
      const Typewriter(cursor: accent),
      const Typewriter(cursor: accent, blink: Duration(milliseconds: 777)),
      const Float(),
      const Wave(),
      const Sway(),
      const Pulse(color: accent),
      const Glow(color: accent, period: Duration(seconds: 1)),
      GradientInk.rainbow(flow: const Duration(seconds: 2)),
    ];
    final random = Random(20);
    final s = shape('Pay now', style: leraw.copyWith(fontSize: 16));
    final all = UnitSlice([for (final u in s.units) u.index]);
    final poses = List.generate(s.units.length, (_) => UnitPose());
    var rested = 0;
    for (final loop in loops) {
      expect(loop.continuous, isTrue);
      Future<Pixels> at(double time) => render(
            s,
            (c) => paintFrame(
              c,
              composeFrame(
                shaped: s,
                effects: [(loop, all)],
                progress: 1,
                time: time,
                reduced: false,
                poses: poses,
              ),
            ),
          );
      for (var k = 0; k < 14; k++) {
        final time = random.nextDouble() * 12;
        final next = loop.nextChange(time);
        expect(next, greaterThanOrEqualTo(time), reason: '$loop at $time');
        if (next - time < 1e-6) continue;
        rested++;
        final before = await at(time);
        for (final part in [0.5, 0.999]) {
          final then = await at(time + (next - time) * part);
          expect(then.worstAgainst(before), 0,
              reason: '$loop at $time, still until $next');
        }
      }
    }
    expect(rested, greaterThan(60), reason: 'they do rest');
    s.dispose();
  });

  testWidgets('a resting loop schedules no frames', (tester) async {
    var frames = 0;
    tester.binding.addPersistentFrameCallback((_) => frames++);
    // Frames drawn over seven seconds of 100 Hz.
    Future<int> framesOf(TextEffect effect) async {
      await tester.pumpWidget(host(KineticText('Pay now', effects: [effect])));
      frames = 0;
      for (var t = 0; t < 700; t++) {
        await tester.pump(tick);
      }
      final drawn = frames;
      await tester.pumpWidget(host(const SizedBox()));
      await tester.pump(); // the frame already asked for
      expect(tester.binding.hasScheduledFrame, isFalse);
      return drawn;
    }

    expect(await framesOf(const Float()), 700, reason: 'it never rests');
    // Half of every 3.6 s is rest: 3.6 s of seven are spent sweeping.
    expect(await framesOf(const Shimmer()), inInclusiveRange(350, 380));
    expect(await framesOf(const Spotlight()), inInclusiveRange(350, 380));
    // The type-on run, then two changes every 530 ms.
    expect(await framesOf(const Typewriter(cursor: accent)),
        inInclusiveRange(110, 118));
    // One letter, a third of a second in every 2.4.
    expect(await framesOf(const Flicker(count: 1)), lessThan(190));
  });

  testWidgets('time does not stop, or drift, while a loop rests',
      (tester) async {
    final seen = <double>[];
    await tester.pumpWidget(host(KineticText('abc', effects: [_Blip(seen)])));
    expect(seen, [0]);
    var drawn = 1;
    var wakes = 0;
    for (var ms = 10; ms <= 5200; ms += 10) {
      await tester.pump(tick);
      if (seen.length == drawn) continue;
      if (seen.last - seen[drawn - 1] > 0.5) wakes++;
      drawn = seen.length;
      expect(seen.last, closeTo(ms / 1000, 1e-6));
      expect(seen.last % 1, lessThan(0.121), reason: 'awake only to move');
    }
    expect(wakes, 5);
    await tester.pumpWidget(host(const SizedBox()));
  });

  testWidgets('what comes in during a rest is drawn at the present',
      (tester) async {
    final seen = <double>[];
    Widget label(TextEffect effect) =>
        host(KineticText('abc', effects: [effect]));
    await tester.pumpWidget(label(const Shimmer(period: Duration(seconds: 8))));
    await tester.pump(const Duration(seconds: 3));
    for (var i = 0; i < 40; i++) {
      await tester.pump(tick * 10);
    }
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'at rest');
    await tester.pumpWidget(label(_Blip(seen)));
    expect(seen.first, closeTo(7, 0.001));
    await tester.pumpWidget(host(const SizedBox()));
  });

  testWidgets('an effect that does not say is drawn every frame',
      (tester) async {
    for (final answer in [null, double.nan, -1.0]) {
      final drawn = <double>[];
      await tester.pumpWidget(
          host(KineticText('abc', effects: [_Answers(answer, drawn)])));
      for (var i = 0; i < 20; i++) {
        await tester.pump(tick);
      }
      expect(drawn.length, 21, reason: 'answered $answer');
      await tester.pumpWidget(host(const SizedBox()));
    }
  });

  testWidgets('a loop that is over lets go for good, until it is changed',
      (tester) async {
    final drawn = <double>[];
    Widget label(TextEffect effect) =>
        host(KineticText('abc', effects: [effect]));
    await tester.pumpWidget(label(_Answers(double.infinity, drawn)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(drawn.length, lessThanOrEqualTo(2));
    await tester.pumpWidget(label(const Float()));
    await tester.pump(tick);
    expect(tester.binding.hasScheduledFrame, isTrue, reason: 'moving again');
    await tester.pumpWidget(host(const SizedBox()));
  });

  testWidgets('one restless loop keeps the others company', (tester) async {
    await tester.pumpWidget(host(const KineticText.rich([
      TextRun('Pay ', effects: [Shimmer(rest: 0.85)]),
      TextRun('now', effects: [Float()]),
    ])));
    for (var i = 0; i < 300; i++) {
      await tester.pump(tick);
      expect(tester.binding.hasScheduledFrame, isTrue);
    }
    await tester.pumpWidget(host(const SizedBox()));
  });

  testWidgets('a loop off the screen stays asleep', (tester) async {
    Widget page({required bool shown}) => host(TickerMode(
          enabled: shown,
          child: const KineticText('Pay now', effects: [Shimmer()]),
        ));
    await tester.pumpWidget(page(shown: true));
    await tester.pump(const Duration(milliseconds: 2500)); // into the rest
    await tester.pumpWidget(page(shown: false));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    await tester.pumpWidget(page(shown: true));
    var woke = false;
    for (var i = 0; i < 400 && !woke; i++) {
      await tester.pump(tick);
      woke = tester.binding.hasScheduledFrame;
    }
    expect(woke, isTrue);
    await tester.pumpWidget(host(const SizedBox()));
  });

  testWidgets('a label with nothing to play is still at once', (tester) async {
    for (final effects in <List<TextEffect>>[
      const [],
      const [Tint(accent)],
      const [Glow(color: accent)],
      const [Highlight(color: accent, sweep: false)],
      [GradientInk.rainbow()],
    ]) {
      await tester.pumpWidget(host(KineticText('Static', effects: effects)));
      var frames = 0;
      while (tester.binding.hasScheduledFrame && frames < 90) {
        await tester.pump(tick);
        frames++;
      }
      expect(frames, lessThanOrEqualTo(2), reason: '$effects');
      await tester.pumpWidget(host(const SizedBox()));
    }
    // Someone is waiting for the end of this one.
    var ends = 0;
    await tester.pumpWidget(host(KineticText('Static', onEnd: () => ends++)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(ends, 0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(ends, 1);
  });
}
