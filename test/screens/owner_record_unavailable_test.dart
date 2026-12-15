import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/record_migration_revocation.dart';
import 'package:neuro_companion/dreams/screens/dream_show2_screen.dart';
import 'package:neuro_companion/dreams/screens/dream_theater_screen.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/models/journal_entry.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/screens/dream_journal_calendar_screen.dart';
import 'package:neuro_companion/screens/dream_visualizer_screen.dart';
import 'package:neuro_companion/screens/journal_prompt_screen.dart';
import 'package:neuro_companion/screens/monthly_dream_show_screen.dart';
import 'package:neuro_companion/screens/voice_journal_screen.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/voice_journal_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/weekly/widgets/weekly_life_snapshot_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HeldJournal extends LocalJournalStore {
  final result = Completer<JournalEntry?>();
  int reads = 0;

  @override
  Future<JournalEntry?> findJournalPromptForDate(DateTime time) {
    reads++;
    return result.future;
  }
}

class _History extends LocalJournalStore {
  @override
  Future<JournalEntry?> findJournalPromptForDate(DateTime time) async => null;
  @override
  Future<List<JournalEntry>> findJournalPromptEntries() async => [
        for (var i = 1; i <= 10; i++)
          JournalEntry(
            id: 'synthetic_$i',
            timestamp: DateTime.utc(2026, 1, i),
            content:
                'Prompt:\nPrivate prompt $i\n\nResponse:\nSynthetic answer',
          ),
      ];
}

class _SilentInput implements VoiceJournalService {
  @override
  final ValueNotifier<bool> recording = ValueNotifier<bool>(false);
  @override
  bool get isListening => false;
  @override
  Stream<String> get transcriptStream => const Stream.empty();
  @override
  Stream<String> get statusStream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> dispose() async => recording.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });

  setUp(() async {
    await NeuraPrefsCache.prefs.clear();
  });

  final screens = <String, Widget Function()>{
    'calendar': () => const DreamJournalCalendarScreen(),
    'visualizer': () => const DreamVisualizerScreen(),
    'dream show': () => const DreamShow2Screen(),
    'monthly show': () => const MonthlyDreamShowScreen(),
    'theater': () => const DreamTheaterScreen(),
    'prompt': () => const JournalPromptScreen(),
    'voice journal': () => VoiceJournalScreen(service: _SilentInput()),
    'weekly snapshot': () => const Scaffold(body: WeeklyLifeSnapshotCard()),
  };

  for (final screen in screens.entries) {
    testWidgets(
        '${screen.key} distinguishes pending records from an empty list',
        (tester) async {
      final prefs = NeuraPrefsCache.prefs;
      await prefs.setStringList(
          LocalJournalStore.legacyStorageKey, ['synthetic private text']);
      await prefs.setString(
          DreamService.legacyStorageKey, 'synthetic private text');
      await prefs.setString(
          DreamThemeService.legacyStorageKey, 'synthetic private text');
      await tester.pumpWidget(MaterialApp(home: screen.value()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('owner approval'), findsOneWidget);
      expect(find.textContaining('synthetic private text'), findsNothing);
      expect(prefs.getString(DreamService.legacyStorageKey),
          'synthetic private text');
      expect(prefs.containsKey(LocalJournalStore.storageKey), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('revocation hides an already open journal history sheet',
      (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: JournalPromptScreen(journalStore: _History())));
    await tester.pumpAndSettle();
    final button = find.text('Show all saved responses');
    await tester.scrollUntilVisible(button, 120,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.textContaining('Private prompt'), findsWidgets);
    final exit = RecordMigrationRevocation.enterChild();
    addTearDown(exit);
    await tester.pumpAndSettle();
    expect(find.textContaining('Private prompt', skipOffstage: false),
        findsNothing);
    expect(find.textContaining('unavailable'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'read failure never displays raw exception text or a blank editor',
      (tester) async {
    final store = _HeldJournal();
    await tester.pumpWidget(
        MaterialApp(home: JournalPromptScreen(journalStore: store)));
    store.result.completeError(StateError('synthetic private error'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('synthetic private error'), findsNothing);
    expect(find.textContaining('unavailable'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('local profile cannot open the shared owner journal',
      (tester) async {
    await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, true);
    final store = _HeldJournal();
    await tester.pumpWidget(
        MaterialApp(home: JournalPromptScreen(journalStore: store)));
    expect(store.reads, 0);
    expect(find.textContaining('unavailable'), findsOneWidget);
  });

  testWidgets('late journal read remains hidden after exiting a child scope',
      (tester) async {
    final store = _HeldJournal();
    await tester.pumpWidget(
        MaterialApp(home: JournalPromptScreen(journalStore: store)));
    expect(store.reads, 1);
    final exit = RecordMigrationRevocation.enterChild();
    exit();
    store.result.complete(null);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('unavailable'), findsOneWidget);
  });
}
