// TextMorph: one exchange, however it is cut short, resized or restyled.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/hosts.dart';
import 'support/ink.dart';

const styles = <String, MorphStyle>{
  'sheen': MorphStyle.sheen(),
  'slide': MorphStyle.slide(),
  'roll': MorphStyle.roll(),
  'crossfade': MorphStyle.crossfade(),
  'fold': MorphStyle.fold(),
  'wipe': MorphStyle.wipe(),
};
const second = Duration(seconds: 1);

void main() {
  setUpAll(loadLeraw);

  testWidgets('an exchange sets off from the old value as it stood',
      (tester) async {
    final key = GlobalKey();
    Widget morph(String text, MorphStyle style, Alignment align,
            {TextStyle? ink}) =>
        page(RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 260,
            height: 90,
            child: Align(
              alignment: align,
              child: TextMorph(text,
                  morph: style, alignment: align, style: ink, duration: second),
            ),
          ),
        ));
    const large = TextStyle(color: Color(0xFFFF0000), fontSize: 40);
    for (final style in styles.values) {
      for (final align in [Alignment.centerLeft, Alignment.center]) {
        for (final (from, to, ink) in const [
          ('Autumn', 'Winter', null),
          ('12,000', '9,000', null),
          ('Saved', 'Failed', large), // a look of its own
          // The last letter opens up to join what comes after it, or closes.
          ('گەشت', 'گەشتەکان', null),
          ('کتێبخانە', 'کتێب', null),
          ('مەبلەغ', 'مەبلەغەکە', null), // as wide as it was
          ('هەولێر', 'هەولێر\nدهۆک', null), // only the first line shows
        ]) {
          await tester.pumpWidget(page(const SizedBox()));
          await tester.pumpWidget(morph(from, style, align));
          final before = await shoot(tester, key);
          await tester.pumpWidget(morph(to, style, align, ink: ink));
          final after = await shoot(tester, key);
          expect(before.movedTo(after), lessThan(before.ink * 0.05),
              reason: '$style: $from → $to');
        }
      }
    }
    await tester.pumpAndSettle();
  }, skip: !haveLeraw);

  test('it is the letters that change which are not shared', () {
    // Up to the letter beside the change where that opens up, that one too
    // where the two do not join.
    for (final (from, to, prefix, suffix) in [
      ('گەشت', 'گەشتەکان', 3, 0),
      ('مەبلەغ', 'مەبلەغەکە', 5, 0),
      ('پارە', 'پارەکەی', 4, 0),
      ('کراوە', 'بکراوە', 0, 4),
      ('کراوە', 'ناکراوە', 0, 5),
      ('سڵاو ١', 'سڵاو ٢', 4, 0),
      ('شي', 'شيء', 2, 0), // a hamza joins nothing
      // Right to left too, but written letter by letter: Hebrew and Thaana.
      ('ילד', 'ילדה', 3, 0),
      ('ילד', 'הילד', 0, 3),
      ('ބަސް', 'ބަސްތައް', 2, 0),
      ('Total 1', 'Total 2', 5, 0),
    ]) {
      final a = shape(from);
      final b = shape(to);
      final diff = MorphDiff.between(a, b);
      expect((diff.prefix, diff.suffix), (prefix, suffix),
          reason: '$from → $to');
      a.dispose();
      b.dispose();
    }
  }, skip: !haveLeraw);

  CustomPaint paintOf(WidgetTester tester) =>
      tester.widget<CustomPaint>(find.descendant(
          of: find.byType(TextMorph), matching: find.byType(CustomPaint)));
  double widthOf(WidgetTester tester) =>
      tester.getSize(find.byType(TextMorph)).width;

  group('cut short', () {
    final key = GlobalKey();
    Widget morph(String text, MorphStyle style, {AlignmentGeometry? align}) =>
        page(RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 260,
            height: 90,
            child: Align(
              alignment: align ?? Alignment.centerLeft,
              child: TextMorph(text,
                  morph: style, alignment: align, duration: second),
            ),
          ),
        ));

    for (final MapEntry(key: name, value: style) in styles.entries) {
      testWidgets('$name carries on from what is on the screen',
          (tester) async {
        for (final (from, to, next) in const [
          ('Autumn', 'Winter', 'Spring'),
          ('12,000', '12,500', '9,750'), // letters shared, then not
          ('Bookings', 'Book', 'Booking'), // and letters only ever leaving
        ]) {
          for (final at in [0.08, 0.3, 0.48, 0.65, 0.9]) {
            await tester.pumpWidget(page(const SizedBox()));
            await tester.pumpWidget(morph(from, style));
            await tester.pumpWidget(morph(to, style));
            await tester.pump();
            await tester.pump(second * at);
            final before = await shoot(tester, key);
            // No time passes: nothing may move, or lose the light on it.
            await tester.pumpWidget(morph(next, style));
            final after = await shoot(tester, key);
            expect(before.movedTo(after), lessThan(before.ink * 0.03),
                reason: '$from → $to at $at → $next');
            expect(after.darkness,
                closeTo(before.darkness, before.darkness * 0.03 + 5),
                reason: '$from → $to at $at → $next');
          }
        }
        await tester.pumpAndSettle();
        // And it lands exactly on the last value.
        final landed = await shoot(tester, key);
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(morph('Booking', style));
        expect((await shoot(tester, key)).worstAgainst(landed), 0);
      }, skip: !haveLeraw);
    }

    testWidgets('the box eases on from the width it has', (tester) async {
      for (final align in [Alignment.centerLeft, Alignment.center]) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester
            .pumpWidget(morph('Hi', const MorphStyle.slide(), align: align));
        await tester.pumpWidget(
            morph('A longer label', const MorphStyle.slide(), align: align));
        await tester.pump();
        await tester.pump(second * 0.1);
        final width = widthOf(tester);
        await tester
            .pumpWidget(morph('Bye', const MorphStyle.slide(), align: align));
        expect(widthOf(tester), closeTo(width, 0.01));
        await tester.pump(second * 0.02);
        expect(widthOf(tester), closeTo(width, width * 0.2));
        await tester.pumpAndSettle();
        expect(widthOf(tester), lessThan(width));
      }
    });

    testWidgets('and then cut into other units, it starts them afresh',
        (tester) async {
      Widget morph(String text, TextUnit unit) => page(TextMorph(text,
          unit: unit, morph: const MorphStyle.slide(), duration: second));
      for (final (before, after) in [
        (TextUnit.word, TextUnit.grapheme),
        (TextUnit.grapheme, TextUnit.word),
      ]) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(morph('Autumn sale', before));
        await tester.pumpWidget(morph('Winter sale', before));
        await tester.pump(second * 0.3);
        await tester.pumpWidget(morph('Spring sale', before));
        await tester.pump(second * 0.1);
        await tester.pumpWidget(morph('Spring sale', after));
        await tester.pump(second * 0.1);
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('on every frame, it keeps up and lets go', (tester) async {
      for (final style in styles.values) {
        for (var i = 0; i < 90; i++) {
          await tester.pumpWidget(morph('${i * 7919 % 1000} left', style),
              duration: const Duration(milliseconds: 16));
          expect(tester.takeException(), isNull, reason: '$style at $i');
        }
        await tester.pumpAndSettle();
        expect(
            find.bySemanticsLabel('${89 * 7919 % 1000} left'), findsOneWidget);
      }
    });
  });

  testWidgets('it shapes one text to mount, and one for each new value',
      (tester) async {
    Widget morph(String text) => page(TextMorph(text));
    final before = ShapedText.debugShapeCount;
    await tester.pumpWidget(morph('Autumn'));
    expect(ShapedText.debugShapeCount, before + 1);
    await tester.pumpWidget(morph('Winter'));
    await tester.pump();
    expect(ShapedText.debugShapeCount, before + 2);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(morph('Spring'));
    expect(ShapedText.debugShapeCount, before + 3);
    await tester.pumpAndSettle();
    await tester.pumpWidget(morph('Spring')); // a parent rebuild
    expect(ShapedText.debugShapeCount, before + 3);
  });

  testWidgets('an exchange is built once, not every frame', (tester) async {
    Widget morph(String text, {Color ink = const Color(0xFF000000)}) =>
        page(TextMorph(text, style: TextStyle(color: ink)));
    await tester.pumpWidget(morph('Autumn'));
    await tester.pumpWidget(morph('Winter!'));
    final painter = paintOf(tester).painter;
    final widths = <double>{};
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(paintOf(tester).painter, same(painter));
      widths.add(widthOf(tester));
    }
    expect(widths.length, greaterThan(8), reason: 'the box moved all the same');
    await tester.pumpWidget(morph('Winter!')); // a parent rebuild
    expect(paintOf(tester).painter, same(painter));
    // A new colour is painted, mid-flight, without shaping anything.
    final shaped = ShapedText.debugShapeCount;
    await tester.pumpWidget(morph('Winter!', ink: const Color(0xFFFF0000)));
    expect(paintOf(tester).painter, isNot(same(painter)));
    expect(ShapedText.debugShapeCount, shaped);
    await tester.pumpAndSettle();
  });

  testWidgets('it sits on the text baseline of its row', (tester) async {
    await tester.pumpWidget(page(const Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text('Total', style: TextStyle(fontSize: 60)),
        TextMorph('12,000'),
        Text('IQD'),
      ],
    )));
    // The same style on the same baseline: the same box.
    final unit = tester.getRect(find.text('IQD'));
    final value = tester.getRect(find.byType(TextMorph));
    expect(value.top, closeTo(unit.top, 0.5));
    expect(value.bottom, closeTo(unit.bottom, 0.5));
  });

  testWidgets(
      'it is one height, whatever the script and with or without motion',
      (tester) async {
    // A stand-in font of other proportions for the Kurdish.
    const style = TextStyle(
        fontFamily: 'FlutterTest', fontFamilyFallback: ['Leraw'], fontSize: 30);
    final heights = <double>{};
    for (final reduce in [false, true]) {
      for (final text in ['Sale', 'گەشت']) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester
            .pumpWidget(page(TextMorph(text, style: style), reduce: reduce));
        heights.add(tester.getSize(find.byType(TextMorph)).height);
      }
    }
    expect(heights, {30.0});
  }, skip: !haveLeraw);

  testWidgets('the box eases between two heights, and then stays',
      (tester) async {
    Widget morph(String text, double size) => page(
        TextMorph(text, style: TextStyle(fontSize: size), duration: second));
    double height() => tester.getSize(find.byType(TextMorph)).height;
    await tester.pumpWidget(morph('Big', 60));
    final big = height();
    await tester.pumpWidget(morph('small', 20));
    expect(height(), big);
    await tester.pump();
    await tester.pump(second * 0.1);
    final between = height();
    expect(between, lessThan(big));
    await tester.pumpAndSettle();
    final small = height();
    expect(small, lessThan(between));
    await tester.pumpWidget(morph('small', 20)); // a parent rebuild
    expect(height(), small);
  });

  testWidgets('a size animated from outside does not break up the word',
      (tester) async {
    Widget morph(String text, double size) => page(
        TextMorph(text, style: TextStyle(fontSize: size), duration: second));
    bool keeps() =>
        ((paintOf(tester).painter as dynamic).diff as MorphDiff).prefix > 0;
    await tester.pumpWidget(morph('Total 1', 20));
    await tester.pumpWidget(morph('Total 2', 20.4));
    for (var size = 21.0; size < 30; size++) {
      await tester.pumpWidget(morph('Total 2', size), duration: second * 0.05);
      expect(keeps(), isTrue, reason: 'at $size');
    }
    await tester.pumpAndSettle();
    await tester.pumpWidget(morph('Total 3', 20)); // at once, another size
    expect(keeps(), isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('nor does one in the span jump to its new size', (tester) async {
    final key = GlobalKey();
    Widget morph(String text, double size) => page(RepaintBoundary(
        key: key,
        child: SizedBox(
            width: 300,
            height: 100,
            child: Center(
                child: TextMorph.rich(
                    TextSpan(children: [
                      TextSpan(text: 'IQD ', style: TextStyle(fontSize: size)),
                      TextSpan(text: text),
                    ]),
                    duration: second)))));
    await tester.pumpWidget(morph('12,000', 20));
    final before = await shoot(tester, key);
    await tester.pumpWidget(morph('12,500', 40));
    expect(
        before.movedTo(await shoot(tester, key)), lessThan(before.ink * 0.05));
    await tester.pumpAndSettle();
  }, skip: !haveLeraw);

  testWidgets('all of it takes a tap, with and without motion', (tester) async {
    for (final reduce in [false, true]) {
      var taps = 0;
      await tester.pumpWidget(page(GestureDetector(
        onTap: () => taps++,
        child: SizedBox(
            width: 300,
            height: 60,
            child: TextMorph('Sale', reduceMotion: reduce)),
      )));
      final box = tester.getRect(find.byType(GestureDetector));
      await tester.tapAt(box.centerRight - const Offset(20, 0));
      expect(taps, 1, reason: 'reduced: $reduce');
    }
  });

  testWidgets('the old underline fades into the new', (tester) async {
    final key = GlobalKey();
    const underlined = TextStyle(
        color: Color(0xFF000000),
        decoration: TextDecoration.underline,
        decorationColor: Color(0xFFFF0000),
        decorationThickness: 2);
    Widget morph(String text) => page(RepaintBoundary(
        key: key,
        child: SizedBox(
            width: 300,
            height: 100,
            child: Align(
                alignment: Alignment.centerLeft,
                child: TextMorph(text, duration: second, style: underlined)))));
    Future<double> red() async => (await shoot(tester, key)).redWidth;
    await tester.pumpWidget(morph('Hi'));
    final short = await red();
    await tester.pumpWidget(morph('A longer label'));
    expect(await red(), closeTo(short, 1), reason: 'the new one is not there');
    for (var i = 0; i < 9; i++) {
      await tester.pump(second * 0.1);
      expect(await red(), greaterThanOrEqualTo(short - 1),
          reason: 'what both have never dims');
    }
    // Cut short, it goes on from what was there.
    await tester.pumpWidget(morph('Bye now'));
    final before = await shoot(tester, key);
    await tester.pumpWidget(morph('Hi'));
    expect(
        before.movedTo(await shoot(tester, key)), lessThan(before.ink * 0.05));
    await tester.pumpAndSettle();
    expect(await red(), closeTo(short, 1));
  }, skip: !haveLeraw);

  testWidgets('it sits in the same place with and without motion',
      (tester) async {
    final key = GlobalKey();
    for (final (text, width, align) in [
      ('گەشتەکانم لێرە', 40.0, null), // runs over, to the left
      ('Fresh harvest', 40.0, null), // and to the right
      ('Sale', 300.0, Alignment.center),
      ('Sale', 300.0, Alignment.bottomRight),
      ('گەشت', 300.0, null),
    ]) {
      final spans = <(double, double)>[];
      for (final reduce in [false, true]) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(page(
          RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 500,
              height: 60,
              child: Center(
                child: SizedBox(
                    width: width, child: TextMorph(text, alignment: align)),
              ),
            ),
          ),
          reduce: reduce,
        ));
        spans.add((await shoot(tester, key)).inkSpan);
      }
      expect(spans.last, spans.first, reason: '$text in $width');
    }
  }, skip: !haveLeraw);

  testWidgets('it reads the bold-text setting and the locale', (tester) async {
    ShapedText shown() => (paintOf(tester).painter as dynamic).to as ShapedText;
    await tester.pumpWidget(
        page(const TextMorph('Sale'), bold: true, locale: const Locale('ckb')));
    await tester.pump();
    expect(shown().painter.text!.style!.fontWeight, FontWeight.bold);
    expect(shown().painter.locale, const Locale('ckb'));
  });

  testWidgets('an intro starts from nothing on the very first frame',
      (tester) async {
    final key = GlobalKey();
    Widget morph({bool reduce = false}) => page(
        RepaintBoundary(
            key: key,
            child: const TextMorph('Welcome', intro: true, duration: second)),
        reduce: reduce);
    await tester.pumpWidget(morph());
    // The box opens from no width at all.
    expect(tester.getSize(find.byType(TextMorph)).width, 0);
    await tester.pump(second * 0.75);
    final part = (await shoot(tester, key)).ink;
    await tester.pumpAndSettle();
    final whole = (await shoot(tester, key)).ink;
    expect(part, inExclusiveRange(0, whole));
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pumpWidget(morph(reduce: true));
    expect((await shoot(tester, key)).ink, closeTo(whole, 2));
  });

  testWidgets('reduceMotion takes effect on a live label', (tester) async {
    Widget morph(String text, {required bool reduce}) =>
        page(TextMorph(text, reduceMotion: reduce, duration: second));
    await tester.pumpWidget(morph('Autumn', reduce: false));
    await tester.pumpWidget(morph('Winter', reduce: false));
    await tester.pump();
    await tester.pump(second * 0.3);
    await tester.pumpWidget(morph('Winter', reduce: true));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.text('Winter'), findsOneWidget);
    await tester.pumpWidget(morph('Spring', reduce: true));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(morph('Summer', reduce: false));
    await tester.pump(second * 0.3);
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpAndSettle();
  });

  test('a letter that has folded away, or has yet to unfold, is not seen', () {
    const fold = MorphStyle.fold();
    final gone = UnitPose();
    fold.exit(gone, 1, 20, true);
    expect(gone.opacity, 0);
    final coming = UnitPose();
    fold.enter(coming, 0, 20, true);
    expect(coming.opacity, 0);
    final half = UnitPose();
    fold.exit(half, 0.5, 20, true);
    expect(half.opacity, greaterThan(0.8));
  });
}
