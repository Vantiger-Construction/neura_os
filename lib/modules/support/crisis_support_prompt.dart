import '../../guardrails/support_audience.dart';
import 'package:flutter/material.dart';

import '../../care/screens/personal_safety_plan_screen.dart';
import '../../guardrails/support_resources.dart';
import '../../relationships/services/crisis_text_scan.dart';
import '../../services/crisis_playbook_surface.dart';
import 'get_help_frame.dart';
import 'support_center_screen.dart';

/// How strongly something a person wrote calls for support.
enum CrisisSupportLevel {
  /// Nothing to add.
  none,

  /// Heavy feelings: offer support gently, once, and let it go.
  distress,

  /// Crisis language: show crisis contacts right away.
  crisis,
}

/// Offers support after a private save, when the words call for it.
///
/// The check is [CrisisTextScan], the same deterministic routing floor the
/// chat uses. It runs on this device, uses no model and stores nothing.
/// Saving is never blocked: the entry is the person's own, and it is already
/// saved when this runs. Crisis wording here is fixed and reviewed; it is
/// never model-written.
abstract final class CrisisSupportPrompt {
  static const crisisTitle = 'You don’t have to hold this alone.';
  static const crisisBody =
      'What you wrote sounds really painful. If you might act on thoughts of '
      'ending your life or hurting yourself, please reach out to someone now.';
  static const distressMessage =
      'That sounds heavy. Support is here if you want it.';

  static CrisisSupportLevel levelOf(String text) {
    final scan = CrisisTextScan.of(text);
    if (scan.crisis) return CrisisSupportLevel.crisis;
    if (scan.distress) return CrisisSupportLevel.distress;
    return CrisisSupportLevel.none;
  }

  /// Shows crisis contacts in a sheet for crisis language, or a gentle
  /// offer of support for distress. Does nothing otherwise.
  ///
  /// [context] must stay mounted, so a screen that closes on save passes its
  /// navigator's context. [localeName] defaults to the device locale, and
  /// [youth] to [neuraSupportIsYoung].
  static Future<CrisisSupportLevel> afterSave(
    BuildContext context,
    String text, {
    String? localeName,
    bool? youth,
  }) async {
    final level = levelOf(text);
    switch (level) {
      case CrisisSupportLevel.none:
        break;
      case CrisisSupportLevel.distress:
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            key: const ValueKey<String>('distress-support-offer'),
            duration: const Duration(seconds: 10),
            content: const Text(distressMessage),
            action: SnackBarAction(
              label: 'Open support',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SupportCenterScreen(),
                  settings: const RouteSettings(name: '/care/support'),
                ),
              ),
            ),
          ),
        );
      case CrisisSupportLevel.crisis:
        final locale = localeName ??
            WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (sheetContext) => _CrisisSheet(
            resources: SupportResources.forLocale(
              locale,
              youth: youth ?? neuraSupportIsYoung(),
            ),
            steps: _steps(text),
            onContacts: () {
              Navigator.of(sheetContext).pop();
              openUrgentHumanSupport(context);
            },
            onSafetyPlan: () {
              Navigator.of(sheetContext).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PersonalSafetyPlanScreen(),
                  settings: const RouteSettings(name: '/care/safety-plan'),
                ),
              );
            },
          ),
        );
    }
    return level;
  }

  static String? _steps(String text) {
    final scan = CrisisTextScan.of(text);
    final playbook = CrisisPlaybookSurface.select(scan, text);
    return playbook == null ? null : CrisisPlaybookSurface.format(playbook);
  }
}

class _CrisisSheet extends StatelessWidget {
  const _CrisisSheet({
    required this.resources,
    required this.steps,
    required this.onContacts,
    required this.onSafetyPlan,
  });

  final String resources;
  final String? steps;
  final VoidCallback onContacts;
  final VoidCallback onSafetyPlan;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey<String>('crisis-support-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              header: true,
              child: Text(
                CrisisSupportPrompt.crisisTitle,
                style: textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            const Text(CrisisSupportPrompt.crisisBody),
            const SizedBox(height: 12),
            Text(resources, style: textTheme.titleMedium),
            if (steps != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(steps!),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onContacts,
              icon: const Icon(Icons.support_agent),
              label: const Text('See crisis contacts'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onSafetyPlan,
              icon: const Icon(Icons.shield_moon_outlined),
              label: const Text('Open my safety plan'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Not now'),
            ),
            const SizedBox(height: 4),
            Text(
              'Your entry is saved on this device. Nothing was shared.',
              style: textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
