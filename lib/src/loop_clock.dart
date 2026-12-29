import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// The clock every loop of one label reads, in seconds since it was first
/// started. It ticks with the display while something moves, and lets go of
/// the frame scheduler while nothing does: a shimmer resting between two
/// sweeps, or a cursor between two blinks, schedules no frames at all.
///
/// Time never stops for it. After a rest it reads what it would have read had
/// it ticked all along, so two labels started together stay together, and a
/// period lasts exactly as long as it says.
class LoopClock extends ChangeNotifier implements ValueListenable<double> {
  /// A stopped clock at zero. [nextChange] says, for a moment on this clock,
  /// when the picture painted at it next changes.
  LoopClock(TickerProvider vsync, this._nextChange) {
    _ticker = vsync.createTicker(_onTick);
  }

  final double Function(double time) _nextChange;
  late final Ticker _ticker;
  Timer? _alarm;

  /// The moment last painted.
  @override
  double get value => _value;
  double _value = 0;

  /// The clock's reading at the frame stamped [_since]; null until the first
  /// frame after a [start].
  double _base = 0;
  Duration? _since;

  /// The picture painted last is good until this moment.
  double _until = double.negativeInfinity;

  /// Started, and not stopped since — ticking or resting.
  bool get isRunning => _running;
  bool _running = false;

  /// Resting is worth a timer from about three frames on; a shorter pause is
  /// just ticked through, without painting.
  static const double _worthResting = 0.05;

  /// Run from where the clock last stopped.
  void start() {
    if (_running) return;
    _running = true;
    _base = _value;
    // Started while a frame is being built, it counts from that frame, like
    // any animation started there.
    final scheduler = SchedulerBinding.instance;
    final inFrame = scheduler.schedulerPhase != SchedulerPhase.idle &&
        scheduler.schedulerPhase != SchedulerPhase.postFrameCallbacks;
    _since = inFrame ? scheduler.currentFrameTimeStamp : null;
    _wake();
  }

  /// Hold the clock where it is.
  void stop() {
    _running = false;
    _alarm?.cancel();
    _alarm = null;
    _ticker.stop();
  }

  /// Something about what [nextChange] answers is different now: ask again.
  void refresh() {
    _until = double.negativeInfinity;
    if (_running) _wake();
  }

  void _wake() {
    _alarm?.cancel();
    _alarm = null;
    if (!_ticker.isActive) _ticker.start();
  }

  void _onTick(Duration _) {
    // The frame's own stamp, not the time since the ticker was started: a
    // ticker started again after a rest counts from zero.
    final stamp = SchedulerBinding.instance.currentFrameTimeStamp;
    final since = _since ??= stamp;
    final now = _base + (stamp - since).inMicroseconds / 1e6;
    if (now >= _until) {
      _value = now;
      final next = _nextChange(now);
      _until = next > now ? next : now; // also where next is not a number
      notifyListeners();
    }
    final rest = _until - now;
    if (rest < _worthResting) return;
    _ticker.stop();
    if (rest.isFinite) {
      _alarm = Timer(
        Duration(microseconds: (rest * 1e6 * timeDilation).ceil()),
        _wake,
      );
    }
  }

  @override
  void dispose() {
    _alarm?.cancel();
    _ticker.dispose();
    super.dispose();
  }
}
