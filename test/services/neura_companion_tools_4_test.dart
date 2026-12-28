import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/care/models/trusted_contact.dart';
import 'package:neuro_companion/modules/chat/neura_unsent_letter_screen.dart';
import 'package:neuro_companion/modules/mood/mood_models.dart';
import 'package:neuro_companion/mood/services/neura_mood_patterns.dart';
import 'package:neuro_companion/mood/services/neura_mood_weather.dart';
import 'package:neuro_companion/mood/services/neura_week_melody.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/emotion_analysis_service.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/neura_break_buddy.dart';
import 'package:neuro_companion/services/neura_daily_question.dart';
import 'package:neuro_companion/services/neura_future_notes.dart';
import 'package:neuro_companion/services/neura_reach_out.dart';
import 'package:neuro_companion/services/neura_sealed_store.dart';
import 'package:neuro_companion/services/neura_time_capsules.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_secure_storage.dart';

Future<String> _seal(Map<String, dynamic> json) async =>
    'sealed:${base64Encode(utf8.encode(jsonEncode(json)))}';
Future<Map<String, dynamic>> _open(String blob) async =>
    jsonDecode(utf8.decode(base64Decode(blob.substring('sealed:'.length))))
        as Map<String, dynamic>;

NeuraSealedStore _store(String key) =>
    NeuraSealedStore(key, encrypt: _seal, decrypt: _open);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    installFakeSecureStorage();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.clear();
  });

  group('what lifts you', () {
    final now = DateTime(2026, 11, 20, 20);

    test('needs enough check-ins', () {
      final few = [
        for (var i = 0; i < 10; i++)
          MoodEntry(
            timestamp: now.subtract(Duration(days: i)),
            mood0to10: 5,
            note: '',
          ),
      ];
      expect(NeuraMoodPatterns.find(few, now), isEmpty);
    });

    test('finds sleep and word patterns in plain language', () {
      final entries = [
        for (var i = 0; i < 20; i++)
          MoodEntry(
            timestamp: now.subtract(Duration(days: i, hours: i.isEven ? 0 : 9)),
            mood0to10: i.isEven ? 8 : 4,
            note: i.isEven ? 'long walk with Max' : 'stuck inside',
            sleepHours: i.isEven ? 8 : 5,
          ),
      ];
      final found = NeuraMoodPatterns.find(entries, now).map((p) => p.text);
      expect(
        found,
        contains('Your mood averages 4 points higher after 7 or more hours '
            'of sleep.'),
      );
      expect(found.any((t) => t.contains('"walk"')), isTrue);
    });
  });

  test('the week melody is a valid mono WAV, longer with more check-ins', () {
    MoodEntry e(int mood, int day) => MoodEntry(
          timestamp: DateTime(2026, 11, 16 + day, 9),
          mood0to10: mood,
          note: '',
        );
    final one = NeuraWeekMelody.wavFor([e(5, 0)]);
    final three = NeuraWeekMelody.wavFor([e(2, 0), e(9, 1), e(6, 2)]);
    expect(String.fromCharCodes(one.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(one.sublist(8, 12)), 'WAVE');
    final header = ByteData.sublistView(one);
    expect(header.getUint16(22, Endian.little), 1); // mono
    expect(header.getUint32(24, Endian.little), NeuraWeekMelody.sampleRate);
    expect(three.length, greaterThan(one.length));
    expect(NeuraWeekMelody.frequencyFor(10),
        greaterThan(NeuraWeekMelody.frequencyFor(0)));
  });

  test('the daily question is stable for a day and answers go to the journal',
      () async {
    final day = DateTime(2026, 11, 20, 9);
    expect(NeuraDailyQuestion.questionFor(day),
        NeuraDailyQuestion.questionFor(day.add(const Duration(hours: 10))));
    expect(
      NeuraDailyQuestion.questionFor(day),
      isNot(NeuraDailyQuestion.questionFor(day.add(const Duration(days: 1)))),
    );
    final daily = NeuraDailyQuestion(now: () => day);
    expect(await daily.offer(), isNull); // Off by default.
    await daily.setEnabled(true);
    expect(await daily.offer(), NeuraDailyQuestion.questionFor(day));
    expect(await daily.offer(), isNull); // Once a day.
    await daily.answer('Dinner with my sister.');
    final entry =
        await LocalJournalStore().findById('daily_question_2026-11-20');
    expect(entry?.content, endsWith('Dinner with my sister.'));
    expect(entry?.content, startsWith(NeuraDailyQuestion.questionFor(day)));
  });

  test('time capsules stay sealed until their day', () async {
    var now = DateTime(2026, 11, 20, 9);
    final capsules = NeuraTimeCapsules(
      store: _store('test.capsules'),
      now: () => now,
    );
    expect(
      () => capsules.seal('Too soon', now),
      throwsArgumentError,
    );
    final capsule =
        await capsules.seal('Hello from November', DateTime(2026, 12, 25));
    expect(
      NeuraPrefsCache.prefs.getString('test.capsules'),
      isNot(contains('November')),
    );
    expect(await capsules.ready(), isNull);
    expect(await capsules.open(capsule.id), isNull);
    now = DateTime(2026, 12, 25, 8);
    expect((await capsules.ready())?.id, capsule.id);
    expect(await capsules.open(capsule.id), 'Hello from November');
    expect(await capsules.ready(), isNull);
    expect((await capsules.list()).single.opened, isTrue);
  });

  test('reach-out nudges only after a heavy week, to friends, with a rest', () {
    final friend = TrustedContact(
      id: '1',
      name: 'Sam Lee',
      relationship: 'friend',
      phoneNumber: '',
      isEmergency: false,
      isProfessional: false,
      notes: '',
    );
    final therapist = TrustedContact(
      id: '2',
      name: 'Dr. Ray',
      relationship: 'therapist',
      phoneNumber: '',
      isEmergency: false,
      isProfessional: true,
      notes: '',
    );
    final now = DateTime(2026, 11, 20);
    expect(
      NeuraReachOut.suggest(
        contacts: [friend, therapist],
        weather: NeuraMoodWeather.rain,
        now: now,
      ),
      friend,
    );
    expect(
      NeuraReachOut.suggest(
        contacts: [friend],
        weather: NeuraMoodWeather.clear,
        now: now,
      ),
      isNull,
    );
    expect(
      NeuraReachOut.suggest(
        contacts: [therapist],
        weather: NeuraMoodWeather.rain,
        now: now,
      ),
      isNull,
    );
    expect(
      NeuraReachOut.suggest(
        contacts: [friend],
        weather: NeuraMoodWeather.overcast,
        now: now,
        lastNudge: now.subtract(const Duration(days: 2)),
      ),
      isNull,
    );
    expect(NeuraReachOut.starters('Sam Lee').first, startsWith('Hey Sam,'));
  });

  test('the break buddy counts foreground time and can be snoozed', () {
    final previous = SafeBoot.instance.safeMode.value;
    SafeBoot.instance.safeMode.value = false;
    addTearDown(() => SafeBoot.instance.safeMode.value = previous);
    final buddy = NeuraBreakBuddy.forTesting();
    buddy.advance(const Duration(minutes: 49));
    expect(buddy.due.value, isFalse);
    buddy.advance(const Duration(minutes: 1));
    expect(buddy.due.value, isTrue);
    buddy.later();
    buddy.advance(const Duration(minutes: 19));
    expect(buddy.due.value, isFalse);
    buddy.advance(const Duration(minutes: 1));
    expect(buddy.due.value, isTrue);
    buddy.tookBreak();
    buddy.advance(const Duration(minutes: 30));
    expect(buddy.due.value, isFalse);
  });

  test('kind words are recognized and come first on a self-critical day',
      () async {
    expect(
      NeuraFutureNotes.complimentFrom('Kind words: Ana said I lit up the room'),
      'Ana said I lit up the room',
    );
    expect(NeuraFutureNotes.complimentFrom('I got a compliment today'), isNull);
    var now = DateTime(2026, 11, 1);
    final notes =
        NeuraFutureNotes(encrypt: _seal, decrypt: _open, now: () => now);
    await notes.add('You can do hard things.');
    await notes.add('Ana: you lit up the room',
        kind: FutureNoteKind.compliment);
    now = now.add(const Duration(days: 2));
    final offered = await notes.offerFor(
      const EmotionRead(primary: 'shame', intensity: 0.8),
    );
    expect(offered?.kind, FutureNoteKind.compliment);
  });

  test('unsent letters can be kept sealed and deleted', () async {
    final letters = NeuraUnsentLetters(store: _store('test.letters'));
    await letters.keep(to: 'Dad', text: 'I wish we had talked more.');
    expect(
      NeuraPrefsCache.prefs.getString('test.letters'),
      isNot(contains('talked')),
    );
    final kept = await letters.list();
    expect(kept.single['to'], 'Dad');
    await letters.delete('${kept.single['id']}');
    expect(await letters.list(), isEmpty);
  });

  testWidgets('letting a letter go keeps nothing; crisis words get support',
      (tester) async {
    final letters = NeuraUnsentLetters(store: _store('test.letters.ui'));
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: NeuraUnsentLetterScreen(letters: letters),
    ));
    await tester.enterText(
      find.byKey(const Key('unsent-letter-text')),
      'You hurt me and I am finally done carrying it.',
    );
    await tester.tap(find.byKey(const Key('unsent-let-go')));
    await tester.pumpAndSettle();
    expect(find.text('Let go. Nothing was kept.'), findsOneWidget);
    expect(await letters.list(), isEmpty);

    await tester.enterText(
      find.byKey(const Key('unsent-letter-text')),
      'I want to kill myself.',
    );
    await tester.tap(find.byKey(const Key('unsent-let-go')));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('You deserve support right now'), findsOneWidget);
  });
}
