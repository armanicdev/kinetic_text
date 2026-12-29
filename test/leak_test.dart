// Shaped text owns native paragraphs and recordings. Whatever happens to a
// label, all of them are freed with it.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_text/kinetic_text.dart';

import 'support/hosts.dart';

void main() {
  /// The painters and pictures [body] leaves behind once the page is empty.
  Future<Map<Type, int>> left(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pump(const Duration(seconds: 1));
    final alive = Set<Object>.identity();
    void onEvent(ObjectEvent event) {
      if (event.object is! TextPainter && event.object is! ui.Picture) return;
      if (event is ObjectCreated) alive.add(event.object);
      if (event is ObjectDisposed) alive.remove(event.object);
    }

    FlutterMemoryAllocations.instance.addListener(onEvent);
    await body();
    await tester.pumpWidget(page(const SizedBox()));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    FlutterMemoryAllocations.instance.removeListener(onEvent);
    final counts = <Type, int>{};
    for (final o in alive) {
      counts.update(o is TextPainter ? TextPainter : ui.Picture, (n) => n + 1,
          ifAbsent: () => 1);
    }
    // The empty page itself.
    counts.removeWhere((type, n) => type == ui.Picture && n <= 1);
    return counts;
  }

  const ink = Color(0xFF3366FF);

  testWidgets('labels let go of everything', (tester) async {
    expect(
        await left(tester, () async {
          for (var i = 0; i < 6; i++) {
            await tester.pumpWidget(page(SizedBox(
              width: 200.0 - i * 20,
              child: IntrinsicHeight(
                child: KineticText.rich(
                  const [
                    TextRun('Pay ', effects: [Outline(color: ink)]),
                    TextRun('12,000 now',
                        style: TextStyle(decoration: TextDecoration.underline),
                        effects: [Outline(width: 3), Glow()]),
                  ],
                  style: TextStyle(fontSize: i.isEven ? 20 : 24),
                  effects: const [Rise(), Shimmer(), Spotlight(focus: ink)],
                  replayKey: i,
                ),
              ),
            )));
            await tester.pump(const Duration(milliseconds: 90));
            await tester.pump(const Duration(milliseconds: 90));
          }
        }),
        isEmpty);
  });

  testWidgets('outlines in ever new colours do not pile up', (tester) async {
    var most = 0;
    var painters = 0;
    void onEvent(ObjectEvent event) {
      if (event.object is! ui.Picture) return;
      if (event is ObjectCreated) painters++;
      if (event is ObjectDisposed) painters--;
      if (painters > most) most = painters;
    }

    FlutterMemoryAllocations.instance.addListener(onEvent);
    for (var i = 0; i < 120; i++) {
      await tester.pumpWidget(page(KineticText('abc',
          autoplay: false,
          effects: [Outline(color: Color(0xFF000000 + i), fill: false)])));
    }
    FlutterMemoryAllocations.instance.removeListener(onEvent);
    expect(most, lessThan(24));
    await tester.pumpWidget(page(const SizedBox()));
  });

  testWidgets('morphs let go of every value, cut short or not', (tester) async {
    expect(
        await left(tester, () async {
          for (final style in const [
            MorphStyle.sheen(),
            MorphStyle.roll(),
            MorphStyle.wipe(),
          ]) {
            for (var i = 0; i < 24; i++) {
              await tester.pumpWidget(
                  page(TextMorph('${i * 37} of ${i * 91}', morph: style)));
              await tester.pump(Duration(milliseconds: 20 + i * 17 % 90));
              if (i % 9 == 8) await tester.pumpAndSettle();
            }
          }
        }),
        isEmpty);
  });

  testWidgets('tickers let go of every glyph', (tester) async {
    expect(
        await left(tester, () async {
          for (var i = 0; i < 12; i++) {
            await tester.pumpWidget(page(TickerText('${i * 997}',
                style: TextStyle(fontSize: 20 + i % 3 * 4.0))));
            await tester.pump(const Duration(milliseconds: 60));
          }
        }),
        isEmpty);
  });
}
