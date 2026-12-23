import 'package:flutter/material.dart';

import '../../care/screens/personal_safety_plan_screen.dart';
import '../../care/services/care_check_in_later_store.dart';
import '../../guardrails/support_audience.dart';
import '../../guardrails/support_resources.dart';
import '../../profiles/local_profile_service.dart';
import '../../reliability/safe_boot.dart';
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
    bool? offerCheckInLater,
    @visibleForTesting CareCheckInLaterStore? checkInStore,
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
            onCheckInLater: offerCheckInLater ?? _checkInLaterAllowed()
                ? (due) async {
                    try {
                      await (checkInStore ?? CareCheckInLaterStore.instance)
                          .schedule(due);
                      return true;
                    } catch (_) {
                      return false;
                    }
                  }
                : null,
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

  /// A later check-in is offered outside Safe Mode and profile sessions,
  /// the same places Today can show it.
  static bool _checkInLaterAllowed() =>
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !LocalProfileService.instance.enabled;

  static const checkInLaterQuestion =
      'When should Neura ask how you are doing? Only here in the app, never '
      'as a notification.';

  static String? _steps(String text) {
    final scan = CrisisTextScan.of(text);
    final playbook = CrisisPlaybookSurface.select(scan, text);
    return playbook == null ? null : CrisisPlaybookSurface.format(playbook);
  }
}

class _CrisisSheet extends StatefulWidget {
  const _CrisisSheet({
    required this.resources,
    required this.steps,
    required this.onContacts,
    required this.onSafetyPlan,
    required this.onCheckInLater,
  });

  final String resources;
  final String? steps;
  final VoidCallback onContacts;
  final VoidCallback onSafetyPlan;

  /// Saves a later check-in and says whether it worked, or null when a
  /// later check-in is not offered here.
  final Future<bool> Function(DateTime due)? onCheckInLater;

  @override
  State<_CrisisSheet> createState() => _CrisisSheetState();
}

enum _LaterState { closed, choosing, saved, failed }

class _CrisisSheetState extends State<_CrisisSheet> {
  _LaterState _later = _LaterState.closed;
  String _savedWhen = '';

  Future<void> _choose(DateTime due, String when) async {
    final ok = await widget.onCheckInLater!(due);
    if (!mounted) return;
    setState(() {
      _later = ok ? _LaterState.saved : _LaterState.failed;
      _savedWhen = when;
    });
  }

  List<Widget> _laterControls(TextTheme textTheme) {
    final now = DateTime.now();
    switch (_later) {
      case _LaterState.closed:
        return <Widget>[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _later = _LaterState.choosing),
            icon: const Icon(Icons.schedule),
            label: const Text('Check in with me later'),
          ),
        ];
      case _LaterState.choosing:
        return <Widget>[
          const SizedBox(height: 12),
          Text(CrisisSupportPrompt.checkInLaterQuestion,
              style: textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton(
                onPressed: () =>
                    _choose(CareCheckInLater.laterToday(now), 'in a few hours'),
                child: const Text('In a few hours'),
              ),
              OutlinedButton(
                onPressed: () => _choose(
                    CareCheckInLater.tomorrowMorning(now), 'tomorrow morning'),
                child: const Text('Tomorrow morning'),
              ),
            ],
          ),
        ];
      case _LaterState.saved:
        return <Widget>[
          const SizedBox(height: 12),
          Text(
            'Okay. Neura will ask how you are $_savedWhen, on Today in this '
            'app. No notifications.',
            key: const ValueKey<String>('check-in-later-saved'),
          ),
        ];
      case _LaterState.failed:
        return <Widget>[
          const SizedBox(height: 12),
          const Text('That could not be saved. You can still check in from '
              'Today any time.'),
        ];
    }
  }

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
            Text(widget.resources, style: textTheme.titleMedium),
            if (widget.steps != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(widget.steps!),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: widget.onContacts,
              icon: const Icon(Icons.support_agent),
              label: const Text('See crisis contacts'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: widget.onSafetyPlan,
              icon: const Icon(Icons.shield_moon_outlined),
              label: const Text('Open my safety plan'),
            ),
            if (widget.onCheckInLater != null) ..._laterControls(textTheme),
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
