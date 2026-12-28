import 'dart:async';

import 'package:flutter/material.dart';

import '../intelligence/neura_intelligence_controller.dart';
import '../modules/pay_it_forward/goodwill_controller.dart';
import '../modules/pay_it_forward/goodwill_models.dart';
import '../modules/pay_it_forward/pay_it_forward_screen.dart';
import '../notifications/neura_notifications_prefs.dart';
import '../planner/neura_planner_entry.dart';
import '../planner/neura_planner_screen.dart';
import '../planner/neura_planner_store.dart';
import '../profiles/local_profile_service.dart';
import '../relationships/models/neura_promise.dart';
import '../relationships/screens/promises_list_screen.dart';
import '../relationships/services/promise_service.dart';
import '../reliability/safe_boot.dart';
import 'neura_notices.dart';

/// What the card reads. Tests pass their own.
class NeuraNoticesSources {
  const NeuraNoticesSources({
    required this.planner,
    required this.promises,
    required this.kindActs,
    required this.kindStreak,
    required this.setReminder,
  });

  factory NeuraNoticesSources.live() => NeuraNoticesSources(
        planner: NeuraPlannerStore.instance.all,
        promises: PromiseService.instance.openPromises,
        kindActs: () async {
          await GoodwillController.instance.ensureLoaded();
          return GoodwillController.instance.acts.value;
        },
        kindStreak: () => GoodwillController.instance.streak.value,
        setReminder: (id) async {
          final entries = await NeuraPlannerStore.instance.all();
          final entry = entries.where((e) => e.id == id).firstOrNull;
          if (entry == null) return false;
          return await NeuraPlannerStore.instance
                  .update(entry.copyWith(remind: true)) !=
              null;
        },
      );

  final Future<List<NeuraPlannerEntry>> Function() planner;
  final Future<List<NeuraPromise>> Function() promises;
  final Future<List<KindnessAct>> Function() kindActs;
  final int Function() kindStreak;
  final Future<bool> Function(String entryId) setReminder;
}

/// "Neura noticed": a few gentle offers from the person's own planner,
/// promises and kind acts, worked out on this device.
///
/// It only offers. Nothing is saved unless the person taps the offer, and
/// "Not now" hides a notice for the rest of the day. It stays hidden in
/// Safe Mode, in profile sessions, when proactive suggestions are off or
/// paused, and during quiet hours.
class NeuraNoticesCard extends StatefulWidget {
  const NeuraNoticesCard({super.key, this.sources, this.now, this.allowed});

  final NeuraNoticesSources? sources;
  final DateTime Function()? now;

  /// Test hook for the proactive-suggestion gates.
  final bool Function(DateTime now)? allowed;

  /// Notices the person set aside today. Kept in memory only.
  static final Set<String> _dismissed = <String>{};

  @visibleForTesting
  static void resetDismissedForTesting() => _dismissed.clear();

  @override
  State<NeuraNoticesCard> createState() => _NeuraNoticesCardState();
}

class _NeuraNoticesCardState extends State<NeuraNoticesCard> {
  List<NeuraNotice> _notices = const [];
  int _epoch = 0;

  NeuraNoticesSources get _sources =>
      widget.sources ?? NeuraNoticesSources.live();

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  bool _allowed(DateTime now) {
    if (SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        LocalProfileService.instance.enabled) {
      return false;
    }
    final custom = widget.allowed;
    if (custom != null) return custom(now);
    final preferences = NeuraIntelligenceController.instance.preferences;
    return preferences.allowsProactiveSuggestions &&
        !preferences.isQuietAt(now);
  }

  @override
  void initState() {
    super.initState();
    SafeBoot.instance.safeMode.addListener(_reload);
    NeuraPlannerStore.instance.addListener(_reload);
    NeuraIntelligenceController.instance.addListener(_reload);
    unawaited(_load());
  }

  @override
  void dispose() {
    _epoch++;
    SafeBoot.instance.safeMode.removeListener(_reload);
    NeuraPlannerStore.instance.removeListener(_reload);
    NeuraIntelligenceController.instance.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    if (!mounted) return;
    final epoch = ++_epoch;
    final now = _now();
    if (!_allowed(now)) {
      setState(() => _notices = const []);
      return;
    }
    final sources = _sources;
    Future<T> orEmpty<T>(Future<T> Function() read, T empty) async {
      try {
        return await read();
      } catch (_) {
        return empty;
      }
    }

    final planner = await orEmpty(sources.planner, <NeuraPlannerEntry>[]);
    final promises = await orEmpty(sources.promises, <NeuraPromise>[]);
    final acts = await orEmpty(sources.kindActs, <KindnessAct>[]);
    if (!mounted || epoch != _epoch || !_allowed(now)) return;
    final material = MaterialLocalizations.of(context);
    final notices = NeuraNotices.from(
      now: now,
      planner: planner,
      promises: promises,
      kindActs: acts,
      kindStreak: sources.kindStreak(),
      formatTime: (t) => material.formatTimeOfDay(TimeOfDay.fromDateTime(t)),
    ).where((n) => !NeuraNoticesCard._dismissed.contains(n.id)).toList();
    setState(() => _notices = notices);
  }

  void _dismiss(NeuraNotice notice) {
    NeuraNoticesCard._dismissed.add(notice.id);
    setState(() => _notices = [
          for (final n in _notices)
            if (n.id != notice.id) n,
        ]);
  }

  Future<void> _open(WidgetBuilder builder, String name) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: builder,
      settings: RouteSettings(name: name),
    ));
    if (mounted) unawaited(_load());
  }

  Future<void> _accept(NeuraNotice notice) async {
    switch (notice.action) {
      case NeuraNoticeAction.remindMe:
        final messenger = ScaffoldMessenger.of(context);
        bool saved;
        try {
          saved = await _sources.setReminder(notice.entryId!);
        } catch (_) {
          saved = false;
        }
        final remindersOn = NeuraNotificationsPrefsController
            .instance.prefs.value.plannerReminderEnabled;
        messenger.showSnackBar(SnackBar(
          content: Text(!saved
              ? 'Neura could not set that reminder.'
              : remindersOn
                  ? 'Reminder set.'
                  : 'Reminder set. Planner reminders are off; turn them on '
                      'in My planner.'),
        ));
        if (saved) _dismiss(notice);
      case NeuraNoticeAction.openPlanner:
        await _open((_) => const NeuraPlannerScreen(), '/care/planner');
      case NeuraNoticeAction.openPromises:
        await _open((_) => const PromisesListScreen(), '/promises');
      case NeuraNoticeAction.logKindAct:
        await _open(
            (_) => const PayItForwardScreen(), '/spaces/pay-it-forward');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_notices.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey<String>('neura-notices-card'),
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Neura noticed', style: theme.textTheme.titleMedium),
            for (final notice in _notices)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(notice.text),
                    Wrap(
                      spacing: 8,
                      children: <Widget>[
                        TextButton(
                          onPressed: () => unawaited(_accept(notice)),
                          child: Text(notice.actionLabel),
                        ),
                        TextButton(
                          onPressed: () => _dismiss(notice),
                          child: const Text('Not now'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
