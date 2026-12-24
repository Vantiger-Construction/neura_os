import 'dart:async';

import 'package:flutter/material.dart';

import '../modules/mood/mood_checkin_screen.dart';
import '../modules/mood/mood_history_screen.dart';
import '../modules/mood/mood_models.dart';
import '../modules/mood/mood_store.dart';
import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../teaching/teach_neura_screen.dart' show teachNeuraRouteObserver;
import 'guided_check_in_screen.dart';
import 'wellness_practices_screen.dart';
import 'wellness_today_summary.dart';

/// The top of Today: has the person checked in, their streak, and their week.
///
/// Reads only the local, encrypted check-in history, and never in Safe Mode
/// or a profile session (profiles never see installation-wide mood). Nothing
/// is sent anywhere or shown to a model.
class WellnessTodayCard extends StatefulWidget {
  const WellnessTodayCard({
    super.key,
    this.load,
    this.now,
    this.checkInBuilder,
    this.historyBuilder,
    this.practicesBuilder,
    this.guidedBuilder,
  });

  /// Test hook; defaults to [MoodStore.getAll].
  final Future<List<MoodEntry>> Function()? load;

  /// Test hook for the current time.
  final DateTime Function()? now;
  final WidgetBuilder? checkInBuilder;
  final WidgetBuilder? historyBuilder;
  final WidgetBuilder? practicesBuilder;
  final WidgetBuilder? guidedBuilder;

  @override
  State<WellnessTodayCard> createState() => _WellnessTodayCardState();
}

class _WellnessTodayCardState extends State<WellnessTodayCard> {
  WellnessTodaySummary? _summary;
  bool _unavailable = false;
  bool _readFailed = false;
  int _epoch = 0;
  Route<dynamic>? _route;

  bool get _historyAllowed =>
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !LocalProfileService.instance.enabled;

  @override
  void initState() {
    super.initState();
    SafeBoot.instance.safeMode.addListener(_reload);
    SafeBoot.instance.restartRequired.addListener(_reload);
    teachNeuraRouteObserver.addListener(_onTopRoute);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  /// A check-in can also be saved from a pinned step or a tab, so read again
  /// whenever this page comes back to the front.
  void _onTopRoute(Route<dynamic> top) {
    if (identical(top, _route)) unawaited(Future<void>.microtask(_load));
  }

  @override
  void dispose() {
    _epoch++;
    teachNeuraRouteObserver.removeListener(_onTopRoute);
    SafeBoot.instance.safeMode.removeListener(_reload);
    SafeBoot.instance.restartRequired.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    if (!mounted) return;
    final epoch = ++_epoch;
    if (!_historyAllowed) {
      if (mounted) {
        setState(() {
          _summary = null;
          _unavailable = true;
          _readFailed = false;
        });
      }
      return;
    }
    try {
      final entries = await (widget.load ?? MoodStore.instance.getAll).call();
      if (!mounted || epoch != _epoch || !_historyAllowed) return;
      final now = widget.now?.call() ?? DateTime.now();
      setState(() {
        _summary = WellnessTodaySummary.from(entries, now);
        _unavailable = false;
        _readFailed = false;
      });
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _summary = null;
        _unavailable = false;
        _readFailed = true;
      });
    }
  }

  Future<void> _open(WidgetBuilder builder, String name) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: builder,
      settings: RouteSettings(name: name),
    ));
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summary;
    final checkedIn = summary?.checkedInToday ?? false;

    return Card(
      key: const ValueKey<String>('wellness-today-card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Your wellness today', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(_headline(summary)),
            if (summary != null && summary.weekCount > 0) ...<Widget>[
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  _Stat(
                    icon: Icons.local_fire_department_outlined,
                    value: '${summary.streakDays}',
                    label: summary.streakDays == 1
                        ? 'day in a row'
                        : 'days in a row',
                  ),
                  _Stat(
                    icon: Icons.event_available_outlined,
                    value: '${summary.weekCount}',
                    label: summary.weekCount == 1
                        ? 'check-in this week'
                        : 'check-ins this week',
                  ),
                  if (summary.weekMoodAverage != null)
                    _Stat(
                      icon: Icons.favorite_border,
                      value: summary.weekMoodAverage!.toStringAsFixed(1),
                      label: 'average mood out of 10',
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: const ValueKey<String>('wellness-today-check-in'),
                  onPressed: () => _open(
                    widget.checkInBuilder ?? (_) => const MoodCheckInScreen(),
                    '/care/mood-check-in',
                  ),
                  icon: const Icon(Icons.favorite_border),
                  label: Text(checkedIn ? 'Check in again' : 'Check in now'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey<String>('wellness-today-guided'),
                  onPressed: () => _open(
                    widget.guidedBuilder ?? (_) => const GuidedCheckInScreen(),
                    '/care/guided-check-in',
                  ),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Check in with Neura'),
                ),
                if (summary != null && summary.weekCount > 0)
                  OutlinedButton.icon(
                    onPressed: () => _open(
                      widget.historyBuilder ?? (_) => const MoodHistoryScreen(),
                      '/care/mood-history',
                    ),
                    icon: const Icon(Icons.timeline),
                    label: const Text('See my history'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey<String>('wellness-today-practices'),
                  onPressed: () => _open(
                    widget.practicesBuilder ??
                        (_) => const WellnessPracticesScreen(),
                    '/practices',
                  ),
                  icon: const Icon(Icons.spa_outlined),
                  label: const Text('Open practices'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _headline(WellnessTodaySummary? summary) {
    if (_unavailable) {
      return 'Your check-in history stays hidden here right now. You can '
          'still check in, settle, or talk with Neura.';
    }
    if (_readFailed) {
      return 'Neura could not read your check-ins just now. You can still '
          'check in.';
    }
    if (summary == null) return 'Loading your check-ins…';
    if (summary.checkedInToday) {
      return 'You checked in today. Nice work looking after yourself.';
    }
    if (summary.streakDays > 0) {
      return 'A quick check-in keeps your streak going. It takes under a '
          'minute.';
    }
    return 'How are you, really? A quick check-in takes under a minute.';
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '$value $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 20, color: scheme.primary),
            const SizedBox(width: 8),
            Text(
              value,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
      ),
    );
  }
}
