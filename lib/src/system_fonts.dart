import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Tells a [State] that measures text itself when a font arrives after it did
/// (a downloaded font, a web font), as Flutter's own paragraphs are told.
/// Without it, text measured in the stand-in font would keep it for good.
mixin SystemFontsMixin<T extends StatefulWidget> on State<T> {
  bool _due = false;

  /// Whatever was measured is out of date. Called at the start of a frame.
  void systemFontsDidChange();

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_onChange);
  }

  void _onChange() {
    if (_due) return;
    _due = true;
    // The news can come at any moment, the middle of a build included.
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _due = false;
      if (mounted) systemFontsDidChange();
    });
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_onChange);
    super.dispose();
  }
}

/// How many times fonts have arrived since the first label was shown: for what
/// outlives any one widget, and was measured in the fonts there were.
abstract final class FontArrivals {
  /// The count so far.
  static int count = 0;
  static bool _counting = false;

  /// Count from now on, whatever is on the screen.
  static void keepCount() {
    if (_counting) return;
    _counting = true;
    PaintingBinding.instance.systemFonts.addListener(() => count++);
  }
}
