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

    testWidgets('says whether its label is moving', (tester) async {
      final controller = KineticController();
      await tester.pumpWidget(page(KineticText('abc',
          controller: controller,
          duration: quick * 10,
          effects: const [Rise()])));
      await tester.pump(quick * 3);
      final progress = controller.progress!;
      expect(progress.isAnimating, isTrue);
      controller.stop();
      expect(progress.isAnimating, isFalse);
      expect(progress.value, closeTo(0.3, 0.01));
      controller.resume();
      expect(progress.isAnimating, isTrue);
      await tester.pumpAndSettle();
      expect((progress.isAnimating, progress.value), (false, 1));
    });

    testWidgets('has its way with a label still waiting for its delay',
        (tester) async {
      var ends = 0;
      for (final (name, act, at, reported) in [
        ('play', (KineticController c) => c.play(), 1.0, 1),
        ('stop', (KineticController c) => c.stop(), 0.0, 0),
        ('finish', (KineticController c) => c.finish(), 1.0, 1),
        ('reset', (KineticController c) => c.reset(), 0.0, 0),
      ]) {
        ends = 0;
        final controller = KineticController();
        await tester.pumpWidget(page(KineticText('abc',
            controller: controller,
            delay: quick * 5,
            duration: quick,
            onEnd: () => ends++,
            effects: const [Rise()])));
        await tester.pump(quick);
        act(controller);
        for (var i = 0; i < 9; i++) {
          await tester.pump(quick); // past the delay, and a run after it
        }
        expect(controller.progress!.value, at, reason: name);
        expect(ends, reported, reason: '$name: played once at most');
        await tester.pumpWidget(page(const SizedBox()));
      }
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

    testWidgets('comes when it would have, under reduced motion too',
        (tester) async {
      var ends = 0;
      final controller = KineticController();
      Widget label(int replay) => page(
            KineticText('abc',
                controller: controller,
                replayKey: replay,
                delay: quick,
                duration: quick,
                onEnd: () => ends++,
                effects: const [Rise()]),
            reduce: true,
          );
      Future<void> endsAfter(Duration time, int count) async {
        final before = ends;
        var frames = 0;
        while (ends == before && frames < 100) {
          await tester.pump(const Duration(milliseconds: 5));
          frames++;
        }
        expect(ends, count);
        expect(frames * 5, closeTo(time.inMilliseconds, 15));
      }

      await tester.pumpWidget(label(0));
      await endsAfter(quick * 2, 1);
      controller.replay();
      await endsAfter(quick, 2);
      await tester.pumpWidget(label(1));
      await endsAfter(quick, 3);
      controller.resume(); // already at its end: nothing to run
      await tester.pump(quick * 3);
      expect(ends, 3);
      controller.replay();
      controller.finish(); // whoever cannot wait for it
      expect(ends, 4);
      controller.replay();
      controller.stop();
      await tester.pump(quick * 3);
      expect(ends, 4);
    });

    group('comes as often without motion as with it', () {
      /// When it came, in ms, to a label of [delay] and a run of a second,
      /// reduced as [reduce] says from each of its moments on, with [acts]
      /// done to it at theirs.
      Future<List<int>> endsOf(
        WidgetTester tester, {
        required Map<int, bool> reduce,
        Map<int, void Function(KineticController)> acts = const {},
        int delay = 0,
      }) async {
        final ends = <int>[];
        final controller = KineticController();
        var now = 0;
        await tester.pumpWidget(page(const SizedBox()));
        for (; now <= 6000; now += 50) {
          final reduced = reduce[now];
          if (reduced != null) {
            await tester.pumpWidget(page(
              KineticText('abc',
                  controller: controller,
                  delay: Duration(milliseconds: delay),
                  duration: const Duration(seconds: 1),
                  effects: const [Rise()],
                  onEnd: () => ends.add(now)),
              reduce: reduced,
            ));
          }
          acts[now]?.call(controller);
          await tester.pump(const Duration(milliseconds: 50));
        }
        return ends;
      }

      void play(KineticController c) => c.play();
      void resume(KineticController c) => c.resume();
      void reverse(KineticController c) => c.reverse();
      void stop(KineticController c) => c.stop();
      void finish(KineticController c) => c.finish();
      void reset(KineticController c) => c.reset();
      for (final (name, acts) in [
        ('left alone', <int, void Function(KineticController)>{}),
        ('resumed on its way', {300: resume}),
        ('stopped', {300: stop}),
        ('stopped and resumed', {300: stop, 500: resume}),
        ('stopped and finished', {300: stop, 500: finish}),
        ('finished twice', {300: finish, 500: finish}),
        ('reset', {300: reset}),
        ('reset and resumed', {300: reset, 500: resume}),
        ('reversed', {300: reverse}),
        ('reversed and resumed', {300: reverse, 500: resume}),
        ('played again', {300: play, 500: play}),
        ('played again after its end', {2000: play, 4000: resume}),
      ]) {
        testWidgets(name, (tester) async {
          for (final delay in [0, 400]) {
            final moving = await endsOf(tester,
                reduce: {0: false}, acts: acts, delay: delay);
            final still = await endsOf(tester,
                reduce: {0: true}, acts: acts, delay: delay);
            expect(still.length, moving.length,
                reason: 'delay $delay: $still for $moving');
          }
        });
      }

      testWidgets('reduced along the way', (tester) async {
        for (final (reduce, acts, delay, want) in [
          (
            {0: false, 400: true},
            <int, void Function(KineticController)>{},
            0,
            [1000]
          ),
          (
            {0: false, 200: true, 400: false, 600: true},
            <int, void Function(KineticController)>{},
            0,
            [1000]
          ),
          (
            {0: false, 300: true},
            <int, void Function(KineticController)>{},
            3000,
            [4000]
          ),
          (
            {0: true, 300: false},
            <int, void Function(KineticController)>{},
            3000,
            [4000]
          ),
          ({0: false, 600: true}, {300: stop}, 0, <int>[]),
          ({0: false, 600: true}, {300: stop, 900: finish}, 0, [900]),
        ]) {
          final got =
              await endsOf(tester, reduce: reduce, acts: acts, delay: delay);
          expect(got.length, want.length, reason: '$reduce: $got');
          for (var i = 0; i < want.length; i++) {
            expect(got[i], closeTo(want[i], 100), reason: '$reduce');
          }
        }
      });
    });

    testWidgets('may play the label again, at the same pace without motion',
        (tester) async {
      // Reported the moment it was asked for, the end of one run started the
      // next: a label on repeat never let go of the event loop, and a headline
      // went through a phrase every frame.
      for (final reduce in [false, true]) {
        var ends = 0;
        final controller = KineticController();
        await tester.pumpWidget(page(
          KineticText('abc',
              controller: controller,
              duration: quick,
              effects: const [Rise()], onEnd: () {
            if (++ends < 99) controller.replay();
          }),
          reduce: reduce,
        ));
        for (var i = 0; i < 100; i++) {
          await tester.pump(quick * 0.1);
        }
        expect(ends, inInclusiveRange(8, 10), reason: 'reduced: $reduce');
        await tester.pumpWidget(page(const SizedBox()));
      }
    });

    testWidgets('is not called for a label with a progress of its own',
        (tester) async {
      final own = AnimationController(vsync: tester, value: 0.3);
      addTearDown(own.dispose);
      final controller = KineticController();
      Widget label(Animation<double>? progress) => page(KineticText('abc',
          progress: progress,
          controller: controller,
          effects: const [Rise()],
          onEnd: () => fail('it plays nothing of its own')));
      await tester.pumpWidget(label(own));
      controller.play();
      await tester.pumpAndSettle();
      // Nor for one that is given it half-way, while something else follows
      // the run it was on.
      await tester.pumpWidget(page(const SizedBox()));
      Widget both(Animation<double>? progress) => page(Column(children: [
            if (controller.isAttached)
              AnimatedBuilder(
                  animation: controller.progress!,
                  builder: (_, __) =>
                      SizedBox(height: controller.progress!.value)),
            SizedBox(key: const ValueKey('label'), child: label(progress)),
          ]));
      await tester.pumpWidget(both(null));
      await tester.pumpWidget(both(null));
      await tester.pump(quick);
      await tester.pumpWidget(both(own));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await tester.pumpWidget(page(const SizedBox()));
    });

    testWidgets('may rebuild its screen when the run takes no time',
        (tester) async {
      var ends = 0;
      await tester.pumpWidget(page(Rebuilder((rebuild) => KineticText('abc',
              duration: Duration.zero, effects: const [Rise()], onEnd: () {
            ends++;
            rebuild();
          }))));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(ends, 1);
      await tester.pumpWidget(page(const SizedBox()));
      // However it is played, and whatever comes right after.
      final controller = KineticController();
      ends = 0;
      await tester.pumpWidget(page(KineticText('abc',
          controller: controller,
          autoplay: false,
          duration: Duration.zero,
          onEnd: () => ends++)));
      for (final (i, then) in [
        controller.finish,
        controller.stop,
        controller.reset,
      ].indexed) {
        controller.play();
        then();
        expect(ends, i, reason: 'not while it is being played');
        await tester.pump();
        expect(ends, i + 1);
      }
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
      await tester.pump(delay);
      expect(ends, 1);
      await tester.pumpAndSettle();
      expect(ends, 2);
    });
  });

  testWidgets('motion is reduced for either of the two platform settings',
      (tester) async {
    // Android's "Remove animations" and iOS's "Reduce Motion".
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    Widget all(int n) => MediaQuery.fromView(
          view: tester.view,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(children: [
              const KineticText('Hello', effects: [Float()]),
              TextMorph('$n'),
              TickerText('$n'),
            ]),
          ),
        );
    var n = 0;
    Future<bool> moving() async {
      await tester.pumpWidget(all(++n));
      await tester.pump(quick);
      return tester.binding.transientCallbackCount > 0;
    }

    await tester.pumpWidget(all(n));
    expect(await moving(), isTrue);
    for (final features in const [
      FakeAccessibilityFeatures(disableAnimations: true),
      FakeAccessibilityFeatures(reduceMotion: true),
    ]) {
      platform.accessibilityFeaturesTestValue = features;
      await tester.pump(); // while it is on the screen
      expect(tester.binding.transientCallbackCount, 0, reason: '$features');
      expect(await moving(), isFalse, reason: '$features');
      platform.clearAccessibilityFeaturesTestValue();
      expect(await moving(), isTrue, reason: 'and back');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('told to move all the same, a label takes its time',
      (tester) async {
    // Flutter runs its own animations twenty times as fast then.
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    platform.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    final controller = KineticController();
    Widget both(String text) => page(Column(children: [
          KineticText('Hello',
              controller: controller,
              reduceMotion: false,
              duration: const Duration(seconds: 1),
              effects: const [Rise()]),
          TextMorph(text,
              reduceMotion: false, duration: const Duration(seconds: 1)),
        ]));
    await tester.pumpWidget(both('Autumn'));
    await tester.pumpWidget(both('Winter'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.progress!.value, closeTo(0.5, 0.05));
    expect(tester.binding.transientCallbackCount, 2);
    await tester.pumpAndSettle();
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

  testWidgets('a text seen whole is not taken back when motion returns',
      (tester) async {
    final key = GlobalKey();
    final controller = KineticController();
    for (final onEnd in [null, () {}]) {
      for (final delay in [Duration.zero, quick * 4]) {
        Widget label({required bool reduce}) => page(
              RepaintBoundary(
                key: key,
                child: KineticText('Hello there',
                    controller: controller,
                    delay: delay,
                    duration: quick * 10,
                    effects: const [Typewriter()],
                    onEnd: onEnd),
              ),
              reduce: reduce,
            );
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(label(reduce: false));
        await tester.pump(quick * 2);
        await tester.pumpWidget(label(reduce: true));
        await tester.pump(quick);
        final whole = (await shoot(tester, key)).ink;
        await tester.pumpWidget(label(reduce: false));
        await tester.pump(quick * 0.5);
        expect((await shoot(tester, key)).ink, whole);
        // The next run is shown again.
        controller.replay();
        await tester.pump();
        await tester.pump(quick * 3);
        expect((await shoot(tester, key)).ink, lessThan(whole * 0.7));
        await tester.pumpAndSettle();
        expect((await shoot(tester, key)).ink, whole);
      }
    }
  });

  testWidgets('what comes a frame after the label still plays', (tester) async {
    // A text on its way, an effect chosen by a first frame: nothing on the
    // screen read the run until then, and it must not be over for that.
    final key = GlobalKey();
    Widget label(String text, List<TextEffect> effects) => page(RepaintBoundary(
        key: key,
        child: KineticText(text,
            duration: const Duration(seconds: 1), effects: effects)));
    for (final (name, before, after) in [
      ('text', label('', const [Typewriter()]), const [Typewriter()]),
      ('effect', label('Loaded', const []), const [Rise()]),
    ]) {
      await tester.pumpWidget(page(const SizedBox()));
      await tester.pumpWidget(before);
      await tester.pump(quick * 0.16);
      await tester.pumpWidget(label('Loaded', after));
      await tester.pump(quick * 3);
      final playing = (await shoot(tester, key)).ink;
      await tester.pumpAndSettle();
      final played = (await shoot(tester, key)).ink;
      expect(playing, lessThan(played * 0.7), reason: 'the $name');
    }
    // Nor for a box that opens from no width at all.
    for (final effect in const <TextEffect>[
      Rise(),
      Typewriter(),
      Wipe(),
      Outline(),
      Scramble(),
    ]) {
      await tester.pumpWidget(page(const SizedBox()));
      for (var width = 0.0; width <= 200; width += 50) {
        await tester.pumpWidget(
            page(RepaintBoundary(
                key: key,
                child: SizedBox(
                    width: width,
                    child: KineticText('Settings',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        duration: const Duration(seconds: 1),
                        effects: [effect])))),
            duration: quick * 0.4);
      }
      final playing = await shoot(tester, key);
      await tester.pumpAndSettle();
      expect(playing.movedTo(await shoot(tester, key)), greaterThan(400),
          reason: '$effect, a sixth of the way');
    }
    // Long after, there is nothing left to join.
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pumpWidget(label('Loaded', const []));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    final still = (await shoot(tester, key)).ink;
    await tester.pumpWidget(label('Loaded', const [Rise()]));
    expect((await shoot(tester, key)).ink, still);
    expect(tester.binding.hasScheduledFrame, isFalse);
  }, skip: !haveLeraw);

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

  testWidgets('Scramble sets its letters in a font that arrives late too',
      (tester) async {
    final key = GlobalKey();
    Widget label(String family, int replay) => page(RepaintBoundary(
        key: key,
        child: KineticText('WWWW',
            replayKey: replay,
            style: TextStyle(fontFamily: family, fontSize: 30),
            effects: const [Scramble(glyphs: 'Q')])));
    Future<int> inkOf(String family, int replay) async {
      await tester.pumpWidget(label(family, replay));
      await tester.pump(quick);
      final ink = (await shoot(tester, key)).ink;
      await tester.pumpAndSettle();
      return ink;
    }

    final standIn = await inkOf('LateToo', 0);
    await tester.runAsync(() => loadLeraw(as: 'LateToo'));
    await tester.pumpAndSettle();
    final late = await inkOf('LateToo', 1);
    expect(late, isNot(closeTo(standIn, standIn * 0.2)));
    await tester.pumpWidget(page(const SizedBox()));
    expect(late, closeTo(await inkOf('Leraw', 0), late * 0.02));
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

  testWidgets('all three line up with Text, whichever baseline a row asks for',
      (tester) async {
    for (final baseline in TextBaseline.values) {
      await tester.pumpWidget(page(Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: baseline,
        children: const [
          Text('Total', style: TextStyle(fontSize: 60)),
          Text('99'),
          KineticText('99', effects: [Rise()]),
          TextMorph('99'),
          TickerText('99'),
        ],
      )));
      await tester.pumpAndSettle();
      final want = tester.getRect(find.byType(Text).at(1));
      for (final type in [KineticText, TextMorph, TickerText]) {
        final got = tester.getRect(find.byType(type));
        expect(got.top, closeTo(want.top, 0.01), reason: '$type, $baseline');
      }
    }
  });

  testWidgets('all three are spoken as Text is', (tester) async {
    final handle = tester.ensureSemantics();
    Future<(String, TextDirection?, Size)> spoken(Widget child) async {
      await tester.pumpWidget(page(const SizedBox()));
      await tester.pumpWidget(page(SizedBox(width: 300, child: child)));
      final node = tester.getSemantics(find.byWidget(child));
      return (node.label, node.textDirection, node.rect.size);
    }

    const rtl = TextDirection.rtl;
    for (final (text, direction) in [('Pay now', null), ('لێرە', rtl)]) {
      final want = await spoken(Text(text, textDirection: direction));
      for (final child in [
        KineticText(text, effects: const [Rise()]),
        TextMorph(text),
        TextMorph(text, reduceMotion: true),
        TickerText(text),
      ]) {
        expect(await spoken(child), want, reason: '$child, "$text"');
      }
    }
    // A figure read out in words is read the way the words are.
    const words = 'دوازدە هەزار';
    for (final child in const [
      KineticText('12,000', semanticsLabel: words),
      TextMorph('12,000', semanticsLabel: words),
      TextMorph('12,000', semanticsLabel: words, reduceMotion: true),
      TickerText('12,000', semanticsLabel: words),
    ]) {
      final (label, direction, _) = await spoken(child);
      expect((label, direction), (words, rtl), reason: '$child');
    }
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('it takes the same hints from around it as Text', (tester) async {
    const text = 'several words in a narrow box';
    for (final (name, style, height) in [
      ('cut', const TextStyle(overflow: TextOverflow.ellipsis), null),
      (
        'tight',
        const TextStyle(height: 2),
        const TextHeightBehavior(
            applyHeightToFirstAscent: false, applyHeightToLastDescent: false),
      ),
    ]) {
      Widget box(Widget child) => page(SizedBox(
          width: 110,
          child: height == null
              ? child
              : DefaultTextHeightBehavior(
                  textHeightBehavior: height, child: child)));
      await tester.pumpWidget(box(Text(text, style: style)));
      final plain = tester.getSize(find.byType(Text));
      await tester.pumpWidget(box(KineticText(text, style: style)));
      expect(tester.getSize(find.byType(KineticText)), plain, reason: name);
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
    final canvas = CountingCanvas();
    for (final decor in frame.over) {
      decor(canvas, frame);
    }
    final drawn = canvas.paragraphs;
    expect(drawn.length, 4);
    expect(drawn[2].height, closeTo(drawn[0].height * 60 / 26, 1));
    s.dispose();
  });
}
