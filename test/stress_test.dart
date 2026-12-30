// Whatever is done to them, in whatever order: hundreds of random changes to
// all three widgets at once, mid-flight. Nothing throws, and nothing is left
// behind. A failure names its seed and step, and plays out the same again.
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/ink.dart';

const _blue = Color(0xFF3366FF);
const _red = Color(0x88FF3300);

const _texts = [
  '',
  ' ',
  'a',
  'office fi ffl',
  'Pay 12,000 now',
  '9,999',
  '١٢٣٫٤',
  'پشتڕاستکراوەتەوە',
  'لا لَا سڵاو Hello',
  'supercalifragilisticexpialidocious and more',
  'two\nlines\n',
  '\u200F.',
  'On',
  'Off',
  '日本語テキスト',
];

/// Not for a label that may end in an ellipsis: without an emoji font, as in
/// a test, the engine itself can hang cutting emoji short.
const _anyText = [..._texts, '🙂👨‍👩‍👧 ok 🇮🇶'];

final _effects = <TextEffect>[
  const Rise(),
  const Rise(order: StaggerOrder.scatter, stagger: 0),
  const Glint(sheen: [_blue, _red]),
  const Prism(),
  const Blur(),
  const Typewriter(cursor: _blue),
  const Bounce(),
  const Squeeze(),
  const Outline(color: _blue, fill: false),
  Outline.rainbow(),
  const Wipe(origin: SweepOrigin.edges),
  const Flip(axis: Axis.vertical),
  const Tumble(),
  const Shimmer(rest: 0.85, period: Duration(milliseconds: 500)),
  const Spotlight(focus: _red),
  const Sparkle(color: _blue),
  const Float(),
  const Sway(),
  const Flicker(),
  const Glow(color: _blue, period: Duration(seconds: 1)),
  GradientInk.rainbow(flow: const Duration(seconds: 1)),
  const Tint(_blue),
  const Highlight(color: _red),
  const Underline(color: _blue),
];

const _morphs = [
  MorphStyle.sheen(sweepDirection: TextDirection.rtl),
  MorphStyle.slide(),
  MorphStyle.roll(),
  MorphStyle.crossfade(),
  MorphStyle.fold(),
  MorphStyle.wipe(),
];

class _Monkey {
  _Monkey(int seed) : _random = Random(seed);

  final Random _random;
  final KineticController _controller = KineticController();
  bool _reduce = false;
  bool _bold = false;
  bool _ticking = true;
  double _width = 300;
  int _replay = 0;
  TextDirection _direction = TextDirection.ltr;
  late Widget _label = _newLabel();
  late Widget _morph = _newMorph();
  late Widget _ticker = _newTicker();

  T _pick<T>(List<T> from) => from[_random.nextInt(from.length)];
  Duration _ms(int most) => Duration(milliseconds: 1 + _random.nextInt(most));
  bool? _maybe() => _pick([null, null, true, false]);
  List<TextEffect> _some() =>
      [for (var i = _random.nextInt(4); i > 0; i--) _pick(_effects)];

  TextStyle? _style() => _pick([
        null,
        const TextStyle(fontSize: 14),
        const TextStyle(fontSize: 31, color: _blue),
        TextStyle(color: Color(0xFF000000 + _random.nextInt(0xFFFFFF))),
        const TextStyle(
            decoration: TextDecoration.underline, backgroundColor: _red),
        TextStyle(foreground: Paint()..color = _red),
        const TextStyle(shadows: [Shadow(blurRadius: 3)], letterSpacing: 2),
      ]);

  Widget _newLabel() {
    final controller = _random.nextBool() ? _controller : null;
    if (_random.nextInt(3) == 0) {
      return KineticText.rich(
        [
          for (var i = 1 + _random.nextInt(3); i > 0; i--)
            TextRun(_pick(_texts), style: _style(), effects: _some()),
        ],
        effects: _some(),
        controller: controller,
        replayKey: _replay,
        overflow: _pick([null, TextOverflow.ellipsis]),
      );
    }
    return KineticText(
      _pick(_texts),
      key: _random.nextInt(6) == 0 ? ValueKey(_random.nextInt(3)) : null,
      style: _style(),
      effects: _some(),
      unit: _pick(TextUnit.values),
      textAlign: _pick(TextAlign.values),
      maxLines: _pick([null, 1, 2]),
      overflow: _pick(TextOverflow.values),
      softWrap: _maybe(),
      autoplay: _random.nextInt(5) > 0,
      duration: _ms(900),
      delay: _pick([Duration.zero, const Duration(milliseconds: 200)]),
      controller: controller,
      replayKey: _replay,
      reduceMotion: _maybe(),
      onEnd: _random.nextBool() ? () {} : null,
    );
  }

  Widget _newMorph() => TextMorph(
        _pick(_anyText),
        style: _style(),
        morph: _pick(_morphs),
        unit: _pick(TextUnit.values),
        keepShared: _random.nextBool(),
        duration: _ms(600),
        alignment: _pick([null, Alignment.center]),
        pinLineHeight: _random.nextBool(),
        intro: _random.nextBool(),
        reduceMotion: _maybe(),
      );

  Widget _newTicker() => TickerText(
        _pick(_anyText),
        style: _style(),
        anchor: _pick(TickerAnchor.values),
        direction: _pick(RollDirection.values),
        duration: _ms(700),
        stagger: _ms(60),
        reduceMotion: _maybe(),
      );

  void change() {
    switch (_random.nextInt(12)) {
      case 0 || 1 || 2:
        _label = _newLabel();
      case 3 || 4 || 5:
        _morph = _newMorph();
      case 6 || 7:
        _ticker = _newTicker();
      case 8:
        _reduce = !_reduce;
      case 9:
        _bold = !_bold;
      case 10:
        _width = 20.0 + _random.nextInt(500);
        _direction = _pick(TextDirection.values);
        _ticking = !_ticking;
      case 11:
        _replay++;
        _pick<void Function()>([
          () => _controller.play(),
          _controller.stop,
          _controller.finish,
          _controller.reset,
          () => _controller.reverse(),
        ])();
    }
  }

  Duration pause() => Duration(milliseconds: _pick([0, 8, 16, 90, 400, 3000]));

  Widget page() => MediaQuery(
        data: MediaQueryData(disableAnimations: _reduce, boldText: _bold),
        child: Directionality(
          textDirection: _direction,
          child: DefaultTextStyle(
            style: leraw,
            child: TickerMode(
              enabled: _ticking,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: _width,
                  child: SingleChildScrollView(
                    child: _random.nextInt(25) == 0
                        ? const SizedBox()
                        : Column(children: [
                            _label,
                            IntrinsicWidth(child: _morph),
                            _ticker,
                          ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

void main() {
  setUpAll(loadLeraw);

  for (final seed in [0, 1, 2, 3]) {
    testWidgets('random changes, seed $seed', (tester) async {
      final alive = Set<Object>.identity();
      void onEvent(ObjectEvent event) {
        final object = event.object;
        if (object is! TextPainter && object is! ui.Picture) return;
        if (event is ObjectCreated) alive.add(object);
        if (event is ObjectDisposed) alive.remove(object);
      }

      FlutterMemoryAllocations.instance.addListener(onEvent);
      final monkey = _Monkey(seed);
      for (var step = 0; step < 150; step++) {
        monkey.change();
        await tester.pumpWidget(monkey.page());
        await tester.pump(monkey.pause());
        await tester.pump(monkey.pause());
        expect(tester.takeException(), isNull, reason: 'step $step');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      FlutterMemoryAllocations.instance.removeListener(onEvent);
      expect(alive.whereType<TextPainter>(), isEmpty);
      expect(alive.whereType<ui.Picture>().length, lessThanOrEqualTo(1),
          reason: 'the empty page itself');
    });
  }
}
