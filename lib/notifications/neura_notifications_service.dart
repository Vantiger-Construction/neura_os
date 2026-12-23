import 'dart:async';
import '../profiles/local_profile_service.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../modules/core/app_log.dart';
import '../planner/neura_planner_entry.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_error_pipeline.dart';
import 'neura_notifications_prefs.dart';

/// Opt-in Windows toast notifications for three existing app-open-gated
/// signals ([WeeklySummaristService], [LegacyDeadmanService]) plus a daily
/// mood check-in reminder -- the one genuinely new schedule this adds.
///
/// Confirmed via a throwaway boot-time spike that Windows toasts render on
/// this unpackaged build without MSIX packaging or a Start Menu shortcut
/// (init + show both completed with no exception). Per the plugin's own
/// docs, [cancelAll]/[cancel] on already-*delivered* notifications is a
/// documented no-op without package identity -- this only matters for
/// pulling back a toast already shown, not for stopping future ones, which
/// is handled by gating every call behind the live pref value.
///
/// Daily nudge scheduling deliberately avoids adding a timezone-detection
/// dependency: it converts the desired local wall-clock time to a UTC
/// instant using the platform's own [DateTime.timeZoneOffset] (always
/// correct) rather than looking up the device's IANA timezone name. The
/// tradeoff is the repeat anchor drifts by an hour across a DST transition
/// -- acceptable for a beta reminder feature.
class NeuraNotificationsService {
  NeuraNotificationsService._({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin {
    SafeBoot.instance.safeMode.addListener(_onSafeModeChanged);
    SafeBoot.instance.restartRequired.addListener(_onSafeModeChanged);
    NeuraErrorPipeline.instance.fatalError.addListener(_onSafeModeChanged);
  }
  @visibleForTesting
  NeuraNotificationsService.forTesting(FlutterLocalNotificationsPlugin plugin)
      : this._(plugin: plugin);
  static final NeuraNotificationsService instance =
      NeuraNotificationsService._();

  static const _weeklyReviewId = 1001;
  static const _legacyOverdueId = 1002;
  static const _dailyMoodNudgeId = 1003;

  /// Deterministic per-promise notification id derived from the promise's
  /// uuid, so the same promise always maps to the same id across app
  /// restarts (required to cancel a specific reminder later) without
  /// persisting a separate id table. A plain FNV-1a hash is used instead of
  /// [String.hashCode] because Dart does not guarantee the latter is stable
  /// across SDK versions.
  static int _promiseReminderId(String promiseId) {
    var hash = 0x811c9dc5;
    for (final unit in promiseId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final id = hash & 0x7FFFFFFF;
    return id < 10000 ? id + 10000 : id;
  }

  /// Planner entries use the same stable hash in their own namespace.
  static int _plannerReminderId(String entryId) =>
      _promiseReminderId('planner:$entryId');

  FlutterLocalNotificationsPlugin? _plugin;
  bool _initialized = false;
  bool _available = false;
  int _safetyGeneration = 0;
  bool get platformSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get deliveryAllowed =>
      platformSupported &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      NeuraErrorPipeline.instance.fatalError.value == null &&
      !LocalProfileService.instance.enabled;

  Future<void> init() => _initialize();

  Future<void> _initialize({bool allowInSafeMode = false}) async {
    if (!platformSupported) return;
    if (!allowInSafeMode && !deliveryAllowed) return;
    if (_initialized) return;
    final generation = _safetyGeneration;
    try {
      tz_data.initializeTimeZones();
      final plugin = _plugin ??= FlutterLocalNotificationsPlugin();
      final ok = await plugin.initialize(
        settings: const InitializationSettings(
          windows: WindowsInitializationSettings(
            appName: 'Neura',
            appUserModelId: 'Neura.NeuraCompanion.Beta',
            guid: 'a1b2c3d4-e5f6-4789-a1b2-c3d4e5f6a7b8',
          ),
        ),
      );
      _available = ok ?? false;
      if (!allowInSafeMode &&
          (!deliveryAllowed || generation != _safetyGeneration) &&
          _available) {
        await plugin.cancelAll();
      }
      _initialized = _available;
    } catch (e, st) {
      _initialized = false;
      _available = false;
      await AppLog.instance.caught('notifications_init_failed', e, st);
    }
  }

  Future<void> showWeeklyReviewReadyNotification() async {
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.weeklyReviewReadyEnabled) {
      return;
    }
    if (!await _ready()) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.weeklyReviewReadyEnabled) {
      return;
    }
    await _showSafely(
      _weeklyReviewId,
      'Your weekly review is ready',
      'Neura put together this week\'s reflection -- take a look when you have a moment.',
    );
  }

  Future<void> showLegacyOverdueNotification() async {
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.legacyOverdueEnabled) {
      return;
    }
    if (!await _ready()) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.legacyOverdueEnabled) {
      return;
    }
    await _showSafely(
      _legacyOverdueId,
      'Legacy Guard check-in overdue',
      'It\'s been a while since your last check-in. Open Neura to confirm you\'re okay.',
    );
  }

  Future<void> _showSafely(int id, String title, String body) async {
    if (!deliveryAllowed) return;
    final plugin = _plugin;
    if (plugin == null) return;
    try {
      await plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(),
      );
    } catch (e, st) {
      await AppLog.instance.caught('notifications_show_failed', e, st);
    }
  }

  Future<void> scheduleDailyMoodNudge(TimeOfDay at) async {
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.dailyMoodNudgeEnabled) {
      return;
    }
    if (!await _ready()) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.dailyMoodNudgeEnabled) {
      return;
    }
    try {
      final now = DateTime.now();
      var next = DateTime(now.year, now.month, now.day, at.hour, at.minute);
      if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
      final scheduled = tz.TZDateTime.from(next.toUtc(), tz.UTC);
      if (!deliveryAllowed) return;

      await _plugin!.zonedSchedule(
        id: _dailyMoodNudgeId,
        title: 'How are you feeling today?',
        body: 'A quick mood check-in with Neura only takes a few seconds.',
        scheduledDate: scheduled,
        notificationDetails: const NotificationDetails(),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } catch (e, st) {
      await AppLog.instance.caught('notifications_schedule_failed', e, st);
    }
  }

  Future<void> cancelDailyMoodNudge() async {
    final plugin = _plugin;
    if (!_available || plugin == null) return;
    try {
      await plugin.cancel(id: _dailyMoodNudgeId);
    } catch (e, st) {
      await AppLog.instance.caught('notifications_cancel_failed', e, st);
    }
  }

  /// Schedules a one-time reminder for a promise's due date. Scheduling
  /// again for the same [promiseId] (e.g. after the due date changes)
  /// replaces the previous schedule, matching the existing
  /// [scheduleDailyMoodNudge] re-scheduling behavior. A [dueAt] that has
  /// already passed is silently skipped rather than firing immediately.
  Future<void> schedulePromiseReminder({
    required String promiseId,
    required String description,
    required DateTime dueAt,
  }) async {
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.promiseReminderEnabled) {
      return;
    }
    if (!await _ready()) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.promiseReminderEnabled) {
      return;
    }
    if (!dueAt.isAfter(DateTime.now())) return;
    try {
      final scheduled = tz.TZDateTime.from(dueAt.toUtc(), tz.UTC);
      if (!deliveryAllowed) return;
      await _plugin!.zonedSchedule(
        id: _promiseReminderId(promiseId),
        title: 'A promise is due',
        body: description,
        scheduledDate: scheduled,
        notificationDetails: const NotificationDetails(),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    } catch (e, st) {
      await AppLog.instance.caught('notifications_schedule_failed', e, st);
    }
  }

  Future<void> cancelPromiseReminder(String promiseId) async {
    final plugin = _plugin;
    if (!_available || plugin == null) return;
    try {
      await plugin.cancel(id: _promiseReminderId(promiseId));
    } catch (e, st) {
      await AppLog.instance.caught('notifications_cancel_failed', e, st);
    }
  }

  /// Schedules the one reminder a planner entry may have. Scheduling again
  /// for the same [entryId] replaces it; a time already passed is skipped.
  Future<void> schedulePlannerReminder({
    required String entryId,
    required NeuraPlannerKind kind,
    required String title,
    required DateTime at,
  }) async {
    bool enabled() => NeuraNotificationsPrefsController
        .instance.prefs.value.plannerReminderEnabled;
    if (!enabled()) return;
    if (!await _ready()) return;
    if (!enabled()) return;
    if (!at.isAfter(DateTime.now())) return;
    try {
      final scheduled = tz.TZDateTime.from(at.toUtc(), tz.UTC);
      if (!deliveryAllowed) return;
      await _plugin!.zonedSchedule(
        id: _plannerReminderId(entryId),
        title: switch (kind) {
          NeuraPlannerKind.appointment => 'Appointment',
          NeuraPlannerKind.bill => 'A bill is due',
          NeuraPlannerKind.event => 'Coming up',
          NeuraPlannerKind.note => 'A note for today',
        },
        body: title,
        scheduledDate: scheduled,
        notificationDetails: const NotificationDetails(),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    } catch (e, st) {
      await AppLog.instance.caught('notifications_schedule_failed', e, st);
    }
  }

  Future<void> cancelPlannerReminder(String entryId) async {
    final plugin = _plugin;
    if (!_available || plugin == null) return;
    try {
      await plugin.cancel(id: _plannerReminderId(entryId));
    } catch (e, st) {
      await AppLog.instance.caught('notifications_cancel_failed', e, st);
    }
  }

  Future<void> cancelAll() async {
    final plugin = _plugin;
    if (!_available || plugin == null) return;
    try {
      await plugin.cancelAll();
    } catch (e, st) {
      await AppLog.instance.caught('notifications_cancel_all_failed', e, st);
    }
  }

  /// Safe Mode may start after a prior normal launch left a repeating OS
  /// reminder behind. Initialize only the cancellation backend, then remove
  /// every Neura schedule; delivery remains blocked by [deliveryAllowed].
  Future<void> cancelAllForSafeMode() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (!_initialized || !_available) {
      _initialized = false;
      await _initialize(allowInSafeMode: true);
    }
    if (!_available) {
      throw StateError(
        'The notification platform is unavailable; Safe Mode could not '
        'verify removal of scheduled reminders.',
      );
    }
    await _plugin!.cancelAll();
  }

  /// Wipe-specific cancellation that preserves the normal no-op behavior when
  /// notifications were never scheduled, but lets a platform deletion
  /// failure propagate so the wipe cannot claim full success. Initialization
  /// is attempted even in Safe Mode because a prior launch may have left an
  /// OS-level repeating schedule behind.
  Future<void> cancelAllForDataWipe() async {
    // This build only configures/schedules Windows notifications. Other
    // platforms therefore cannot have a Neura-owned OS schedule to remove.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (!_initialized || !_available) {
      _initialized = false;
      await _initialize(allowInSafeMode: true);
    }
    if (!_available) {
      throw StateError(
        'The notification platform is unavailable; scheduled reminders could not be verified as removed.',
      );
    }
    await _plugin!.cancelAll();
  }

  Future<bool> _ready() async {
    if (!deliveryAllowed) return false;
    final generation = _safetyGeneration;
    if (!_initialized) await init();
    return generation == _safetyGeneration && deliveryAllowed && _available;
  }

  void _onSafeModeChanged() {
    _safetyGeneration++;
    if (!deliveryAllowed) {
      unawaited(cancelAll().catchError((_) {}));
    }
  }

  @visibleForTesting
  void dispose() {
    SafeBoot.instance.safeMode.removeListener(_onSafeModeChanged);
    SafeBoot.instance.restartRequired.removeListener(_onSafeModeChanged);
    NeuraErrorPipeline.instance.fatalError.removeListener(_onSafeModeChanged);
  }
}
