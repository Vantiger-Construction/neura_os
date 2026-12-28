import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/core/memory/record_migration_authority.dart';
import 'package:neuro_companion/core/memory/record_migration_revocation.dart';
import 'package:neuro_companion/dreams/models/dream_entry.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/models/journal_entry.dart';
import 'package:neuro_companion/persona/services/neura_audience_service.dart';
import 'package:neuro_companion/services/app_lock_prefs.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/local_owner_login.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/startup/startup_access_gate.dart';
import '../helpers/data_wipe_fixture.dart';
import '../helpers/pr299_owner_migration_harness.dart' as harness;

const phrase = 'synthetic owner fixture phrase';
const journalKey = LocalJournalStore.storageKey;
const oldJournal = LocalJournalStore.legacyStorageKey;
const dreamKey = DreamService.storageKey;
const oldDream = DreamService.legacyStorageKey;
const themeKey = DreamThemeService.storageKey;
const oldTheme = DreamThemeService.legacyStorageKey;
String platform(String key) => 'flutter.$key';

// Existing startup injection seam only. Migration itself always performs
// fresh password verification with the real singleton and fake secure disk.
class _StartupOwner extends Fake implements LocalOwnerLogin {
  @override
  Future<bool?> remembered() async => false;
  @override
  Future<bool> unlock(String password, {required bool remember}) async =>
      password == phrase;
}

Future<DataWipeFixture> prepare(WidgetTester tester) async {
  final result = await tester.runAsync(() async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      await MemoryCrypto.clearDeviceKey();
      MemoryCrypto.resumeAfterDataWipe();
      await MemoryCrypto.demo(); // Generates only a fixture-local fake key.
      await LocalOwnerLogin.instance.create(phrase, remember: false);
      NeuraAudienceService.instance.resetAfterDataWipe();
      await NeuraAudienceService.instance.load();
      await AppLockPrefsController.instance.init();
      final journal = JournalEntry(
          id: 'synthetic-journal',
          timestamp: DateTime.utc(2026),
          content: 'Synthetic journal');
      final dream = DreamEntry(
          id: 'synthetic-dream',
          date: DateTime.utc(2026),
          description: 'Synthetic dream');
      await NeuraPrefsCache.prefs
          .setStringList(oldJournal, [jsonEncode(journal.toMap())]);
      for (final key in [oldDream, oldTheme]) {
        await NeuraPrefsCache.prefs.setString(key, jsonEncode([dream.toMap()]));
      }
    });
    return f;
  });
  if (result == null) throw StateError('Synthetic fixture setup failed.');
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(StartupAccessGate(
      login: _StartupOwner(),
      ownerBuilder: (_) => MaterialApp(
          navigatorObservers: [RecordMigrationRouteObserver()],
          home: const OwnerRecordMigrationGate(
              child: Text('Synthetic owner dashboard')))));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open my Neura'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, phrase);
  await tester.tap(find.text('Unlock'));
  await tester.pumpAndSettle();
  expect(find.text('Authorize local migration'), findsOneWidget);
  for (final key in [oldJournal, oldDream, oldTheme]) {
    expect(result.preferences.data.containsKey(platform(key)), isTrue);
  }
  await tester.enterText(find.byKey(const Key('migration-password')), phrase);
  await tester.ensureVisible(find.text('Authorize local migration'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('explicit verified owner migrates all three stores',
      (tester) async {
    final f = await prepare(tester);
    final removed = <String>[];
    f.preferences.beforeRemove = (key) async {
      removed.add(key);
    };
    final submit = tester
        .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Authorize local migration'))
        .onPressed! as Future<void> Function();
    await harness.fixtureAsync(tester, f, submit);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic owner dashboard'), findsOneWidget);
    expect(removed.toSet(),
        {platform(oldJournal), platform(oldDream), platform(oldTheme)});
    expect(removed.length, 3);
    await tester.runAsync(() => f.run(() async {
          final crypto = await MemoryCrypto.forRecordMigration(() {});
          for (final pair in [
            (journalKey, 'synthetic-journal'),
            (dreamKey, 'synthetic-dream'),
            (themeKey, 'synthetic-dream')
          ]) {
            final blob = f.preferences.data[platform(pair.$1)] as String;
            final value = await crypto.decryptJson(blob);
            expect((value['items'] as List).single['id'], pair.$2);
          }
          f.expectIsolation();
        }));
  });

  testWidgets(
      'child revocation during issued journal write prevents removal and later stores',
      (tester) async {
    final f = await prepare(tester);
    final removed = <String>[];
    void Function()? leaveChild;
    f.preferences.beforeSet = (key) async {
      if (key == platform(journalKey)) {
        leaveChild = RecordMigrationRevocation.enterChild();
      }
    };
    f.preferences.beforeRemove = (key) async {
      removed.add(key);
    };
    final submit = tester
        .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Authorize local migration'))
        .onPressed! as Future<void> Function();
    try {
      await harness.fixtureAsync(tester, f, submit);
      expect(leaveChild, isNotNull);
    } finally {
      leaveChild?.call();
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('Migration did not complete'), findsOneWidget);
    expect(removed, isEmpty);
    expect(f.preferences.data[platform(journalKey)], isNotNull);
    for (final key in [oldJournal, oldDream, oldTheme]) {
      expect(f.preferences.data.containsKey(platform(key)), isTrue);
    }
    expect(f.preferences.data[platform(dreamKey)], isNull);
    expect(f.preferences.data[platform(themeKey)], isNull);
    f.expectIsolation();
  });
  testWidgets('wrong password and explicit deferral preserve all durable state',
      (tester) async {
    final f = await harness.createOwnerMigrationFixture(tester);
    await harness.fixtureAsync(tester, f, () async {
      final row = JournalEntry(
          id: 'denied',
          timestamp: DateTime.utc(2026),
          content: 'Synthetic denied');
      await NeuraPrefsCache.prefs
          .setStringList(oldJournal, [jsonEncode(row.toMap())]);
    });
    final before = jsonEncode(f.preferences.data);
    final secretsBefore = Map<String, String>.from(f.secrets);
    var writes = 0, removals = 0;
    f.preferences.beforeSet = (_) async {
      writes++;
    };
    f.preferences.beforeRemove = (_) async {
      removals++;
    };
    await harness.openOwnerMigration(tester);
    await harness.authorizeMigration(tester, f,
        succeeds: false, password: 'incorrect synthetic phrase');
    expect(writes, 0);
    expect(removals, 0);
    expect(jsonEncode(f.preferences.data), before);
    await tester.tap(find.text('Defer migration'));
    await tester.pump();
    expect(find.text('Synthetic owner migration dashboard'), findsOneWidget);
    expect(jsonEncode(f.preferences.data), before);
    expect(f.secrets, secretsBefore);
    f.expectIsolation();
    await harness.closeOwnerMigration(tester);
  });

  testWidgets(
      'authorized malformed legacy is preserved without destination mutation',
      (tester) async {
    final f = await harness.createOwnerMigrationFixture(tester);
    await harness.fixtureAsync(tester, f, () async {
      await NeuraPrefsCache.prefs.setStringList(oldJournal, ['not json']);
    });
    final before = jsonEncode(f.preferences.data);
    await harness.openOwnerMigration(tester);
    await harness.authorizeMigration(tester, f, succeeds: false);
    expect(jsonEncode(f.preferences.data), before);
    expect(f.preferences.data[platform(journalKey)], isNull);
    expect(f.preferences.data[platform(oldJournal)], ['not json']);
    f.expectIsolation();
    await harness.closeOwnerMigration(tester);
  });

  testWidgets(
      'partial completion preserves unconverted stores and fresh owner retry resumes',
      (tester) async {
    final f = await harness.createOwnerMigrationFixture(tester);
    await harness.fixtureAsync(tester, f, () async {
      final row = JournalEntry(
          id: 'first',
          timestamp: DateTime.utc(2026),
          content: 'Synthetic first');
      final dream = DreamEntry(
          id: 'next', date: DateTime.utc(2026), description: 'Synthetic next');
      await NeuraPrefsCache.prefs
          .setStringList(oldJournal, [jsonEncode(row.toMap())]);
      for (final key in [oldDream, oldTheme]) {
        await NeuraPrefsCache.prefs.setString(key, jsonEncode([dream.toMap()]));
      }
    });
    final dreamBefore = f.preferences.data[platform(oldDream)];
    final themeBefore = f.preferences.data[platform(oldTheme)];
    f.preferences.ignoredWrites.add(platform(dreamKey));
    await harness.openOwnerMigration(tester);
    await harness.authorizeMigration(tester, f, succeeds: false);
    expect(f.preferences.data[platform(oldJournal)], isNull);
    final verifiedJournal = f.preferences.data[platform(journalKey)];
    expect(verifiedJournal, isNotNull);
    expect(f.preferences.data[platform(oldDream)], dreamBefore);
    expect(f.preferences.data[platform(oldTheme)], themeBefore);
    expect(f.preferences.data[platform(dreamKey)], isNull);
    expect(f.preferences.data[platform(themeKey)], isNull);
    f.preferences.ignoredWrites.clear();
    await harness.authorizeMigration(tester, f, succeeds: true);
    expect(f.preferences.data[platform(journalKey)], verifiedJournal);
    await harness.fixtureAsync(tester, f, () async {
      expect((await LocalJournalStore().loadEntries()).single.id, 'first');
      expect((await DreamService.instance.loadDreams()).single.id, 'next');
      await DreamThemeService.instance.load();
      expect(DreamThemeService.instance.entries.single.id, 'next');
      for (final key in [oldJournal, oldDream, oldTheme]) {
        expect(f.preferences.data.containsKey(platform(key)), isFalse);
      }
    });
    f.expectIsolation();
    await harness.closeOwnerMigration(tester);
  });
}
