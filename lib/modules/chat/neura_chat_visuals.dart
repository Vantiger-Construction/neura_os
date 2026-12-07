// lib/modules/chat/neura_chat_visuals.dart
//
// Small, theme-aware building blocks for Neura's chat bubbles: colours that
// follow the light/dark/high-contrast theme and accent, an animated
// "thinking" indicator, a one-time entrance for new bubbles, and a quiet
// timestamp. Every animation honours reduced motion
// (MediaQuery.disableAnimations, which also carries Neura's own Reduced
// motion setting) and is muted offstage by TickerMode.

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Colours for one chat bubble, derived from the active [ColorScheme].
@immutable
class NeuraBubbleColors {
  const NeuraBubbleColors({
    required this.background,
    required this.foreground,
    required this.muted,
  });

  /// User bubbles use the accent's container colour; Neura's use a raised
  /// surface. Both pair with their scheme "on" colour, so text stays readable
  /// in light, dark and high-contrast themes.
  factory NeuraBubbleColors.of(BuildContext context, {required bool isUser}) {
    final scheme = Theme.of(context).colorScheme;
    final background =
        isUser ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final foreground = isUser ? scheme.onPrimaryContainer : scheme.onSurface;
    return NeuraBubbleColors(
      background: background,
      foreground: foreground,
      muted: foreground.withValues(alpha: 0.72),
    );
  }

  final Color background;
  final Color foreground;
  final Color muted;
}

/// Rounded bubble corners with a small "tail" corner on the speaker's side.
BorderRadius neuraBubbleRadius({required bool isUser}) {
  const round = Radius.circular(18);
  const tail = Radius.circular(5);
  return BorderRadius.only(
    topLeft: round,
    topRight: round,
    bottomLeft: isUser ? round : tail,
    bottomRight: isUser ? tail : round,
  );
}

/// A short local time such as "3:42 PM" (or "15:42"), per platform settings.
String neuraBubbleTime(BuildContext context, DateTime at) {
  final localizations = MaterialLocalizations.of(context);
  return localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
}

/// Three dots rising in a gentle wave while Neura is composing a reply.
/// With reduced motion it is a still ellipsis and starts no ticker.
class NeuraThinkingDots extends StatefulWidget {
  const NeuraThinkingDots({super.key, this.color, this.size = 7});

  final Color? color;
  final double size;

  @override
  State<NeuraThinkingDots> createState() => _NeuraThinkingDotsState();
}

class _NeuraThinkingDotsState extends State<NeuraThinkingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final label = Semantics(
      label: 'Neura is thinking',
      liveRegion: true,
      child: const SizedBox.shrink(),
    );
    if (still) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label,
          Text('…', style: TextStyle(color: color, fontSize: widget.size * 3)),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        label,
        AnimatedBuilder(
          animation: _wave,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) _dot(color, i),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dot(Color color, int index) {
    // Each dot lags the previous one by a sixth of the cycle.
    final phase = (_wave.value - index / 6) * 2 * math.pi;
    final lift = math.max(0.0, math.sin(phase));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.size * 0.3),
      child: Transform.translate(
        offset: Offset(0, -lift * widget.size * 0.8),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.45 + 0.55 * lift),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

/// Fades and slides a bubble in once, but only when it was just created:
/// bubbles rebuilt by scrolling back appear immediately. No animation under
/// reduced motion.
class NeuraBubbleEntrance extends StatefulWidget {
  const NeuraBubbleEntrance({
    super.key,
    required this.createdAt,
    required this.fromRight,
    required this.child,
    this.now,
  });

  final DateTime createdAt;
  final bool fromRight;
  final Widget child;

  /// Test hook for the current time.
  final DateTime Function()? now;

  /// A bubble older than this is treated as already on screen.
  static const freshFor = Duration(milliseconds: 700);
  static const duration = Duration(milliseconds: 260);

  @override
  State<NeuraBubbleEntrance> createState() => _NeuraBubbleEntranceState();
}

class _NeuraBubbleEntranceState extends State<NeuraBubbleEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final age = (widget.now ?? DateTime.now)().difference(widget.createdAt);
    if (still || age > NeuraBubbleEntrance.freshFor) return;
    _controller = AnimationController(
      vsync: this,
      duration: NeuraBubbleEntrance.duration,
    )..forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    final curve = CurvedAnimation(
      parent: controller,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(widget.fromRight ? 0.06 : -0.06, 0.12),
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}
