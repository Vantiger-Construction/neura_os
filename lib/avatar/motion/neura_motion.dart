// lib/avatar/motion/neura_motion.dart
//
// The live, app-wide motion runtime for Neura's in-process avatar surfaces.
//
// One shared [NeuraMotionEngine] so every in-app avatar (room presence, global
// host, presence view) moves as the same body. Inputs come only from
// already-public, content-free sources:
//
//   NeuraEventBus      talking / listening / thinking / error / mood / mouth /
//                      wave pulse / NeuraGestureEvent
//   NeuraCompanionPresence   authoritative phase leases
//   NeuraAvatarRuntimeBridge stance (room) for posture bias
//   ShellPrefs               Still / Subtle / Expressive
//   SafeBoot                 Safe Mode → frozen, neutral, no gestures

import 'dart:async';
import '../../companion_tools/companion_performance.dart';
import '../../companion_tools/companion_privacy.dart';
import '../../profiles/local_profile_service.dart';

import 'package:flutter/widgets.dart';

import '../../core/neura_event_bus.dart';
import '../../core/neura_events.dart';
import '../../core/neura_events_extra.dart';
import '../../neura_shell/models/neura_room_presence_profile.dart';
import '../../reliability/safe_boot.dart';
import '../../persona/services/neura_persona_service.dart';
import '../../startup/neura_prefs_cache.dart';
import '../../services/neura_companion_presence.dart';
import '../../src/shell/shell_prefs.dart';
import '../neura_avatar_runtime_bridge.dart';
import 'neura_gesture.dart';
import 'neura_motion_engine.dart';

class NeuraMotion with WidgetsBindingObserver {
  NeuraMotion._();

  static final NeuraMotion instance = NeuraMotion._();

  final NeuraMotionEngine engine = NeuraMotionEngine();
  final Stopwatch _clock = Stopwatch()..start();
  Duration _last = Duration.zero;

  bool _started = false;
  bool _foreground = true;
  Timer? _errorTimer;

  /// True while the runtime is started. Bodies only tick when live, so idle
  /// widget tests (and any surface built before boot) stay perfectly still.
  final ValueNotifier<bool> live = ValueNotifier<bool>(false);
  final List<void Function()> _unsubs = [];

  // Bus-reported activity (OR'd with presence leases).
  bool _talking = false;
  bool _listening = false;
  bool _thinking = false;
  bool _error = false;

  /// Advance the shared engine to "now". Idempotent within a frame: every
  /// avatar widget can call this from its own ticker and the body is only
  /// simulated once.
  NeuraPose sample() {
    if (!live.value) return NeuraPose.neutral;
    final now = _clock.elapsed;
    final dt = (now - _last).inMicroseconds / 1e6;
    if (dt < 0.002) return engine.pose;
    _last = now;
    return engine.tick(dt);
  }

  void start() {
    if (_started) return;
    _started = true;
    CompanionPerformance.instance.start();
    CompanionPerformance.instance.addListener(_syncSafety);
    CompanionPrivacy.active.addListener(_syncSafety);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    final bus = NeuraEventBus.I;

    _unsubs
      ..add(
        bus.on<NeuraTalkingEvent>((e) {
          _talking = e.isTalking;
          _syncPhase();
        }),
      )
      ..add(
        bus.on<NeuraListeningEvent>((e) {
          _listening = e.isListening;
          _syncPhase();
        }),
      )
      ..add(
        bus.on<NeuraThinkingEvent>((e) {
          _thinking = e.isThinking;
          _syncPhase();
        }),
      )
      ..add(
        bus.on<NeuraErrorEvent>((_) {
          _error = true;
          _syncPhase();
          _errorTimer?.cancel();
          _errorTimer = Timer(const Duration(seconds: 2), () {
            _error = false;
            _syncPhase();
          });
        }),
      )
      ..add(bus.on<NeuraMoodEvent>((e) {
        if (!LocalProfileService.instance.enabled) {
          engine.setMood(e.mood, e.energy);
        }
      }))
      ..add(bus.on<NeuraMouthOpenEvent>((e) => engine.setMouthOpen(e.open)))
      ..add(
        bus.on<NeuraPulseEvent>((e) {
          if (e.wave) engine.gesture(NeuraGesture.wave);
        }),
      )
      ..add(
        bus.on<NeuraGestureEvent>(
          (e) => engine.gesture(e.gesture, intensity: e.intensity),
        ),
      );

    SafeBoot.instance.safeMode.addListener(_syncSafety);
    SafeBoot.instance.restartRequired.addListener(_syncSafety);
    NeuraCompanionPresence.instance.state.addListener(_syncPhase);
    ShellPrefsController.instance.prefs.addListener(_syncPrefs);
    NeuraAvatarRuntimeBridge.instance.snapshot.addListener(_syncStance);
    NeuraPersonaService.instance.addListener(_syncPersonality);
    _unsubs.add(() {
      CompanionPerformance.instance.removeListener(_syncSafety);
      CompanionPrivacy.active.removeListener(_syncSafety);
      SafeBoot.instance.safeMode.removeListener(_syncSafety);
      SafeBoot.instance.restartRequired.removeListener(_syncSafety);
      NeuraCompanionPresence.instance.state.removeListener(_syncPhase);
      ShellPrefsController.instance.prefs.removeListener(_syncPrefs);
      NeuraAvatarRuntimeBridge.instance.snapshot.removeListener(_syncStance);
      NeuraPersonaService.instance.removeListener(_syncPersonality);
    });

    _syncSafety();
    _syncPrefs();
    _syncStance();
    _syncPersonality();
    if (NeuraPrefsCache.prefsOrNull != null) {
      unawaited(NeuraPersonaService.instance.load());
    }
    _syncPhase();
    _syncSafety();
  }

  void stop() {
    WidgetsBinding.instance.removeObserver(this);
    _errorTimer?.cancel();
    _talking = _listening = _thinking = _error = false;
    engine.setFrozen(true);
    for (final u in _unsubs) {
      u();
    }
    _unsubs.clear();
    _started = false;
    live.value = false;
  }

  bool get _blocked =>
      !_started ||
      CompanionPerformance.instance.reduceEffects ||
      CompanionPrivacy.active.value ||
      !_foreground ||
      SafeBoot.instance.safeMode.value ||
      SafeBoot.instance.restartRequired.value;

  void _syncSafety() {
    engine.setFrozen(_blocked);
    live.value = !_blocked && engine.level != NeuraBodyMotionLevel.still;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _errorTimer?.cancel();
      _talking = _listening = _thinking = _error = false;
      engine.setMouthOpen(0);
      engine.setFrozen(true);
      engine.setPhase(NeuraBodyPhase.idle);
    }
    _last = _clock.elapsed;
    _syncSafety();
  }

  void endSpeech() {
    _talking = false;
    engine.setFrozen(true); // discard queued gestures before resuming idle
    engine.setMouthOpen(0);
    engine.setPhase(NeuraBodyPhase.idle);
    _syncSafety();
  }

  void _syncPrefs() {
    engine.setMotionLevel(
      bodyLevelFor(ShellPrefsController.instance.prefs.value.companionMotion),
    );
    _syncSafety();
  }

  void _syncStance() {
    final snap = NeuraAvatarRuntimeBridge.instance.snapshot.value;
    if (snap != null) engine.setStance(bodyStanceFor(snap.stance));
  }

  void _syncPersonality() {
    final persona = NeuraPersonaService.instance.current;
    engine.setPersonality(
      energy: persona.energy,
      warmth: persona.warmth,
      playfulness: persona.humor,
    );
  }

  void _syncPhase() {
    if (_blocked) {
      _talking = _listening = _thinking = _error = false;
      engine.setPhase(NeuraBodyPhase.idle);
      _syncSafety();
      return;
    }
    final presence = NeuraCompanionPresence.instance.state.value.phase;
    if (presence == NeuraPresencePhase.safeMode) {
      engine.setFrozen(true);
      return;
    }
    _syncSafety();
    engine.setPhase(
      resolvePhase(
        error: _error,
        listening: _listening || presence == NeuraPresencePhase.listening,
        speaking: _talking || presence == NeuraPresencePhase.speaking,
        thinking: _thinking || presence == NeuraPresencePhase.thinking,
      ),
    );
  }

  /// Same priority order as NeuraCompanionPresence (error wins first).
  @visibleForTesting
  static NeuraBodyPhase resolvePhase({
    required bool error,
    required bool listening,
    required bool speaking,
    required bool thinking,
  }) {
    if (error) return NeuraBodyPhase.error;
    if (listening) return NeuraBodyPhase.listening;
    if (speaking) return NeuraBodyPhase.speaking;
    if (thinking) return NeuraBodyPhase.thinking;
    return NeuraBodyPhase.idle;
  }

  static NeuraBodyMotionLevel bodyLevelFor(NeuraCompanionMotion m) =>
      switch (m) {
        NeuraCompanionMotion.still => NeuraBodyMotionLevel.still,
        NeuraCompanionMotion.subtle => NeuraBodyMotionLevel.subtle,
        NeuraCompanionMotion.expressive => NeuraBodyMotionLevel.expressive,
      };

  static NeuraBodyStance bodyStanceFor(NeuraRoomStance s) => switch (s) {
        NeuraRoomStance.welcoming => NeuraBodyStance.welcoming,
        NeuraRoomStance.reflective => NeuraBodyStance.reflective,
        NeuraRoomStance.playful => NeuraBodyStance.playful,
        NeuraRoomStance.grounding => NeuraBodyStance.grounding,
        NeuraRoomStance.dreaming => NeuraBodyStance.dreaming,
        NeuraRoomStance.guardian => NeuraBodyStance.guardian,
      };
}
