import 'dart:async';

import 'package:flutter/widgets.dart';

import '../avatar/motion/neura_gesture.dart';
import '../core/neura_event_bus.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_prefs_cache.dart';

/// Desk break buddy: after a long stretch with Neura open in the
/// foreground, her avatar stretches and she invites a one-minute break.
/// Off until turned on. Counts only foreground minutes; nothing is stored
/// except the on/off choice.
class NeuraBreakBuddy with WidgetsBindingObserver {
  NeuraBreakBuddy._();

  @visibleForTesting
  NeuraBreakBuddy.forTesting();

  static final NeuraBreakBuddy instance = NeuraBreakBuddy._();

  static const enabledKey = 'neura.break_buddy.enabled';
  static const interval = Duration(minutes: 50);
  static const snooze = Duration(minutes: 20);
  static const tick = Duration(minutes: 1);

  /// True while a break invitation is waiting for the user.
  final ValueNotifier<bool> due = ValueNotifier<bool>(false);

  Timer? _timer;
  Duration _active = Duration.zero;
  Duration _next = interval;
  bool _foreground = true;
  bool _observing = false;

  bool get enabled => NeuraPrefsCache.prefsOrNull?.getBool(enabledKey) ?? false;

  Future<void> setEnabled(bool value) async {
    await NeuraPrefsCache.prefs.setBool(enabledKey, value);
    value ? start() : stop();
  }

  /// Starts counting foreground time when turned on.
  void start() {
    if (!enabled || _timer != null) return;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _active = Duration.zero;
    _next = interval;
    _timer = Timer.periodic(tick, (_) => advance(tick));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    due.value = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  /// Counts [elapsed] foreground time and raises [due] when a break is due.
  @visibleForTesting
  void advance(Duration elapsed) {
    if (!_foreground || due.value || SafeBoot.instance.safeMode.value) return;
    _active += elapsed;
    if (_active >= _next) {
      due.value = true;
      NeuraEventBus.I
          .emit(NeuraGestureEvent(NeuraGesture.stretch, intensity: 0.6));
    }
  }

  /// The user took the break: start a fresh interval.
  void tookBreak() {
    _active = Duration.zero;
    _next = interval;
    due.value = false;
  }

  /// Ask again a little later.
  void later() {
    _next = _active + snooze;
    due.value = false;
  }
}
