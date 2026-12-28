import 'package:flutter/material.dart';

import '../../neura_shell/app_map/neura_app_map.dart';
import 'human_support_screen.dart';

/// Opens urgent human support: the offline crisis contacts for where the
/// person is. Works in Safe Mode and without a network.
void openUrgentHumanSupport(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => const HumanSupportScreen(urgentOnly: true),
      settings: RouteSettings(
        name: NeuraAppMap.byId('urgent-human-support').route,
      ),
    ),
  );
}

/// Keeps "Get help now" one tap away on a screen pushed from the home tabs.
///
/// A slim bar sits under the screen, so it never covers the screen's own
/// controls. It steps aside while the on-screen keyboard is open, giving the
/// screen back its full height for typing.
class GetHelpFrame extends StatelessWidget {
  const GetHelpFrame({super.key, required this.child, this.onGetHelp});

  final Widget child;

  /// Defaults to [openUrgentHumanSupport].
  final VoidCallback? onGetHelp;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (media.viewInsets.bottom > 0) return child;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: <Widget>[
        Expanded(
          // The bar takes the bottom safe area, so the screen above it
          // does not pad for it twice.
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: child,
          ),
        ),
        Material(
          color: scheme.surfaceContainerHigh,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Having a really hard time?',
                      style: Theme.of(context).textTheme.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: 'Get help now. Opens crisis contacts for where '
                        'you are.',
                    excludeSemantics: true,
                    child: TextButton.icon(
                      key: const ValueKey<String>('get-help-now-bar'),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed:
                          onGetHelp ?? () => openUrgentHumanSupport(context),
                      icon: const Icon(Icons.support_agent),
                      label: const Text('Get help now'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
