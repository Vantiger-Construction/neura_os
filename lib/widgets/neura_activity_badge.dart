import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/neura_companion_presence.dart';

/// Reflects existing activity leases; it never starts audio or inference.
class NeuraActivityBadge extends StatefulWidget {
  const NeuraActivityBadge({super.key, this.offline = false, this.state});
  final bool offline;
  final ValueListenable<NeuraPresenceSnapshot>? state;

  @override
  State<NeuraActivityBadge> createState() => _NeuraActivityBadgeState();
}

class _NeuraActivityBadgeState extends State<NeuraActivityBadge>
    with WidgetsBindingObserver {
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) {
      setState(() => _foreground = state == AppLifecycleState.resumed);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<NeuraPresenceSnapshot>(
        valueListenable: widget.state ?? NeuraCompanionPresence.instance.state,
        builder: (context, snapshot, _) {
          final phase = snapshot.phase;
          final label = snapshot.isSafeMode
              ? snapshot.label
              : !_foreground
                  ? 'Paused · app in background'
                  : phase == NeuraPresencePhase.idle && widget.offline
                      ? 'Ready offline'
                      : phase == NeuraPresencePhase.thinking
                          ? (widget.offline
                              ? 'Thinking offline'
                              : 'Preparing a reply')
                          : snapshot.label;
          final icon = snapshot.isSafeMode
              ? Icons.health_and_safety_outlined
              : !_foreground
                  ? Icons.pause_circle_outline
                  : switch (phase) {
                      NeuraPresencePhase.listening => Icons.mic_none,
                      NeuraPresencePhase.speaking => Icons.volume_up_outlined,
                      NeuraPresencePhase.thinking => Icons.more_horiz,
                      _ => widget.offline
                          ? Icons.computer
                          : Icons.chat_bubble_outline,
                    };
          // Listening, thinking and speaking are tinted with the accent.
          final active = !snapshot.isSafeMode &&
              _foreground &&
              phase != NeuraPresencePhase.idle;
          final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
          return Semantics(
            label: label,
            child: AnimatedSwitcher(
              duration:
                  still ? Duration.zero : const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1).animate(animation),
                  child: child,
                ),
              ),
              child: Chip(
                key: ValueKey('$label|${icon.codePoint}|$active'),
                avatar: Icon(
                  icon,
                  size: 18,
                  color: active ? Theme.of(context).colorScheme.primary : null,
                ),
                label: Text(label),
                side: active
                    ? BorderSide(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.6),
                      )
                    : null,
                visualDensity: VisualDensity.compact,
              ),
            ),
          );
        },
      );
}
