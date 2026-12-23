import 'dart:async';

import 'package:flutter/material.dart';

import '../../modules/mood/mood_checkin_screen.dart';
import '../../profiles/local_profile_service.dart';
import '../../reliability/safe_boot.dart';
import '../services/care_check_in_later_store.dart';
import 'personal_safety_plan_screen.dart';

/// Today's card for a check-in the person asked for after a hard moment.
///
/// Before it is due, a quiet line says one is coming and lets them cancel it.
/// Once due it asks how they are doing. It shows nothing in Safe Mode or a
/// profile session, and nothing when no check-in was asked for. Nothing is
/// sent anywhere or shown to a model.
class CareCheckInLaterCard extends StatefulWidget {
  const CareCheckInLaterCard({
    super.key,
    this.store,
    this.now,
    this.checkInBuilder,
    this.safetyPlanBuilder,
  });

  /// Test hooks.
  final CareCheckInLaterStore? store;
  final DateTime Function()? now;
  final WidgetBuilder? checkInBuilder;
  final WidgetBuilder? safetyPlanBuilder;

  static const dueTitle = 'Checking in, like you asked';
  static const dueBody =
      'Earlier was a hard moment. How are you doing now? There is no wrong '
      'answer.';

  @override
  State<CareCheckInLaterCard> createState() => _CareCheckInLaterCardState();
}

class _CareCheckInLaterCardState extends State<CareCheckInLaterCard> {
  CareCheckInLater? _pending;
  int _epoch = 0;

  CareCheckInLaterStore get _store =>
      widget.store ?? CareCheckInLaterStore.instance;

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  bool get _allowed =>
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !LocalProfileService.instance.enabled;

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_reload);
    SafeBoot.instance.safeMode.addListener(_reload);
    SafeBoot.instance.restartRequired.addListener(_reload);
    unawaited(_load());
  }

  @override
  void dispose() {
    _epoch++;
    _store.changes.removeListener(_reload);
    SafeBoot.instance.safeMode.removeListener(_reload);
    SafeBoot.instance.restartRequired.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    final epoch = ++_epoch;
    if (!_allowed) {
      if (mounted) setState(() => _pending = null);
      return;
    }
    final pending = await _store.load();
    if (!mounted || epoch != _epoch || !_allowed) return;
    if (pending != null && pending.hasLapsed(_now())) {
      setState(() => _pending = null);
      unawaited(_store.clear().catchError((Object _) {}));
      return;
    }
    setState(() => _pending = pending);
  }

  Future<void> _clear() async {
    setState(() => _pending = null);
    try {
      await _store.clear();
    } catch (_) {
      // A wipe in progress removes it anyway.
    }
  }

  Future<void> _open(WidgetBuilder builder, String name,
      {bool clearFirst = false}) async {
    if (clearFirst) await _clear();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: builder,
      settings: RouteSettings(name: name),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    if (pending == null) return const SizedBox.shrink();
    final theme = Theme.of(context);

    if (!pending.isDue(_now())) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Card(
          key: const ValueKey<String>('care-check-in-later-pending'),
          child: ListTile(
            leading: const Icon(Icons.schedule),
            title:
                Text('Neura will check in with you ${_when(pending.dueAt)}.'),
            subtitle: const Text('Here on Today. No notifications.'),
            trailing: TextButton(
              onPressed: _clear,
              child: const Text('Cancel'),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        key: const ValueKey<String>('care-check-in-later-due'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(
                header: true,
                child: Text(CareCheckInLaterCard.dueTitle,
                    style: theme.textTheme.titleLarge),
              ),
              const SizedBox(height: 6),
              const Text(CareCheckInLaterCard.dueBody),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => _open(
                      widget.checkInBuilder ?? (_) => const MoodCheckInScreen(),
                      '/care/mood-check-in',
                      clearFirst: true,
                    ),
                    icon: const Icon(Icons.favorite_border),
                    label: const Text('Check in now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _open(
                      widget.safetyPlanBuilder ??
                          (_) => const PersonalSafetyPlanScreen(),
                      '/care/safety-plan',
                    ),
                    icon: const Icon(Icons.shield_moon_outlined),
                    label: const Text('Open my safety plan'),
                  ),
                  TextButton(
                    onPressed: _clear,
                    child: const Text('I’m okay for now'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _when(DateTime due) {
    final now = _now();
    final sameDay =
        due.year == now.year && due.month == now.month && due.day == now.day;
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final isTomorrow = due.year == tomorrow.year &&
        due.month == tomorrow.month &&
        due.day == tomorrow.day;
    final time = TimeOfDay.fromDateTime(due).format(context);
    if (sameDay) return 'later today, around $time';
    if (isTomorrow) return 'tomorrow, around $time';
    return 'soon';
  }
}
