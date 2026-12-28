import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/neura_companion_presence.dart';
import '../startup/neura_prefs_cache.dart';

enum CompanionPerformanceMode { balanced, automatic, economy }

/// Content-free frame samples only. Never measures or guesses device RAM.
class CompanionPerformance extends ChangeNotifier {
  CompanionPerformance._();
  static final instance = CompanionPerformance._();
  static const storageKey = 'neura.companion_tools.performance.v1';
  var _mode = CompanionPerformanceMode.balanced;
  bool _started = false, _framePressure = false;
  final _slowFrames = <bool>[];
  CompanionPerformanceMode get mode => _mode;
  bool get reduceEffects =>
      _mode == CompanionPerformanceMode.economy ||
      (_mode == CompanionPerformanceMode.automatic &&
          (_framePressure ||
              NeuraCompanionPresence.instance.state.value.phase ==
                  NeuraPresencePhase.thinking ||
              NeuraCompanionPresence.instance.state.value.phase ==
                  NeuraPresencePhase.listening));
  String get reason => _mode == CompanionPerformanceMode.economy
      ? 'Economy: decorative animation is paused.'
      : reduceEffects
          ? 'Automatic: keeping animation still during busy work or slow frames.'
          : 'Normal animation. Model memory admission limits stay in force.';

  void start() {
    if (_started) return;
    _started = true;
    final saved = NeuraPrefsCache.prefsOrNull?.getString(storageKey);
    _mode = CompanionPerformanceMode.values.firstWhere((m) => m.name == saved,
        orElse: () => CompanionPerformanceMode.balanced);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    NeuraCompanionPresence.instance.state.addListener(notifyListeners);
  }

  Future<void> select(CompanionPerformanceMode mode) async {
    final prefs = NeuraPrefsCache.prefs;
    if (!await prefs.setString(storageKey, mode.name)) {
      throw StateError('Performance choice was not saved.');
    }
    _mode = mode;
    _slowFrames.clear();
    _framePressure = false;
    notifyListeners();
  }

  void _timings(List<FrameTiming> timings) {
    if (_mode != CompanionPerformanceMode.automatic) return;
    for (final frame in timings) {
      recordFrame(frame.totalSpan);
    }
  }

  @visibleForTesting
  void recordFrame(Duration duration) {
    if (_mode != CompanionPerformanceMode.automatic) return;
    _slowFrames.add(duration > const Duration(milliseconds: 32));
    if (_slowFrames.length > 30) _slowFrames.removeAt(0);
    if (_slowFrames.length < 10) return;
    final slow = _slowFrames.where((v) => v).length;
    final next = _framePressure ? slow > 2 : slow >= 8;
    if (next == _framePressure) return;
    _framePressure = next;
    notifyListeners();
  }

  void resetAfterDataWipe() {
    _mode = CompanionPerformanceMode.balanced;
    _slowFrames.clear();
    _framePressure = false;
    notifyListeners();
  }
}
