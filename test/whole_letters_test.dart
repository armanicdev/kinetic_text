// Every letter moves whole, and only what moves costs anything. Checked on
// real glyphs (Leraw, test/fonts): pixels, not boxes.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/ink.dart';

const latin = 'Fresh harvest, 12,000 kg';
const kurdish = 'پشتڕاستکراوەتەوە لێرە';

List<String> unitsOf(ShapedText s) =>
    [for (final u in s.units) s.text.substring(u.start, u.end)];

/// Draws its letters once more behind them, 30 px lower.
class _Echo extends TextEffect {
  const _Echo();

  @override
  void apply(TextFrame frame, UnitSlice slice) => frame.behind.add((canvas, f) {
        for (final u in slice.units) {
          f.pose(u).dy += 30;
        }
        paintGlyphsOf(canvas, f, slice.units);
        for (final u in slice.units) {
          f.pose(u).dy -= 30;
        }
      });
}

void main() {
  setUpAll(loadLeraw);

  group('a moving letter', () {
    // The engine crops a layer to the outlines of its glyphs, and hinting
    // draws past them: the top of every round letter used to be shaved off
    // while it moved.
    for (final text in [latin, kurdish]) {
      test('is the letter at rest, moved: "$text"', () async {
        final s = shape(text);
        for (final u in s.units) {
          final frame = posed(s, (i, pose) {
            if (i != u.index) {
              pose.opacity = 0;
            } else {
              pose
                ..dx = 2
                ..dy = 5;
            }
          });
          final moved = await render(s, (c) => paintGlyphs(c, frame));
          final rest = await render(s, (c) {
            c.translate(2, 5);
            s.paintUnits(c, [u.index]);
          });
          expect(moved.worstAgainst(rest), lessThanOrEqualTo(2),
              reason: '${u.index}: ${text.substring(u.start, u.end)}');
        }
        s.dispose();
      }, skip: !haveLeraw);
    }

    test('under a mask is as tall as without one', () async {
      final s = shape(latin);
      final frame = posed(s, (_, __) {})
        ..ink.add(const InkPass(
          units: null,
          color: Color(0xFFFFFFFF),
          blendMode: BlendMode.dstIn,
        ));
      final masked = await render(s, (c) => paintGlyphs(c, frame));
      final plain = await render(s, (c) => s.painter.paint(c, Offset.zero));
      expect(masked.worstAgainst(plain), lessThanOrEqualTo(1));
      s.dispose();
    }, skip: !haveLeraw);
  });

  group('what moves and what rests make the whole text', () {
    Future<void> check(ShapedText s, {String? reason}) async {
      final all = await render(s, (c) => s.painter.paint(c, Offset.zero));
      for (final u in s.units) {
        final alone = await render(s, (c) => s.paintUnits(c, [u.index]));
        final rest = await render(s, (c) {
          s.paintExcept(c, [for (final v in s.units) v.index == u.index]);
        });
        expect(rest.under(alone).worstAgainst(all), lessThanOrEqualTo(4),
            reason: '$reason, unit ${u.index} of ${s.units.length}');
      }
    }

    test('wherever an ellipsis cuts it', () async {
      // Cut after a space, the ellipsis used to belong to no letter: it was
      // gone while anything moved, and popped back in at the end.
      for (final unit in [TextUnit.grapheme, TextUnit.word]) {
        for (var width = 70.0; width < 270; width += 23) {
          final s = shape('A label far too long for it',
              unit: unit, maxWidth: width, maxLines: 1, ellipsis: '…');
          await check(s, reason: '$unit at $width');
          s.dispose();
        }
      }
      for (var width = 90.0; width < 200; width += 37) {
        final s = shape('پسووڵەکەت ئامادەیە لێرە پارەکەی بدە',
            maxWidth: width, maxLines: 2, ellipsis: '…');
        await check(s, reason: 'Kurdish at $width');
        s.dispose();
      }
    }, skip: !haveLeraw);

    test('when a long word is broken over several lines', () async {
      final s = shape('incomprehensibilities of it',
          unit: TextUnit.word, maxWidth: 110);
      expect(s.lines.length, greaterThan(2));
      expect(s.units.first.line, 0, reason: 'it starts on the first line');
      expect(s.lineRectsOf([0]).length, greaterThan(1),
          reason: 'a marker behind it has a piece on every line');
      await check(s);
      final whole = await render(s, (c) => s.paintUnits(c, [0]));
      final moved = await render(
        s,
        (c) => paintGlyphs(
            c,
            posed(s, (i, pose) {
              i == 0 ? pose.dy = 4 : pose.opacity = 0;
            })),
      );
      expect(moved.ink, closeTo(whole.ink, whole.ink * 0.02));
      s.dispose();
    }, skip: !haveLeraw);

    test('an index given twice is one letter, not two', () async {
      final s = shape('abc');
      final once = await render(s, (c) => s.paintUnits(c, [0]));
      final thrice = await render(s, (c) => s.paintUnits(c, [0, 0, 0]));
      expect(thrice.worstAgainst(once), 0);
      s.dispose();
    });
  });

  group('letters drawn one by one make the whole text', () {
    Future<void> check(ShapedText s) async {
      final reason = '"${s.text}", ${s.direction.name}, ${s.size}';
      final all = await render(s, (c) => s.painter.paint(c, Offset.zero));
      final each = await render(s, (c) {
        for (final u in s.units) {
          s.paintUnits(c, [u.index]);
        }
      });
      expect(all.movedTo(each), lessThan(all.ink * 0.02), reason: reason);
      for (final u in s.units) {
        final line = s.lineOf(u);
        expect(u.rect.left, greaterThan(line.left - 1), reason: reason);
        expect(u.rect.right, lessThan(line.right + 1), reason: reason);
      }
      s.dispose();
    }

    // The engine boxes the letters before a line break beside their ink when
    // they read right to left: they were cut in two as they moved.
    test('before a line break', () async {
      for (final text in [
        'بەڵێ\nنەخێر',
        'سڵاو هاوڕێ\n بەخێربێیت\n\nسوپاس\n',
        'Ali سڵاو\nنوێ',
        'سڵاو \nAli!\r\nنوێ',
        '(Ali)\nسڵاو\n',
        'سڵاو\u2028نوێ',
        'سڵاو\n',
      ]) {
        for (final direction in TextDirection.values) {
          await check(shape(text, direction: direction));
          await check(
              shape(text, direction: direction, align: TextAlign.center));
          await check(
              shape(text, direction: direction, maxLines: 1, ellipsis: '…'));
        }
      }
    }, skip: !haveLeraw);

    test('where a line wraps at a space in the middle of it', () async {
      // The end of a Latin line is in the middle, once Kurdish came before.
      const text = 'سڵاو Hello World نوێ';
      for (final align in [TextAlign.start, TextAlign.justify]) {
        final s = shape(text, maxWidth: 140, align: align);
        expect(s.lines.length, 2);
        await check(s);
        await check(shape(text, maxWidth: 140, align: align, maxLines: 1));
      }
    }, skip: !haveLeraw);

    test('on lines lower than the letters are', () async {
      for (final text in ['Åse j\nÅse j\nÅse j', 'ڕێژ\nڕێژ\nڕێژ']) {
        await check(shape(text, style: leraw.copyWith(height: 0.5)));
      }
      // As high as the largest letter in it, not as the first.
      const small = TextStyle(fontSize: 8);
      const large = TextStyle(fontSize: 40);
      await check(shape(
        '1 ÅÉQj\n2 ÅÉQj\n3 ÅÉQj',
        unit: TextUnit.line,
        span: TextSpan(style: leraw.copyWith(height: 0.5), children: const [
          TextSpan(text: '1 ', style: small),
          TextSpan(text: 'ÅÉQj\n', style: large),
          TextSpan(text: '2 ', style: small),
          TextSpan(text: 'ÅÉQj\n', style: large),
          TextSpan(text: '3 ', style: small),
          TextSpan(text: 'ÅÉQj', style: large),
        ]),
      ));
    }, skip: !haveLeraw);

    test('where a blank line is the last one shown', () async {
      for (final text in ['one and another\n\ntwo', 'بەڵێ پشتڕاستە\n\nنەخێر']) {
        await check(shape(text, maxLines: 2, ellipsis: '…'));
      }
    }, skip: !haveLeraw);

    // Whether the last word fits is a matter of the last digit then, and the
    // engine adds the letters up otherwise when only some of them have ink:
    // all jumped by half of the spacing, or a word to the next line.
    test('letter-spaced, in a box exactly as wide', () async {
      Future<void> snug(String text, double size, double spacing) async {
        final style = leraw.copyWith(fontSize: size, letterSpacing: spacing);
        final free = shape(text, style: style, align: TextAlign.center);
        final width = free.maxIntrinsicWidth;
        await check(free);
        await check(shape(text,
            style: style, align: TextAlign.center, maxWidth: width));
      }

      for (final size in [18.0, 20.0, 21.5, 26.0, 28.7]) {
        await snug('Fresh harvest', size, 1.7);
        await snug('one\nand another', size, 2.6);
      }
      for (final spacing in [3.0, 4.0, 5.0]) {
        await snug(
            'office wonderful LATE OPEN offer wonderful sale New LATE '
            'wonderful office 20%',
            39,
            spacing);
      }
    }, skip: !haveLeraw);
  });

  test('what comes after the last letter shown need not be an ellipsis',
      () async {
    // Cut at a line break, there is none (up to Flutter 3.50).
    for (final text in ['one two \nthree', 'one two\r\nthree']) {
      final s = shape(text, maxLines: 1, ellipsis: '…');
      final all = await render(s, (c) => s.painter.paint(c, Offset.zero));
      final (_, right) = all.inkSpan;
      expect(s.units.last.rect.right, closeTo(right - 40, 3), reason: text);
      expect(s.lines.single.right, closeTo(right - 40, 3), reason: text);
      s.dispose();
    }
  }, skip: !haveLeraw);

  test('a line reaches as far as its ellipsis', () {
    for (final direction in TextDirection.values) {
      final s = shape('A label far too long for it',
          direction: direction, maxWidth: 150, maxLines: 1, ellipsis: '…');
      final all = s.boundsOf([for (final u in s.units) u.index]);
      expect(s.lines.single.left, closeTo(all.left, 0.01));
      expect(s.lines.single.right, closeTo(all.right, 0.01));
      s.dispose();
    }
  }, skip: !haveLeraw);

  group('characters the font sets as one glyph', () {
    test('are one unit', () {
      // Split, each third of an `ffi` flew off on its own.
      final cases = {
        'office': ['o', 'ffi', 'c', 'e'],
        'fi fl': ['fi', 'fl'],
        'لا': ['لا'],
        'لاَ': ['لاَ'], // a mark on its last letter
        // One right beside another.
        'fifi': ['fi', 'fi'],
        'دلالات': ['د', 'لا', 'لا', 'ت'],
        // As wide as each other, and still two letters.
        'nun': ['n', 'u', 'n'],
        'بتن': ['ب', 'ت', 'ن'],
        '1200': ['1', '2', '0', '0'],
      };
      for (final MapEntry(key: text, value: want) in cases.entries) {
        final s = shape(text);
        expect(unitsOf(s), want);
        for (var i = 0; i < s.units.length; i++) {
          expect(s.units[i].index, i);
        }
        s.dispose();
      }
    }, skip: !haveLeraw);

    test('are one unit however tight the text is set', () {
      final free = shape('Big office');
      final tight = shape('Big office', maxWidth: free.width, maxLines: 1);
      expect(unitsOf(tight), unitsOf(free));
      final cut = shape('An office somewhere',
          maxWidth: 100, maxLines: 1, ellipsis: '…');
      expect(unitsOf(cut), ['A', 'n', 'o', 'ffi']);
      for (final s in [free, tight, cut]) {
        s.dispose();
      }
    }, skip: !haveLeraw);

    test('are one unit beside a letter set as two glyphs', () {
      // A letter with two marks gives up a pixel for each, as if to make up for
      // the one that the `fi` keeps.
      for (final marked in ['a\u0301\u0302', 't\u0323', 'u\u0308\u030C']) {
        final s = shape('fi${marked}b');
        expect(unitsOf(s), ['fi', marked, 'b']);
        s.dispose();
      }
    }, skip: !haveLeraw);

    test('are one unit across a change of colour, and apart when told', () {
      const red = TextStyle(color: Color(0xFFFF0000));
      final across = shape(
        'office',
        span: const TextSpan(style: leraw, children: [
          TextSpan(text: 'of'),
          TextSpan(text: 'fice', style: red),
        ]),
      );
      expect(unitsOf(across), ['o', 'ffi', 'c', 'e']);
      across.dispose();
      final apart = shape(
        'office',
        style: leraw.copyWith(fontFeatures: const [
          FontFeature.disable('liga'),
        ]),
      );
      expect(unitsOf(apart).length, 6);
      apart.dispose();
    }, skip: !haveLeraw);
  });

  group('a direction mark', () {
    // What keeps a Kurdish name in one piece in an English sentence.
    test('is no part of the letter it is written beside', () {
      final plain = shape('سڵاو');
      final s = shape('Hi \u2068سڵاو\u2069!');
      expect(s.units.length, 7);
      for (var i = 0; i < 4; i++) {
        expect(s.units[i + 2].width, closeTo(plain.units[i].width, 0.5),
            reason: 'letter $i');
      }
      plain.dispose();
      s.dispose();
      const other = 'سڵاو \u2068Ali\u2069';
      final t = shape(other);
      expect([for (final u in t.units.skip(4)) other.substring(u.start, u.end)],
          ['A', 'l', 'i']);
      t.dispose();
    });

    // As spaced as Material has its body text: a mark is spaced like a letter
    // then, and has a box of its own.
    final spaced = leraw.copyWith(letterSpacing: 0.25);

    test('is no letter', () {
      for (final style in [leraw, spaced]) {
        final s = shape('Hi \u2068سڵاو\u2069!', style: style);
        expect(unitsOf(s), ['H', 'i', 'س', 'ڵ', 'ا', 'و', '!']);
        s.dispose();
      }
    }, skip: !haveLeraw);

    test('does not stretch a word to where it stands', () {
      for (final style in [leraw, spaced]) {
        final john = shape('John', style: style, unit: TextUnit.word);
        for (final open in ['', '\u2066', '\u2068']) {
          final s = shape('بەخێربێیت ${open}John Smith\u2069 بۆ ئێرە',
              style: style, unit: TextUnit.word);
          expect(s.units[1].width, closeTo(john.width, 0.5));
          s.dispose();
        }
        john.dispose();
      }
    }, skip: !haveLeraw);

    test('before the line break a text is cut at is no ellipsis', () {
      for (final (text, bare) in const [
        ('one two\u200E \nthree', 'one two \nthree'),
        ('سڵاو هاوڕێ\u200F\nنوێ', 'سڵاو هاوڕێ\nنوێ'),
        ('سڵاو \u2068Ali\u2069\nنوێ', 'سڵاو Ali\nنوێ'),
      ]) {
        for (final style in [leraw, spaced]) {
          final s = shape(text, style: style, maxLines: 1, ellipsis: '…');
          final t = shape(bare, style: style, maxLines: 1, ellipsis: '…');
          expect(s.units.last.width, closeTo(t.units.last.width, 0.6));
          s.dispose();
          t.dispose();
        }
      }
    }, skip: !haveLeraw);

    test('left at the end of a line does not have the word begin there', () {
      const text = 'سڵاو\t\u202BAli';
      final wide = shape(text, unit: TextUnit.word);
      for (var width = wide.width; width > wide.width / 2; width -= 3) {
        final s = shape(text, unit: TextUnit.word, maxWidth: width);
        expect(s.lineRectsOf([1]).length, 1);
        expect(s.units[1].line, s.lines.length - 1, reason: 'at $width');
        expect(s.units[1].direction, TextDirection.ltr);
        s.dispose();
      }
      wide.dispose();
    }, skip: !haveLeraw);

    test('has no letter turn about the middle of the word', () async {
      const text = '\u2068سڵاو\u2069';
      final s = ShapedText.shape(
        span: const TextSpan(text: text, style: leraw),
        text: text,
        direction: TextDirection.ltr,
      );
      final half = await render(
        s,
        (c) => paintGlyphs(
            c,
            posed(s, (i, pose) {
              i == 0 ? pose.scale = 0.5 : pose.opacity = 0;
            })),
      );
      final (left, right) = half.inkSpan;
      expect((left + right) / 2 - 40, greaterThan(s.width * 0.65),
          reason: 'the first letter is the last four tenths of it');
      s.dispose();
    }, skip: !haveLeraw);
  });

  test('every line is a unit, a short right-to-left one too', () {
    // The middle of a short line was taken for a place on the line below.
    for (final text in ['بەڵێ\nلا\nنەخێر', 'ئا\nبێ\nجێ', 'a\n\nb', 'ا\nب\n']) {
      final s = shape(text, unit: TextUnit.line);
      expect(unitsOf(s), text.split('\n').where((line) => line.isNotEmpty));
      s.dispose();
    }
    const long = 'لێرە بەڵام هەموو ڕۆژێک سڵاو لە ئێوە';
    final s = shape(long, unit: TextUnit.line, maxWidth: 110);
    expect(s.lines.length, greaterThan(2));
    expect(unitsOf(s).join(' '), long);
    s.dispose();
  }, skip: !haveLeraw);

  test('a decor painter draws the letters where it puts them', () async {
    final s = shape('abc');
    final all = UnitSlice([for (final u in s.units) u.index]);
    final frame = composeFrame(
      shaped: s,
      effects: [(const _Echo(), all)],
      progress: 1,
      time: 0,
      reduced: false,
      poses: List.generate(3, (_) => UnitPose()),
    );
    final twice = await render(s, (c) => paintFrame(c, frame));
    final once = await render(s, (c) => s.painter.paint(c, Offset.zero));
    expect(twice.ink, closeTo(once.ink * 2, once.ink * 0.05));
    s.dispose();
  });

  test('an underline is no part of the letters, whichever span has it',
      () async {
    const underlined = TextStyle(
        decoration: TextDecoration.underline,
        decorationColor: Color(0xFFFF0000));
    for (final span in [
      TextSpan(text: 'Pay now', style: leraw.merge(underlined)),
      TextSpan(
          style: leraw.merge(underlined),
          children: const [TextSpan(text: 'Pay '), TextSpan(text: 'now')]),
    ]) {
      final s = shape('Pay now', span: span);
      final whole = await render(s, (c) => s.painter.paint(c, Offset.zero));
      final lifted = await render(
          s, (c) => paintGlyphs(c, posed(s, (_, pose) => pose.dy = -4)));
      expect(lifted.redWidth, whole.redWidth);
      final letter = await render(s, (c) => s.paintUnits(c, [0]));
      expect(letter.redWidth, 0);
      s.dispose();
    }
  }, skip: !haveLeraw);

  test('letters that fade as one show no seam where they join', () async {
    // Each in a layer of its own, the overlap of every join showed through as
    // a darker tick.
    final s = shape(kurdish);
    final rest = await render(s, (c) => s.painter.paint(c, Offset.zero));
    final faded = await render(
        s, (c) => paintGlyphs(c, posed(s, (_, pose) => pose.opacity = 0.5)));
    expect(faded.worstAgainst(rest.faded(0.5)), lessThanOrEqualTo(3));
    s.dispose();
  }, skip: !haveLeraw);

  group('a frame', () {
    CountingCanvas painted(ShapedText s, TextFrame frame) {
      final canvas = CountingCanvas();
      paintFrame(canvas, frame);
      return canvas;
    }

    test('costs each moving letter the same, however long the text', () {
      for (final repeat in [1, 8]) {
        final s = shape(List.filled(repeat, 'Moving').join(' '));
        final n = s.units.length;
        var k = 0;
        final canvas = painted(s, posed(s, (_, pose) => pose.dy = 1.0 + ++k));
        expect(canvas.count(#saveLayer), n, reason: 'a layer a letter');
        expect(canvas.count(#drawPicture), n, reason: 'one recording a letter');
        expect(canvas.count(#drawParagraph), 0,
            reason: 'no letter walks the whole paragraph');
        s.dispose();
      }
    });

    test('gives letters that move as one a single layer a line', () {
      final s = shape('one two three four five six', maxWidth: 120);
      final lines = s.lines.length;
      expect(lines, greaterThan(1));
      final canvas = painted(
          s,
          posed(
              s,
              (_, pose) => pose
                ..dy = 6
                ..opacity = 0.4));
      expect(canvas.count(#saveLayer), lines);
      s.dispose();
    });

    test('at rest, or so near it that no eye can tell, is one plain paint', () {
      final s = shape(latin);
      for (final off in [0.0, 0.004]) {
        final canvas = painted(s, posed(s, (_, pose) => pose.dy = off));
        expect(canvas.count(#drawParagraph), 1);
        expect(canvas.count(#saveLayer), 0);
      }
      s.dispose();
    });

    test('with every letter on its way opens no layer for the text at rest',
        () {
      final s = shape('abc');
      final frame = posed(s, (_, pose) => pose.opacity = 0)
        ..ink.add(const InkPass(units: null, color: Color(0xFFFF0000)));
      expect(painted(s, frame).count(#saveLayer), 0);
      s.dispose();
    });

    test('sorts overlapping passes into the order they were given', () async {
      // Red over all, then green over two letters, one of them named twice:
      // green wins there and nowhere else.
      final s = shape('nnnn');
      final frame = posed(s, (_, __) {})
        ..ink.add(const InkPass(units: null, color: Color(0xFFFF0000)))
        ..ink.add(const InkPass(units: [1, 2, 1], color: Color(0xFF00FF00)))
        ..ink.add(const InkPass(units: [2], color: Color(0xFF0000FF)));
      final px = await render(s, (c) => paintGlyphs(c, frame));
      List<int> strongest(int unit) {
        final x = ((40 + s.units[unit].rect.center.dx) * 2).round();
        var best = [0, 0, 0, 0];
        for (var y = 0; y < px.height; y++) {
          for (var dx = -14; dx <= 14; dx++) {
            final at = (y * px.width + x + dx) * 4;
            if (px.bytes[at + 3] > best[3]) {
              best = px.bytes.sublist(at, at + 4);
            }
          }
        }
        return [for (final c in best.take(3)) c > 128 ? 1 : 0];
      }

      expect([
        for (var i = 0; i < 4; i++) strongest(i)
      ], [
        [1, 0, 0],
        [0, 1, 0],
        [0, 0, 1],
        [1, 0, 0],
      ]);
      s.dispose();
    }, skip: !haveLeraw);
  });
}
