// lib/avatar/avatar_reactive_ring.dart
//
// A halo around Neura's avatar that shows what she is doing:
// - listening: a ring that swells with the microphone level when the
//   platform reports one (`mic_level`), otherwise a slow steady breath;
// - speaking: a ring that pulses with each viseme the speech engine reports;
// - thinking: a soft arc of the accent colour turning around her.
// Idle shows nothing and runs no ticker. Under reduced motion each state is a
// still ring. TickerMode (offstage routes, reduced effects) pauses it.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'avatar_controller.dart';
import 'avatar_rive_inputs.dart';

enum AvatarRingMode { idle, listening, speaking, thinking }

class AvatarReactiveRing extends StatefulWidget {
  const AvatarReactiveRing({
    super.key,
    required this.controller,
    required this.child,
    this.color,
    this.thickness = 3,
  });

  /// Number input written by a microphone level source (0..1).
  static const micLevelInput = 'mic_level';

  final AvatarController controller;
  final Widget child;

  /// Ring colour; defaults to the theme's primary (accent) colour.
  final Color? color;
  final double thickness;

  static AvatarRingMode modeOf(AvatarController controller) {
    final s = controller.signals;
    if (s.isError) return AvatarRingMode.idle;
    if (s.isTalking) return AvatarRingMode.speaking;
    if (s.isListening) return AvatarRingMode.listening;
    if (s.isThinking) return AvatarRingMode.thinking;
    return AvatarRingMode.idle;
  }

  @override
  State<AvatarReactiveRing> createState() => _AvatarReactiveRingState();
}

class _AvatarReactiveRingState extends State<AvatarReactiveRing>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  AvatarRingMode _mode = AvatarRingMode.idle;
  bool _still = false;
  double _seconds = 0;
  double _level = 0;
  double _speechPulse = 0;
  double _lastViseme = 0;
  Duration _lastElapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onSignals);
    _mode = AvatarReactiveRing.modeOf(widget.controller);
  }

  @override
  void didUpdateWidget(AvatarReactiveRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onSignals);
      widget.controller.addListener(_onSignals);
      _onSignals();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncTicker();
  }

  void _onSignals() {
    final mode = AvatarReactiveRing.modeOf(widget.controller);
    if (mode == AvatarRingMode.speaking) {
      final viseme = widget.controller.numberInput(AvatarRiveInputs.viseme);
      if (viseme != _lastViseme) {
        _lastViseme = viseme;
        // A new mouth shape: kick the speaking ring (silence = viseme 0).
        if (viseme != 0) _speechPulse = 1;
      }
    }
    if (mode != _mode) {
      setState(() => _mode = mode);
      _syncTicker();
    }
  }

  void _syncTicker() {
    final run = _mode != AvatarRingMode.idle && !_still;
    if (run && !_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
      _level = 0;
      _speechPulse = 0;
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastElapsed).inMicroseconds / 1e6;
    _lastElapsed = elapsed;
    _seconds += dt;
    // Smooth the mic level (fast attack, slower release) and decay pulses.
    final target = widget.controller
        .numberInput(AvatarReactiveRing.micLevelInput)
        .clamp(0.0, 1.0);
    final rate = target > _level ? 18.0 : 5.0;
    _level += (target - _level) * math.min(1.0, dt * rate);
    _speechPulse = math.max(0.0, _speechPulse - dt * 4.5);
    _frame.value++;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSignals);
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    final label = switch (_mode) {
      AvatarRingMode.idle => null,
      AvatarRingMode.listening => 'Neura is listening',
      AvatarRingMode.speaking => 'Neura is speaking',
      AvatarRingMode.thinking => 'Neura is thinking',
    };
    return Semantics(
      label: label,
      child: CustomPaint(
        foregroundPainter: AvatarRingPainter(
          repaint: _frame,
          read: () => AvatarRingFrame(
            mode: _mode,
            still: _still,
            seconds: _seconds,
            level: _level,
            speechPulse: _speechPulse,
          ),
          color: color,
          thickness: widget.thickness,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Everything the painter needs for one frame.
@immutable
class AvatarRingFrame {
  const AvatarRingFrame({
    required this.mode,
    required this.still,
    required this.seconds,
    required this.level,
    required this.speechPulse,
  });

  final AvatarRingMode mode;
  final bool still;
  final double seconds;
  final double level;
  final double speechPulse;
}

class AvatarRingPainter extends CustomPainter {
  AvatarRingPainter({
    required Listenable repaint,
    required this.read,
    required this.color,
    required this.thickness,
  }) : super(repaint: repaint);

  final AvatarRingFrame Function() read;
  final Color color;
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    final f = read();
    if (f.mode == AvatarRingMode.idle) return;
    final center = size.center(Offset.zero);
    final base = size.shortestSide / 2 - thickness;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    switch (f.mode) {
      case AvatarRingMode.idle:
        return;
      case AvatarRingMode.listening:
        final breath =
            f.still ? 0.5 : 0.5 + 0.5 * math.sin(f.seconds * 2 * math.pi / 2.4);
        final swell = math.max(f.level, breath * 0.35);
        ring
          ..strokeWidth = thickness + swell * thickness * 1.5
          ..color = color.withValues(alpha: 0.35 + 0.55 * swell);
        canvas.drawCircle(center, base - 2 + swell * 4, ring);
      case AvatarRingMode.speaking:
        final pulse = f.still ? 0.4 : f.speechPulse;
        ring
          ..strokeWidth = thickness + pulse * thickness
          ..color = color.withValues(alpha: 0.4 + 0.5 * pulse);
        canvas.drawCircle(center, base - 1 + pulse * 3, ring);
      case AvatarRingMode.thinking:
        final start = f.still ? -math.pi / 2 : f.seconds * 2 * math.pi / 1.8;
        final rect = Rect.fromCircle(center: center, radius: base);
        ring
          ..strokeWidth = thickness
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: 2 * math.pi,
            transform: GradientRotation(start),
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: 0.85),
            ],
          ).createShader(rect);
        canvas.drawArc(rect, start, math.pi * 1.4, false, ring);
    }
  }

  @override
  bool shouldRepaint(AvatarRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.thickness != thickness;
}
