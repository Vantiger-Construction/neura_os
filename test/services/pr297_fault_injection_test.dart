import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/dreams/models/dream_entry.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/models/journal_entry.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import '../helpers/pr299_owner_migration_harness.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';
import '../helpers/data_wipe_fixture.dart';

const oldKey = LocalJournalStore.legacyStorageKey;
const newKey = LocalJournalStore.storageKey;
String platform(String key) => 'flutter.$key';
JournalEntry entry(String id) => JournalEntry(
    id: id, timestamp: DateTime.utc(2026, 1, 1), content: 'Synthetic $id');
Future<void> seed(String id) => NeuraPrefsCache.prefs
    .setStringList(oldKey, [jsonEncode(entry(id).toMap())]).then((_) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> isolated(Future<void> Function(DataWipeFixture) body) async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      // Only fake platform storage exists inside this fixture.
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

  testWidgets(
      'acknowledged dropped write preserves legacy; authorized retry migrates',
      (tester) async {
    final f = await createOwnerMigrationFixture(tester);
    await fixtureAsync(tester, f, () async {
      await seed('old');
    });
    final original = f.preferences.data[platform(oldKey)];
    f.preferences.ignoredWrites.add(platform(newKey));
    await openOwnerMigration(tester);
    await authorizeMigration(tester, f, succeeds: false);
    expect(f.preferences.data[platform(oldKey)], original);
    expect(f.preferences.data[platform(newKey)], isNull);
    f.preferences.ignoredWrites.clear();
    await authorizeMigration(tester, f, succeeds: true);
    await fixtureAsync(tester, f, () async {
      expect((await LocalJournalStore().loadEntries()).single.id, 'old');
      expect(f.preferences.data[platform(oldKey)], isNull);
    });
    await closeOwnerMigration(tester);
  });

  testWidgets('refused and ignored deletion never count as completed migration',
      (tester) async {
    final f = await createOwnerMigrationFixture(tester);
    await fixtureAsync(tester, f, () async {
      await seed('old');
    });
    final original = f.preferences.data[platform(oldKey)];
    f.preferences.refusedRemovals.add(platform(oldKey));
    await openOwnerMigration(tester);
    await authorizeMigration(tester, f, succeeds: false);
    expect(f.preferences.data[platform(oldKey)], original);
    f.preferences.refusedRemovals.clear();
    f.preferences.ignoredRemovals.add(platform(oldKey));
    await authorizeMigration(tester, f, succeeds: false);
    expect(f.preferences.data[platform(oldKey)], original);
    f.preferences.ignoredRemovals.clear();
    await authorizeMigration(tester, f, succeeds: true);
    await fixtureAsync(tester, f, () async {
      expect((await LocalJournalStore().loadEntries()).single.id, 'old');
      expect(f.preferences.data[platform(oldKey)], isNull);
    });
    await closeOwnerMigration(tester);
  });

  testWidgets(
      'authorized migration unions disjoint IDs; conflicting IDs fail closed',
      (tester) async {
    final f = await createOwnerMigrationFixture(tester);
    final store = LocalJournalStore();
    await fixtureAsync(tester, f, () async {
      await store.saveEntries([entry('encrypted')]);
      await seed('legacy');
    });
    await openOwnerMigration(tester);
    await authorizeMigration(tester, f, succeeds: true);
    await fixtureAsync(tester, f, () async {
      expect((await store.loadEntries()).map((e) => e.id).toSet(),
          {'encrypted', 'legacy'});
    });
    final oldCipher = f.preferences.data[platform(newKey)];
    await fixtureAsync(tester, f, () async {
      await NeuraPrefsCache.prefs.setStringList(oldKey, [
        jsonEncode({
          ...entry('legacy').toMap(),
          'content': 'Synthetic divergent',
        })
      ]);
    });
    final oldPlain = f.preferences.data[platform(oldKey)];
    await openOwnerMigration(tester);
    await authorizeMigration(tester, f, succeeds: false);
    expect(f.preferences.data[platform(newKey)], oldCipher);
    expect(f.preferences.data[platform(oldKey)], oldPlain);
    await closeOwnerMigration(tester);
  });

  test('blank envelope and malformed legacy row survive replacement', () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      await NeuraPrefsCache.prefs.setString(newKey, ' ');
      await expectLater(store.saveEntries([entry('new')]), throwsA(anything));
      expect(f.preferences.data[platform(newKey)], ' ');
      await NeuraPrefsCache.prefs.remove(newKey);
      await NeuraPrefsCache.prefs.setStringList(oldKey, ['{"id":"bad"}']);
      await expectLater(store.saveEntries([entry('new')]), throwsA(anything));
      expect(f.preferences.data[platform(oldKey)], ['{"id":"bad"}']);
      expect(f.preferences.data[platform(newKey)], isNull);
    });
  });

  test('read queues behind rejected speculative write', () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      await store.saveEntries([entry('old')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      f.preferences.refusedWrites.add(platform(newKey));
      f.preferences.beforeSet = (key) async {
        if (key == platform(newKey)) {
          entered.complete();
          await release.future;
        }
      };
      final write = store.upsertEntry(id: 'new', content: 'Synthetic new');
      final rejected = expectLater(write, throwsA(anything));
      await entered.future;
      var finished = false;
      final read = store.loadEntries().then((rows) {
        finished = true;
        return rows;
      });
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      release.complete();
      await rejected;
      expect((await read).single.id, 'old');
    });
  });

  testWidgets(
      'startup owner authorizes migration of all three stores before dashboard',
      (tester) async {
    final f = await createOwnerMigrationFixture(tester);
    await fixtureAsync(tester, f, () async {
      await seed('old');
      final row = DreamEntry(
              id: 'dream',
              date: DateTime.utc(2026),
              description: 'Synthetic dream')
          .toMap();
      for (final key in [
        DreamService.legacyStorageKey,
        DreamThemeService.legacyStorageKey
      ]) {
        await NeuraPrefsCache.prefs.setString(key, jsonEncode([row]));
      }
    });
    await openOwnerMigration(tester);
    for (final key in [
      oldKey,
      DreamService.legacyStorageKey,
      DreamThemeService.legacyStorageKey
    ]) {
      expect(f.preferences.data.containsKey(platform(key)), isTrue);
    }
    await authorizeMigration(tester, f, succeeds: true);
    await fixtureAsync(tester, f, () async {
      for (final key in [
        oldKey,
        DreamService.legacyStorageKey,
        DreamThemeService.legacyStorageKey
      ]) {
        expect(f.preferences.data.containsKey(platform(key)), isFalse);
      }
      expect((await LocalJournalStore().loadEntries()).single.id, 'old');
      expect((await DreamService.instance.loadDreams()).single.id, 'dream');
      await DreamThemeService.instance.load();
      expect(DreamThemeService.instance.entries.single.id, 'dream');
    });
    await closeOwnerMigration(tester);
  });

  test('ambiguous successful theme write retries without duplication',
      () async {
    await isolated((f) async {
      final service = DreamThemeService.instance;
      final key = platform(DreamThemeService.storageKey);
      f.preferences.misreportedWrites.add(key);
      final date = DateTime.utc(2026, 5, 1);
      await expectLater(
          service.addDream(
              date: date, text: 'Synthetic dream', operationId: 'stable-1'),
          throwsA(anything));
      f.preferences.misreportedWrites.clear();
      await service.addDream(
          date: date, text: 'Synthetic dream', operationId: 'stable-1');
      await service.resetAfterDataWipe();
      service.resumeAfterDataWipe();
      await service.load();
      expect(service.entries.single.id, 'stable-1');
    });
  });

  test('atomic journal merge serializes concurrent upsert', () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      await store.saveEntries([entry('old')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      final merge = store.updateEntries((rows) async {
        entered.complete();
        await release.future;
        return [...rows, entry('remote')];
      });
      await entered.future;
      final edit = store.upsertEntry(id: 'local', content: 'Synthetic local');
      release.complete();
      await merge;
      await edit;
      expect((await store.loadEntries()).map((e) => e.id).toSet(),
          {'old', 'remote', 'local'});
    });
  });

  test(
      'wipe timeout stops before preference/key deletion and blocks late writes',
      () async {
    await isolated((f) async {
      final store = LocalJournalStore();
      await store.saveEntries([entry('old')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      f.preferences.beforeSet = (key) async {
        if (key == platform(newKey)) {
          entered.complete();
          await release.future;
        }
      };
      final write = store.upsertEntry(id: 'late', content: 'Synthetic late');
      final rejected = expectLater(write, throwsA(anything));
      await entered.future;
      final priorDeletes = f.deletedSecretKeys.length;
      try {
        await expectLater(
            NeuraDataWipeService.wipeAllLocalData(),
            throwsA(
              isA<NeuraDataWipeException>().having(
                  (e) => e.failedSteps,
                  'failed writer shutdown',
                  contains('journal writer shutdown')),
            ));
        expect(f.preferences.clearCalls, 0);
        expect(f.deletedSecretKeys.length, priorDeletes);
        await expectLater(store.loadEntries(), throwsA(anything));
      } finally {
        release.complete();
        await rejected;
        f.preferences.beforeSet = null;
      }
      // A fresh isolated fixture or verified successful wipe must re-admit.
    });
  });
}
