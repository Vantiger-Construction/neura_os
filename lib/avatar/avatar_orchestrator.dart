import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/neura_event_bus.dart';
import '../core/neura_events.dart';
import '../core/neura_mic_level.dart';
import 'avatar_controller.dart';

/// Listens to NeuraEventBus and drives AvatarController signals.
/// This is the "nervous system" glue: events in → expressions out.
class AvatarOrchestrator {
  static AvatarOrchestrator? _active;

  /// Number input the reactive ring reads (see AvatarReactiveRing).
  static const micLevelInput = 'mic_level';

  final AvatarController controller;
  final NeuraEventBus bus;

  StreamSubscription<NeuraEvent>? _sub;
  Timer? _errorResetTimer;

  /// How long the avatar stays in the error state after an error event.
  final Duration errorHold;

  /// The listening recognizer's input level (see [NeuraMicLevel]).
  final ValueListenable<double> micLevel;

  AvatarOrchestrator({
    required this.controller,
    required this.bus,
    this.errorHold = const Duration(seconds: 2),
    ValueListenable<double>? micLevel,
  }) : micLevel = micLevel ?? NeuraMicLevel.I;

  bool _followingMic = false;

  void _onMicLevel() => controller.setNumberInput(
        micLevelInput,
        micLevel.value.clamp(0.0, 1.0),
      );

  void start() {
    if (!identical(_active, this)) {
      _active?.dispose();
      _active = this;
    }
    _sub ??= bus.stream.listen(_onEvent);
    if (!_followingMic) {
      _followingMic = true;
      micLevel.addListener(_onMicLevel);
    }
  }

  void _onEvent(NeuraEvent e) {
    switch (e) {
      case NeuraThinkingEvent():
        controller.setThinking(e.isThinking);
        break;
      case NeuraListeningEvent():
        controller.setListening(e.isListening);
        if (!e.isListening) controller.setNumberInput(micLevelInput, 0);
        break;
      case NeuraTalkingEvent():
        controller.setTalking(e.isTalking);
        break;
      case NeuraMoodEvent():
        controller.setMood(e.mood);
        controller.setEnergy(e.energy);
        break;
      case NeuraPulseEvent():
        if (e.wave) controller.pulseWave();
        if (e.blink) controller.pulseBlink();
        break;
      case NeuraRouteEvent():
        // Tiny flavor: blink on room change.
        controller.pulseBlink();
        break;
      case NeuraErrorEvent():
        // "Dimensional Sync" behavior:
        // flip to error briefly, then recover.
        controller.setError(true);
        controller.setThinking(false);
        controller.setTalking(false);
        controller.setListening(false);
        controller.setNumberInput(micLevelInput, 0);

        _errorResetTimer?.cancel();
        _errorResetTimer = Timer(errorHold, () {
          _errorResetTimer = null;
          controller.setError(false);
        });
        break;
    }
  }

  void dispose() {
    _errorResetTimer?.cancel();
    _errorResetTimer = null;
    _sub?.cancel();
    _sub = null;
    if (_followingMic) {
      _followingMic = false;
      micLevel.removeListener(_onMicLevel);
    }
    if (identical(_active, this)) {
      _active = null;
    }
  }
}
