import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/encrypted_record_store.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/dreams/models/dream_entry.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/models/journal_entry.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/sync_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import '../helpers/data_wipe_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> isolated(Future<void> Function(DataWipeFixture) body) async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      await LocalJournalStore.resetAfterDataWipe();
      await DreamService.instance.resetAfterDataWipe();
      await DreamThemeService.instance.resetAfterDataWipe();
      await MemoryCrypto.clearDeviceKey();
      MemoryCrypto.resumeAfterDataWipe();
      LocalJournalStore.resumeAfterDataWipe();
      DreamService.instance.resumeAfterDataWipe();
      DreamThemeService.instance.resumeAfterDataWipe();
      await body(f);
      f.expectIsolation();
    });
  }

  JournalEntry journal() => JournalEntry(
      id: 'synthetic-journal',
      timestamp: DateTime.utc(2026),
      content: 'Synthetic journal');
  DreamEntry dream() => DreamEntry(
      id: 'synthetic-dream',
      date: DateTime.utc(2026),
      description: 'Synthetic dream');

  test('pending ordinary reads and mutations preserve all sources', () async {
    await isolated((f) async {
      final prefs = NeuraPrefsCache.prefs;
      await prefs.setStringList(
          LocalJournalStore.legacyStorageKey, [jsonEncode(journal().toMap())]);
      for (final key in [
        DreamService.legacyStorageKey,
        DreamThemeService.legacyStorageKey
      ]) {
        await prefs.setString(key, jsonEncode([dream().toMap()]));
      }
      final before = jsonEncode(f.preferences.data);
      var writes = 0;
      f.preferences.beforeSet = (_) async {
        writes++;
      };
      final journalStore = LocalJournalStore();
      final pending = throwsA(isA<LegacyMigrationPending>());
      expect(await LocalJournalStore.hasPendingMigration(), isTrue);
      expect(await DreamService.instance.hasPendingMigration(), isTrue);
      expect(await DreamThemeService.instance.hasPendingMigration(), isTrue);
      await expectLater(journalStore.loadEntries(), pending);
      await expectLater(journalStore.saveEntries([journal()]), pending);
      var callbackRan = false;
      await expectLater(journalStore.updateEntries((rows) async {
        callbackRan = true;
        return rows;
      }), pending);
      await expectLater(DreamService.instance.loadDreams(), pending);
      await expectLater(
          DreamService.instance.addOrUpdateDream(dream()), pending);
      await expectLater(DreamService.instance.deleteDream(dream().id), pending);
      await expectLater(DreamThemeService.instance.load(), pending);
      await expectLater(
          DreamThemeService.instance
              .addDream(date: DateTime.utc(2026), text: 'Synthetic dream'),
          pending);
      expect(callbackRan, isFalse);
      expect(writes, 0);
      expect(jsonEncode(f.preferences.data), before);
    });
  });

  test('malformed legacy data is not parsed by ordinary read', () async {
    await isolated((f) async {
      await NeuraPrefsCache.prefs
          .setStringList(LocalJournalStore.legacyStorageKey, ['not json']);
      await expectLater(LocalJournalStore().loadEntries(),
          throwsA(isA<LegacyMigrationPending>()));
      expect(
          f.preferences.data['flutter.${LocalJournalStore.legacyStorageKey}'],
          ['not json']);
    });
  });

  test('normal journal operation without legacy source remains available',
      () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      expect(await LocalJournalStore.hasPendingMigration(), isFalse);
      await store.saveEntries([journal()]);
      expect((await store.loadEntries()).single.id, journal().id);
    });
  });

  test('sync with pending legacy records stops before checking connectivity',
      () async {
    await isolated((f) async {
      final legacy = [jsonEncode(journal().toMap())];
      await NeuraPrefsCache.prefs
          .setStringList(LocalJournalStore.legacyStorageKey, legacy);
      var calls = 0;
      final service = SyncService.forTesting(
        allowed: () => true,
        userId: () => 'synthetic-owner',
        online: () async {
          calls++;
          return true;
        },
        fetchPage: (_, __, ___) async {
          calls++;
          return [];
        },
        pushRevision: (row, _) async {
          calls++;
          return row;
        },
      );
      expect((await service.syncAll()).outcome, SyncOutcome.unavailable);
      expect(calls, 0);
      expect(
          f.preferences.data['flutter.${LocalJournalStore.legacyStorageKey}'],
          legacy);
      expect(
          f.preferences.data
              .containsKey('flutter.${LocalJournalStore.storageKey}'),
          isFalse);
    });
  });

  test(
      'real encrypted journal keeps an edit made before a sync acknowledgement',
      () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      JournalEntry revision(String text, int day) => JournalEntry(
          id: 'synthetic-journal',
          timestamp: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026, 1, day),
          content: text);
      await store.saveEntries([revision('Synthetic outgoing', 2)]);
      var pushes = 0;
      final service = SyncService.forTesting(
        allowed: () => true,
        userId: () => 'synthetic-owner',
        online: () async => true,
        fetchPage: (_, __, ___) async => [],
        pushRevision: (row, _) async {
          pushes++;
          expect(row.content, 'Synthetic outgoing');
          await store.saveEntries([revision('Synthetic later edit', 3)]);
          return revision(row.content, 4);
        },
      );
      final result = await service.syncAll();
      expect(pushes, 1);
      expect(result.outcome, SyncOutcome.retryNeeded);
      expect(result.pending, 1);
      await NeuraPrefsCache.prefs.reload();
      expect(
          (await store.loadEntries()).single.content, 'Synthetic later edit');
    });
  });
}
