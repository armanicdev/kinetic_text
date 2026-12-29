// KineticText as a widget among others: its controller, its callbacks, and
// what it does — and leaves alone — when something around it changes.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/hosts.dart';
import 'support/ink.dart';

void main() {
  setUpAll(loadLeraw);
  const quick = Duration(milliseconds: 100);

  group('a controller', () {
    testWidgets('follows a keyed replacement', (tester) async {
      // The new label mounts before the old one is disposed, which used to
      // detach the controller from both.
      final controller = KineticController();
      Widget label(int key) => page(KineticText('abc',
          key: ValueKey(key),
          controller: controller,
          duration: quick,
          effects: const [Rise()]));
      await tester.pumpWidget(label(0));
      await tester.pumpWidget(label(1));
      expect(controller.isAttached, isTrue);
      await tester.pumpAndSettle();
      controller.replay();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.progress!.value, closeTo(0.5, 0.01));
      await tester.pumpWidget(page(const SizedBox()));
      expect(controller.isAttached, isFalse);
    });

    testWidgets('can move to another label and back', (tester) async {
      final controller = KineticController();
      Widget pair({required bool first}) => page(Column(children: [
            KineticText('one', controller: first ? controller : null),
            KineticText('two', controller: first ? null : controller),
          ]));
      await tester.pumpWidget(pair(first: true));
      await tester.pumpWidget(pair(first: false));
      expect(controller.isAttached, isTrue);
      await tester.pumpWidget(pair(first: true));
      expect(controller.isAttached, isTrue);
      await tester.pumpAndSettle();
    });
  });

  group('onEnd', () {
    testWidgets('may rebuild its screen, reduced motion or not',
        (tester) async {
      for (final reduce in [false, true]) {
        var ends = 0;
        await tester.pumpWidget(page(
          Rebuilder((rebuild) => KineticText('abc',
                  duration: quick, effects: const [Rise()], onEnd: () {
                ends++;
                rebuild();
              })),
          reduce: reduce,
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull, reason: 'reduced: $reduce');
        expect(ends, 1, reason: 'reduced: $reduce');
        await tester.pumpWidget(page(const SizedBox()));
      }
    });

    testWidgets('is not called for a run that never was', (tester) async {
      for (final reduce in [false, true]) {
        await tester.pumpWidget(page(
          KineticText('abc',
              autoplay: false, onEnd: () => fail('nothing was played')),
          reduce: reduce,
        ));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpWidget(page(const SizedBox()));
      }
    });

    testWidgets('is called for every replay under reduced motion too',
        (tester) async {
      var ends = 0;
      final controller = KineticController();
      Widget label(int replay) => page(
            KineticText('abc',
                controller: controller,
                replayKey: replay,
                onEnd: () => ends++,
                effects: const [Rise()]),
            reduce: true,
          );
      await tester.pumpWidget(label(0));
      expect(ends, 1);
      // Whoever plays and then waits must not hear of the end first.
      var waiting = false;
      controller.replay();
      waiting = ends == 1;
      await tester.pump();
      expect(waiting, isTrue);
      expect(ends, 2);
      await tester.pumpWidget(label(1));
      expect(ends, 3);
      controller.resume(); // already at its end: nothing to run
      await tester.pump();
      expect(ends, 3);
    });

    testWidgets('is called once when motion is reduced half-way',
        (tester) async {
      var ends = 0;
      Widget label({required bool reduce, Duration delay = Duration.zero}) =>
          page(
            KineticText('abc',
                delay: delay, effects: const [Rise()], onEnd: () => ends++),
            reduce: reduce,
          );
      await tester.pumpWidget(label(reduce: false));
      await tester.pump(quick);
      await tester.pumpWidget(label(reduce: true));
      await tester.pump(const Duration(seconds: 2));
      expect(ends, 1);
      await tester.pumpWidget(page(const SizedBox()));
      // Or while it was still waiting for its delay.
      const delay = Duration(seconds: 5);
      await tester.pumpWidget(label(reduce: false, delay: delay));
      await tester.pump(quick);
      await tester.pumpWidget(label(reduce: true, delay: delay));
      await tester.pump(const Duration(seconds: 9));
      expect(ends, 2);
    });
  });

  testWidgets('reduceMotion takes effect on a live label', (tester) async {
    Widget label({required bool? reduce}) => page(
        KineticText('abc', reduceMotion: reduce, effects: const [Float()]));
    await tester.pumpWidget(label(reduce: null));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(label(reduce: true));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(label(reduce: false));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(page(const SizedBox()));
  });

  group('the text is not shaped again', () {
    testWidgets('for a new colour, and is painted in it', (tester) async {
      final key = GlobalKey();
      Widget label(Color color) => page(RepaintBoundary(
          key: key,
          child: KineticText('Fresh harvest',
              style: TextStyle(color: color), effects: const [Float()])));
      await tester.pumpWidget(label(const Color(0xFF000000)));
      await tester.pump(quick);
      final shaped = ShapedText.debugShapeCount;
      for (var i = 1; i <= 8; i++) {
        await tester.pumpWidget(label(Color.fromARGB(255, i * 31, 0, 0)));
      }
      expect(ShapedText.debugShapeCount, shaped);
      final shot = await shoot(tester, key);
      var red = 0;
      var other = 0;
      for (var i = 0; i < shot.bytes.length; i += 4) {
        if (shot.bytes[i + 3] < 255) continue;
        shot.bytes[i] > 200 ? red++ : other++;
      }
      expect(red, greaterThan(100), reason: 'the moving letters too');
      expect(other, 0);
      await tester.pumpWidget(page(const SizedBox()));
    });

    testWidgets('for a new underline, though it is drawn', (tester) async {
      final key = GlobalKey();
      Widget label(TextDecoration decoration) => page(RepaintBoundary(
          key: key,
          child: KineticText('nnn',
              style: TextStyle(decoration: decoration),
              effects: const [Float()])));
      await tester.pumpWidget(label(TextDecoration.none));
      await tester.pump(quick);
      final before = (await shoot(tester, key)).ink;
      final shaped = ShapedText.debugShapeCount;
      await tester.pumpWidget(label(TextDecoration.underline));
      expect(ShapedText.debugShapeCount, shaped);
      expect((await shoot(tester, key)).ink, greaterThan(before + 60));
      await tester.pumpWidget(page(const SizedBox()));
    });

    testWidgets('while its box resizes and the lines stay as they are',
        (tester) async {
      Widget box(double width, String text) => page(SizedBox(
          width: width,
          child: Align(
              alignment: Alignment.centerLeft,
              child: KineticText(text,
                  effects: const [Tint(Color(0xFF123456))]))));
      await tester.pumpWidget(box(300, 'Short label'));
      final shaped = ShapedText.debugShapeCount;
      for (var w = 301.0; w < 330; w++) {
        await tester.pumpWidget(box(w, 'Short label'));
      }
      expect(ShapedText.debugShapeCount, shaped);
      // Narrow enough to break the line, it has to be.
      await tester.pumpWidget(box(90, 'Short label'));
      expect(ShapedText.debugShapeCount, shaped + 1);
      final two = tester.getSize(find.byType(KineticText));
      expect(two.height, greaterThan(50));
      await tester.pumpAndSettle();
    });

    testWidgets('and lands where a fresh one would after a resize',
        (tester) async {
      final key = GlobalKey();
      for (final align in TextAlign.values) {
        Widget box(double width) => page(RepaintBoundary(
            key: key,
            child: SizedBox(
                width: width,
                child: KineticText('Pay before Friday',
                    textAlign: align,
                    autoplay: false,
                    effects: const [Wipe(), Tint(Color(0xFF004488))]))));
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(box(280));
        final fresh = await shoot(tester, key);
        await tester.pumpWidget(page(const SizedBox()));
        for (final width in [310.0, 120.0, 260.0, 280.0]) {
          await tester.pumpWidget(box(width));
        }
        expect((await shoot(tester, key)).worstAgainst(fresh), 0,
            reason: '$align');
      }
    });
  });

  testWidgets('a font that arrives late is picked up, as Text picks it up',
      (tester) async {
    const late = TextStyle(fontFamily: 'Late', fontSize: 30);
    const text = 'iiiiWWWW';
    await tester.pumpWidget(page(const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, style: late),
        KineticText(text, style: late, effects: [Rise()]),
        TextMorph(text, style: late),
        TickerText(text, style: late),
      ],
    )));
    await tester.pumpAndSettle();
    final standIn = tester.getSize(find.text(text)).width;
    await tester.runAsync(() => loadLeraw(as: 'Late'));
    await tester.pumpAndSettle();
    final width = tester.getSize(find.text(text)).width;
    expect(width, isNot(closeTo(standIn, 5)));
    for (final type in [KineticText, TextMorph]) {
      expect(tester.getSize(find.byType(type)).width, closeTo(width, 1),
          reason: '$type');
    }
    // One glyph a slot: no kerning.
    expect(tester.getSize(find.byType(TickerText)).width, closeTo(width, 6));
  }, skip: !haveLeraw);

  testWidgets('it wraps, or does not, as Text does', (tester) async {
    const text = 'several words in a narrow box\nand a second line';
    Widget box(Widget child, {bool wrap = true}) => page(DefaultTextStyle(
        style: leraw,
        softWrap: wrap,
        child: SizedBox(width: 110, child: child)));
    for (final wrap in [true, false]) {
      await tester.pumpWidget(box(const Text(text), wrap: wrap));
      final plain = tester.getSize(find.byType(Text));
      await tester.pumpWidget(box(const KineticText(text), wrap: wrap));
      expect(tester.getSize(find.byType(KineticText)), plain,
          reason: 'ambient softWrap $wrap');
      await tester
          .pumpWidget(box(KineticText(text, softWrap: wrap), wrap: !wrap));
      expect(tester.getSize(find.byType(KineticText)), plain,
          reason: 'its own softWrap $wrap');
    }
    await tester.pumpAndSettle();
  });

  testWidgets('blank texts are harmless under every effect', (tester) async {
    const ink = Color(0xFF000000);
    for (final text in ['', ' ', '\n']) {
      await tester.pumpWidget(page(KineticText(text, effects: const [
        Rise(), Glint(), Prism(), Blur(), Typewriter(cursor: ink), Bounce(), //
        Squeeze(), Outline(), Scramble(), Wipe(), Flip(), Tumble(), Shimmer(),
        Sparkle(color: ink), Float(), Wave(), Sway(), Pulse(color: ink),
        Spotlight(focus: ink), Flicker(), Glow(), Tint(ink),
        Highlight(color: ink), Underline(color: ink),
      ])));
      await tester.pump(quick);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: '"$text"');
      await tester.pumpWidget(page(const SizedBox()));
    }
  });

  test('a stagger from the middle starts at once, odd or even', () {
    for (var n = 1; n < 12; n++) {
      final slice = UnitSlice(List.generate(n, (i) => i));
      for (final order in [StaggerOrder.center, StaggerOrder.edges]) {
        final ranks = [for (var k = 0; k < n; k++) slice.rank(k, order)];
        expect(ranks.reduce((a, b) => a < b ? a : b), 0,
            reason: '$order of $n');
        expect(ranks.every((r) => r < n), isTrue);
        expect(ranks, ranks.reversed.toList(), reason: 'both ways at once');
      }
    }
  });

  test('a stand-in letter is set in the style of the one it stands in for', () {
    // Three spans deep: the size comes from the middle one.
    const text = 'aabb';
    final s = shape(
      text,
      span: const TextSpan(style: leraw, children: [
        TextSpan(text: 'aa'),
        TextSpan(style: TextStyle(fontSize: 60), children: [
          TextSpan(text: 'bb', style: TextStyle(color: Color(0xFFFF0000))),
        ]),
      ]),
    );
    final frame = TextFrame(
        shaped: s,
        progress: 0,
        time: 0,
        poses: List.generate(4, (_) => UnitPose()));
    const Scramble(glyphs: 'M').apply(frame, const UnitSlice([0, 1, 2, 3]));
    final drawn = <double>[];
    final canvas = _ParagraphHeights(drawn);
    for (final decor in frame.over) {
      decor(canvas, frame);
    }
    expect(drawn.length, 4);
    expect(drawn[2], closeTo(drawn[0] * 60 / 26, 1));
    s.dispose();
  });
}

class _ParagraphHeights extends CountingCanvas {
  _ParagraphHeights(this.heights);
  final List<double> heights;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #drawParagraph) {
      final dynamic paragraph = invocation.positionalArguments.first;
      heights.add(paragraph.height as double);
    }
    return super.noSuchMethod(invocation);
  }
}
