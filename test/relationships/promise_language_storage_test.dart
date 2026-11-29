import 'dart:convert';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import '../helpers/synthetic_device_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/relationships/models/neura_promise.dart';
import 'package:neuro_companion/relationships/services/promise_service.dart';

class _Scheduler implements PromiseReminderScheduler {
  int schedules = 0;
  @override
  Future<void> schedulePromiseReminder(
      {required String promiseId,
      required String description,
      required DateTime dueAt}) async {
    schedules++;
  }

  @override
  Future<void> cancelPromiseReminder(String promiseId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await resetSyntheticDeviceKey();
  });
  const texts = [
    "I'll call my sister tomorrow.",
    'Voy a llamar a mi hermana mañana.',
    'Chiamerò mia sorella domani.',
    'Ich werde morgen meine Schwester anrufen.',
    'Je vais appeler ma sœur demain.'
  ];
  for (var i = 0; i < NeuraLanguage.values.length; i++) {
    final language = NeuraLanguage.values[i];
    final text = texts[i];
    test('original ${language.code} text survives storage, edits and status',
        () async {
      final scheduler = _Scheduler();
      final service = PromiseService.forTesting(scheduler: scheduler);
      final created =
          await service.create(description: text, sourceLanguage: language);
      final roundTrip = NeuraPromise.fromJson(created.toJson());
      expect(roundTrip.description, text);
      expect(roundTrip.sourceLanguageCode, language.code);
      expect(roundTrip.dueAt, isNull);
      await service.update(created.id, description: '$text ');
      await service.updateStatus(created.id, PromiseStatus.dropped);
      final stored = (await service.all()).single;
      expect(stored.sourceLanguageCode, language.code);
      expect(stored.status, PromiseStatus.dropped);
      expect(scheduler.schedules, 0);
    });
    test('expired ${language.code} save cannot enter persistence', () async {
      final scheduler = _Scheduler();
      final service = PromiseService.forTesting(scheduler: scheduler);
      final expires = DateTime.utc(2030, 1, 1, 0, 1);
      var now = expires.subtract(const Duration(seconds: 1));
      final saving = service.create(
          description: text,
          sourceLanguage: language,
          stillAllowed: () => now.isBefore(expires));
      now = expires;
      await expectLater(saving, throwsStateError);
      expect(
          (await SharedPreferences.getInstance()).containsKey('neura_promises'),
          isFalse);
      expect(scheduler.schedules, 0);
    });
  }
  test('legacy commitments migrate in place with the exact wording and ID',
      () async {
    const key = 'neura_promises';
    const phrase = 'Synthetic prior commitment';
    final record = NeuraPromise(
        id: 'fictional-1', description: phrase, createdAt: DateTime.utc(2026));
    final prefs = NeuraPrefsCache.prefs;
    await prefs.setString(key, jsonEncode([record.toJson()]));
    final service = PromiseService.forTesting(scheduler: _Scheduler());
    final result = await service.openPromises();
    expect(result.single.id, record.id);
    expect(result.single.description, phrase);
    expect(prefs.getString(key), isNot(contains(phrase)));
    final reopened = PromiseService.forTesting(scheduler: _Scheduler());
    expect((await reopened.openPromises()).single.description, phrase);
  });

  test('legacy and unknown language metadata remain unknown', () {
    final legacy = NeuraPromise(
        id: 'fictional-id',
        description: 'A fictional promise',
        createdAt: DateTime.utc(2030));
    expect(legacy.toJson().containsKey('sourceLanguageCode'), isFalse);
    expect(NeuraPromise.fromJson(legacy.toJson()).sourceLanguageCode, isNull);
    expect(
        NeuraPromise.fromJson({...legacy.toJson(), 'sourceLanguageCode': 'pt'})
            .sourceLanguageCode,
        isNull);
  });
}
