// TickerText: the same turn at every frame rate, and nothing lost when it is
// restyled on the way.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/hosts.dart';
import 'support/ink.dart';

class _On extends Fake implements PaintingContext {
  _On(this.canvas);
  @override
  final Canvas canvas;
}

/// Remembers how wide each glyph drawn is, where it is and how opaque.
class _Glyphs extends CountingCanvas {
  final List<(double width, double x, double alpha)> drawn = [];
  final List<double> _alphas = [1];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.positionalArguments;
    switch (invocation.memberName) {
      case #saveLayer:
        _alphas.add((args[1] as Paint).color.a);
      case #restore:
        _alphas.removeLast();
      case #drawParagraph:
        final width = (args[0] as ui.Paragraph).maxIntrinsicWidth;
        drawn.add((width, (args[1] as Offset).dx, _alphas.last));
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  setUpAll(loadLeraw);
  final key = GlobalKey();
  Widget ticker(
    String text, {
    Color ink = const Color(0xFF000000),
    Duration stagger = const Duration(milliseconds: 24),
    TickerAnchor anchor = TickerAnchor.right,
    bool? reduce,
    bool bold = false,
  }) =>
      page(
        RepaintBoundary(
          key: key,
          child: TickerText(text,
              style: TextStyle(color: ink),
              stagger: stagger,
              anchor: anchor,
              reduceMotion: reduce),
        ),
        bold: bold,
      );
  double widthOf(WidgetTester tester) =>
      tester.getSize(find.byType(TickerText)).width;

  testWidgets('a turn is where it should be, at any frame rate',
      (tester) async {
    Future<Pixels> after(int frames, String to) async {
      await tester.pumpWidget(page(const SizedBox()));
      await tester.pumpWidget(ticker('1,240'));
      await tester.pumpWidget(ticker(to));
      const run = Duration(milliseconds: 240);
      for (var i = 1; i <= frames; i++) {
        await tester.pump(run * (i / frames) - run * ((i - 1) / frames));
      }
      final shot = await shoot(tester, key);
      await tester.pumpAndSettle();
      return shot;
    }

    for (final to in ['1,875', '9,031']) {
      final smooth = await after(240, to);
      for (final frames in [1, 3, 14, 29]) {
        expect((await after(frames, to)).worstAgainst(smooth),
            lessThanOrEqualTo(12),
            reason: '$to in $frames frames');
      }
    }
  }, skip: !haveLeraw);

  testWidgets('five steps either way, a digit turns the way the figure does',
      (tester) async {
    double widthOf(int digit) {
      final s = shape('$digit');
      final width = s.maxIntrinsicWidth;
      s.dispose();
      return width;
    }

    for (final (from, to, passed) in [
      ('2', '7', [2, 3, 4, 5, 6, 7]),
      ('7', '2', [7, 6, 5, 4, 3, 2]),
      ('12', '7', [2, 1, 0, 9, 8, 7]), // down from twelve
    ]) {
      await tester.pumpWidget(page(const SizedBox()));
      await tester.pumpWidget(ticker(from));
      await tester.pumpWidget(ticker(to));
      final seen = <double>{};
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        final canvas = CountingCanvas();
        tester
            .renderObject(find.byType(TickerText))
            .paint(_On(canvas), Offset.zero);
        seen.addAll([for (final p in canvas.paragraphs) p.maxIntrinsicWidth]);
      }
      if (from == '12') seen.remove(widthOf(1)); // the ten that fades out
      final want = {
        for (final d in passed)
          if (from != '12' || d != 1) widthOf(d),
      };
      expect(seen, want, reason: '$from to $to');
      await tester.pumpAndSettle();
    }
  }, skip: !haveLeraw);

  testWidgets('a turn sets off from the old text as it stood', (tester) async {
    for (final anchor in TickerAnchor.values) {
      for (final (from, to) in [
        ('120', '875'),
        (r'$99', r'$100'), // the sign makes way for a digit
        (r'$100', r'$99'),
        ('9.9', '10.0'), // wide for narrow, in the middle
        ('Mon', 'Tue'),
        ('Win', 'ill'),
      ]) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(ticker(from, anchor: anchor));
        final before = await shoot(tester, key);
        await tester.pumpWidget(ticker(to, anchor: anchor));
        await tester.pump(); // under way, and no time has passed
        final after = await shoot(tester, key);
        expect(before.movedTo(after), lessThan(before.ink * 0.03),
            reason: '$from to $to, from the ${anchor.name}');
        await tester.pumpAndSettle();
        final landed = await shoot(tester, key);
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(ticker(to, anchor: anchor));
        expect((await shoot(tester, key)).worstAgainst(landed), 0);
      }
    }
  }, skip: !haveLeraw);

  testWidgets('what it drops fades out where it stands', (tester) async {
    // One that had only begun to fade in is gone before those beyond it, and
    // they used to close up on it.
    for (final (from, to, then) in [
      ('99%', 'N/A', '5'),
      ('1,250', 'Free', '9'),
    ]) {
      for (final anchor in TickerAnchor.values) {
        await tester.pumpWidget(page(const SizedBox()));
        await tester.pumpWidget(ticker(from, anchor: anchor));
        await tester.pumpWidget(ticker(to, anchor: anchor));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pumpWidget(ticker(then, anchor: anchor));
        List<(double, double, double)>? last;
        for (var ms = 0; ms < 200; ms += 4) {
          final canvas = _Glyphs();
          tester
              .renderObject(find.byType(TickerText))
              .paint(_On(canvas), Offset.zero);
          final drawn = canvas.drawn;
          for (var i = 0; i < drawn.length; i++) {
            if (last?.length != drawn.length) break;
            final (width, x, alpha) = drawn[i];
            if (width != last![i].$1 || alpha < 0.3) continue;
            expect(x, closeTo(last[i].$2, 4),
                reason: '$from, $to, $then from the ${anchor.name}: a glyph '
                    'still there, within 4 ms, at $ms ms');
          }
          last = drawn;
          await tester.pump(const Duration(milliseconds: 4));
        }
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('its width eases in an IntrinsicWidth too', (tester) async {
    Widget wrapped(String text) =>
        page(IntrinsicWidth(child: TickerText(text)));
    await tester.pumpWidget(wrapped('1'));
    final narrow = widthOf(tester);
    await tester.pumpWidget(wrapped('1,000,000'));
    await tester.pump();
    final widths = <double>[widthOf(tester)];
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      widths.add(widthOf(tester));
    }
    expect(widths.first, closeTo(narrow, 1));
    expect(widths.toSet().length, 21, reason: 'wider with every frame');
    await tester.pumpAndSettle();
  });

  testWidgets('a new line height is laid out, though no wider', (tester) async {
    Widget figure(String text, double height) => page(Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text('IQD', style: TextStyle(height: height)),
            TickerText(text, style: TextStyle(height: height)),
          ],
        ));
    for (final text in ['120', '']) {
      for (final height in [1.0, 2.0, 1.5]) {
        await tester.pumpWidget(figure(text, height));
        final want = tester.getRect(find.text('IQD'));
        final got = tester.getRect(find.byType(TickerText));
        expect((got.top, got.height), (want.top, want.height),
            reason: '"$text" at $height');
      }
    }
  });

  testWidgets('a new colour does not disturb a turn', (tester) async {
    Future<Pixels> run({required bool recolour}) async {
      await tester.pumpWidget(page(const SizedBox()));
      await tester.pumpWidget(ticker('9'));
      await tester.pumpWidget(ticker('1,000,000'));
      for (var i = 1; i <= 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final width = widthOf(tester);
        if (!recolour) continue;
        await tester.pumpWidget(
            ticker('1,000,000', ink: Color(0xFF000000 + (i < 8 ? i : 0))));
        expect(widthOf(tester), width);
      }
      final shot = await shoot(tester, key);
      await tester.pumpAndSettle();
      return shot;
    }

    final plain = await run(recolour: false);
    expect((await run(recolour: true)).worstAgainst(plain), 0);
  });

  testWidgets('a label that has turned a thousand times is as it was new',
      (tester) async {
    await tester.pumpWidget(ticker('Off', anchor: TickerAnchor.left));
    final fresh = await shoot(tester, key);
    for (var i = 0; i < 1000; i++) {
      await tester.pumpWidget(
          ticker(i.isEven ? 'On' : 'Off', anchor: TickerAnchor.left),
          duration: const Duration(milliseconds: 40));
    }
    await tester.pumpAndSettle();
    expect((await shoot(tester, key)).worstAgainst(fresh), 0);
  });

  testWidgets('it reads the bold-text setting', (tester) async {
    // The test font has one weight; bold is synthesised, and is heavier.
    await tester.pumpWidget(ticker('888'));
    final regular = (await shoot(tester, key)).ink;
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pumpWidget(ticker('888', bold: true));
    expect((await shoot(tester, key)).ink, greaterThan(regular * 1.05));
  }, skip: !haveLeraw);

  testWidgets('reduceMotion takes effect on a live figure', (tester) async {
    await tester.pumpWidget(ticker('100'));
    await tester.pumpWidget(ticker('999'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(ticker('999', reduce: true));
    expect(tester.binding.transientCallbackCount, 0);
    final still = await shoot(tester, key);
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pumpWidget(ticker('999'));
    expect((await shoot(tester, key)).worstAgainst(still), 0);
  });

  testWidgets('from nothing to something and back', (tester) async {
    for (final text in ['', '7', '', '12', 'x', '٤٢', '']) {
      await tester.pumpWidget(ticker(text));
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull, reason: '"$text"');
    }
    await tester.pumpAndSettle();
    expect(widthOf(tester), 0);
  });
}
