import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_prefs_cache.dart';
import 'companion_care_models.dart';
import 'companion_locale.dart';
import 'companion_privacy.dart';

abstract interface class CompanionFollowupDelivery {
  Future<void> sync(CompanionFollowup followup,
      {required bool Function() current});
  Future<void> cancel(String id);
}

/// One explicitly requested, generic OS notification. Personal topic text never
/// enters the notification database, payload, system tray or logs. No callbacks
/// open a microphone, decrypt records or start a conversation.
class CompanionFollowupNotifications implements CompanionFollowupDelivery {
  CompanionFollowupNotifications({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin() {
    SafeBoot.instance.safeMode.addListener(_boundary);
    SafeBoot.instance.restartRequired.addListener(_boundary);
    LocalProfileService.instance.addListener(_boundary);
    CompanionPrivacy.active.addListener(_boundary);
  }
  static final instance = CompanionFollowupNotifications();
  static const usedKey = 'neura.care.notifications.used.v1';
  static bool _suspended = false;
  static final _active = <Future<void>>{};
  @visibleForTesting
  static void resetWipeForTesting() {
    if (_active.isNotEmpty) throw StateError('Notifications are pending.');
    _suspended = false;
  }

  static void suspendForDataWipe() {
    _suspended = true;
    instance._epoch++;
  }

  static Future<void> drainForDataWipe() =>
      Future.wait(_active.toList()).timeout(const Duration(seconds: 30));
  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;
  Future<void>? _initializing;
  int _epoch = 0;
  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.android);
  bool get _allowed =>
      !_suspended &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !LocalProfileService.instance.enabled &&
      !CompanionPrivacy.active.value;
  static int notificationId(String id) {
    var hash = 0x811c9dc5;
    for (final unit in id.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 2000000000 + hash % 100000000;
  }

  Future<void> _track(Future<void> Function() work) {
    final future = Future<void>.sync(work);
    final drain =
        future.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _active.add(drain);
    unawaited(drain.whenComplete(() => _active.remove(drain)));
    return future;
  }

  Future<void> _init() async {
    if (_ready || !supported) return;
    if (_initializing != null) return _initializing;
    final future = () async {
      tz_data.initializeTimeZones();
      final ok = await _plugin.initialize(
          settings: const InitializationSettings(
              android: AndroidInitializationSettings('neura_notification'),
              windows: WindowsInitializationSettings(
                  appName: 'Neura',
                  appUserModelId: 'Neura.NeuraCompanion.Beta',
                  guid: 'a1b2c3d4-e5f6-4789-a1b2-c3d4e5f6a7b8')));
      if (ok != true) throw StateError('Notification setup unconfirmed.');
      _ready = true;
    }();
    _initializing = future;
    try {
      await future;
    } finally {
      _initializing = null;
    }
  }

  @override
  Future<void> sync(CompanionFollowup followup,
          {required bool Function() current}) =>
      _track(() async {
        if (!followup.notify || followup.done) {
          await cancel(followup.id);
          return;
        }
        if (!supported || !_allowed || !current()) {
          throw StateError('Notification unavailable.');
        }
        final epoch = _epoch;
        bool admitted() => _allowed && current() && epoch == _epoch;
        // Marker precedes platform work, allowing cleanup after a process crash.
        if (!await NeuraPrefsCache.prefs.setBool(usedKey, true)) {
          throw StateError('Notification registration unconfirmed.');
        }
        if (!admitted()) throw StateError('Notification approval expired.');
        await _init();
        if (!admitted()) throw StateError('Notification approval expired.');
        if (defaultTargetPlatform == TargetPlatform.android) {
          final allowed = await _plugin
              .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission();
          if (allowed != true) {
            throw StateError('Notification permission was not granted.');
          }
        }
        if (!admitted() || !followup.dueAt.isAfter(DateTime.now())) {
          throw StateError('Notification approval expired.');
        }
        await _plugin.zonedSchedule(
            id: notificationId(followup.id),
            title: ct('A follow-up you chose'),
            body:
                ct('Open Neura and review your follow-ups when you are ready.'),
            scheduledDate: tz.TZDateTime.from(followup.dueAt.toUtc(), tz.UTC),
            notificationDetails: const NotificationDetails(
                android: AndroidNotificationDetails(
                    'neura_followups', 'Neura follow-ups',
                    channelDescription: 'Optional follow-ups chosen by you',
                    importance: Importance.defaultImportance,
                    priority: Priority.defaultPriority)),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
        if (!admitted()) {
          await _plugin.cancel(id: notificationId(followup.id));
          throw StateError('Notification approval expired.');
        }
      });
  @override
  Future<void> cancel(String id) async {
    if (!supported ||
        NeuraPrefsCache.prefsOrNull?.containsKey(usedKey) != true) {
      return;
    }
    await _init();
    await _plugin.cancel(id: notificationId(id));
  }

  Future<void> cancelAll() => _track(() async {
        if (!supported ||
            NeuraPrefsCache.prefsOrNull?.containsKey(usedKey) != true) {
          return;
        }
        await _init();
        await _plugin.cancelAll();
      });
  void _boundary() {
    _epoch++;
    if (!_allowed) {
      unawaited(cancelAll().catchError((_) {}));
    }
  }

  Future<void> startupSafetyCleanup() async {
    if (!_allowed) await cancelAll();
  }

  @visibleForTesting
  void dispose() {
    SafeBoot.instance.safeMode.removeListener(_boundary);
    SafeBoot.instance.restartRequired.removeListener(_boundary);
    LocalProfileService.instance.removeListener(_boundary);
    CompanionPrivacy.active.removeListener(_boundary);
  }
}
