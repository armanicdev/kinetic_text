// A page to put labels on, and ways to look at them.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ink.dart';

Widget page(
  Widget child, {
  bool reduce = false,
  bool bold = false,
  Locale? locale,
  TextStyle style = leraw,
}) {
  Widget body = DefaultTextStyle(style: style, child: Center(child: child));
  if (locale != null) {
    body = Localizations(
      locale: locale,
      delegates: const [DefaultWidgetsLocalizations.delegate],
      child: body,
    );
  }
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduce, boldText: bold),
    child: Directionality(textDirection: TextDirection.ltr, child: body),
  );
}

/// Rebuilds itself when told to, as a screen does from a callback.
class Rebuilder extends StatefulWidget {
  const Rebuilder(this.builder, {super.key});
  final Widget Function(VoidCallback rebuild) builder;

  @override
  State<Rebuilder> createState() => _RebuilderState();
}

class _RebuilderState extends State<Rebuilder> {
  @override
  Widget build(BuildContext context) => widget.builder(() => setState(() {}));
}

/// The pixels of the [RepaintBoundary] under [key], two to a logical one.
Future<Pixels> shoot(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final shot = Pixels(image.width, image.height, data!.buffer.asUint8List());
    image.dispose();
    return shot;
  }))!;
}
