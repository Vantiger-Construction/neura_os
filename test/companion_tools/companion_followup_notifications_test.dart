import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/companion_tools/companion_followup_notifications.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final calls = <MethodCall>[];
  Completer<void>? pending;
  late CompanionFollowupNotifications notifications;
  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    CompanionPrivacy.reveal();
    await NeuraPrefsCache.prefs.remove(CompanionFollowupNotifications.usedKey);
    calls.clear();
    pending = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      if (call.method == 'zonedSchedule') await pending?.future;
      return switch (call.method) {
        'initialize' || 'requestNotificationsPermission' => true,
        _ => null
      };
    });
    notifications = CompanionFollowupNotifications();
  });
  tearDown(() async {
    pending?.complete();
    await CompanionFollowupNotifications.drainForDataWipe();
    notifications.dispose();
    CompanionPrivacy.reveal();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });
  CompanionFollowup followup() => CompanionFollowup(
      id: 'fictional-id',
      topic: 'Private fictional meeting with Avery',
      dueAt: DateTime.now().add(const Duration(days: 1)),
      notify: true);
  test(
      'no platform initialization until an explicit notification request; payload omits the topic',
      () async {
    await notifications.startupSafetyCleanup();
    expect(calls, isEmpty);
    await notifications.sync(followup(), current: () => true);
    final scheduled = calls.singleWhere((c) => c.method == 'zonedSchedule');
    expect('${scheduled.arguments}', isNot(contains('Private fictional')));
    expect('${scheduled.arguments}', isNot(contains('Avery')));
    expect(
        calls.any((c) => c.method == 'requestNotificationsPermission'), isTrue);
    await notifications.cancel('fictional-id');
    expect(calls.last.method, 'cancel');
  });
  test(
      'a malformed cleanup marker still cancels schedules without requesting permission',
      () async {
    await NeuraPrefsCache.prefs
        .setString(CompanionFollowupNotifications.usedKey, 'malformed');
    await notifications.cancelAll();
    expect(calls.any((c) => c.method == 'cancelAll'), isTrue);
    expect(calls.any((c) => c.method == 'requestNotificationsPermission'),
        isFalse);
  });
  test('revocation while the platform schedules removes a late schedule',
      () async {
    pending = Completer<void>();
    var current = true;
    final operation = notifications.sync(followup(), current: () => current);
    final checked = expectLater(operation, throwsStateError);
    for (var i = 0;
        i < 100 && !calls.any((c) => c.method == 'zonedSchedule');
        i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(calls.any((c) => c.method == 'zonedSchedule'), isTrue);
    current = false;
    CompanionPrivacy.hide();
    pending!.complete();
    pending = null;
    await checked;
    await CompanionFollowupNotifications.drainForDataWipe();
    expect(calls.any((c) => c.method == 'cancelAll'), isTrue);
    expect(calls.last.method, 'cancel');
  });
}
