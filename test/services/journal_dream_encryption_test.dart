import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/dreams/models/dream_entry.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/models/journal_entry.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

import '../helpers/data_wipe_fixture.dart';

String _platform(String key) => 'flutter.$key';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('journal', () {
    test('a new entry is stored encrypted, never as plain text', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final store = LocalJournalStore(now: () => DateTime.utc(2026, 12, 7));
        await store.upsertEntry(
            id: 'synthetic_1', content: 'Synthetic private thought');

        final raw = fixture.preferences
            .data[_platform(LocalJournalStore.storageKey)] as String;
        expect(raw, isNot(contains('Synthetic')));
        expect(
            fixture.preferences.data
                .containsKey(_platform(LocalJournalStore.legacyStorageKey)),
            isFalse);
        expect((await store.loadEntries()).single.content,
            'Synthetic private thought');
        fixture.expectIsolation();
      });
    });

    test('an old plain-text journal migrates and the plain copy is removed',
        () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final legacy = JournalEntry(
          id: 'synthetic_old',
          timestamp: DateTime.utc(2026, 1, 2),
          updatedAt: DateTime.utc(2026, 1, 2),
          content: 'Synthetic old entry',
          moodTag: '',
          isVoice: false,
        );
        await NeuraPrefsCache.prefs.setStringList(
            LocalJournalStore.legacyStorageKey, [jsonEncode(legacy.toMap())]);

        final store = LocalJournalStore();
        expect(
            (await store.loadEntries()).single.content, 'Synthetic old entry');

        expect(
            fixture.preferences.data
                .containsKey(_platform(LocalJournalStore.legacyStorageKey)),
            isFalse,
            reason: 'plain text is removed once the encrypted copy verifies');
        final raw = fixture.preferences
            .data[_platform(LocalJournalStore.storageKey)] as String;
        expect(raw, isNot(contains('Synthetic')));
        await NeuraPrefsCache.prefs.reload();
        expect((await store.loadEntries()).single.id, 'synthetic_old');
        fixture.expectIsolation();
      });
    });

    test('a malformed plain-text journal is left untouched', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        await NeuraPrefsCache.prefs
            .setStringList(LocalJournalStore.legacyStorageKey, ['not json']);
        final store = LocalJournalStore();
        await expectLater(store.loadEntries(), throwsA(anything));
        await expectLater(
            store.upsertEntry(id: 'synthetic_new', content: 'Synthetic'),
            throwsA(anything));
        expect(
            NeuraPrefsCache.prefs
                .getStringList(LocalJournalStore.legacyStorageKey),
            ['not json']);
        expect(
            fixture.preferences.data
                .containsKey(_platform(LocalJournalStore.storageKey)),
            isFalse);
        fixture.expectIsolation();
      });
    });

    test('an unreadable encrypted journal is never overwritten', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final crypto = await MemoryCrypto.demo();
        final envelope = jsonDecode(await crypto.encryptJson({'items': []}))
            as Map<String, dynamic>;
        final mac = base64Decode(envelope['m'] as String);
        mac[0] ^= 1;
        envelope['m'] = base64Encode(mac);
        final corrupt = jsonEncode(envelope);
        await NeuraPrefsCache.prefs
            .setString(LocalJournalStore.storageKey, corrupt);

        final store = LocalJournalStore();
        await expectLater(store.loadEntries(), throwsA(anything));
        await expectLater(
            store.upsertEntry(id: 'synthetic_new', content: 'Synthetic'),
            throwsA(anything));
        expect(
            fixture.preferences.data[_platform(LocalJournalStore.storageKey)],
            corrupt);
        fixture.expectIsolation();
      });
    });

    test('concurrent saves keep every entry', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final store = LocalJournalStore();
        await Future.wait([
          for (var i = 0; i < 5; i++)
            store.upsertEntry(id: 'synthetic_$i', content: 'Synthetic $i'),
        ]);
        expect((await store.loadEntries()).map((e) => e.id).toSet(),
            {for (var i = 0; i < 5; i++) 'synthetic_$i'});
        fixture.expectIsolation();
      });
    });

    test('a wipe revokes journal writes until it completes', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final store = LocalJournalStore();
        await LocalJournalStore.resetAfterDataWipe();
        try {
          await expectLater(
              store.upsertEntry(id: 'synthetic_late', content: 'Synthetic'),
              throwsA(isA<StateError>()));
          expect(
              fixture.preferences.data
                  .containsKey(_platform(LocalJournalStore.storageKey)),
              isFalse);
        } finally {
          LocalJournalStore.resumeAfterDataWipe();
        }
        await store.upsertEntry(id: 'synthetic_after', content: 'Synthetic');
        expect((await store.loadEntries()).single.id, 'synthetic_after');
        fixture.expectIsolation();
      });
    });
  });

  group('dreams', () {
    test('dream journal migrates from plain text and stays encrypted',
        () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final old = DreamEntry(
            id: 'synthetic_dream',
            date: DateTime.utc(2026, 3, 4),
            description: 'Synthetic flying dream');
        await NeuraPrefsCache.prefs.setString(
            DreamService.legacyStorageKey, jsonEncode([old.toMap()]));

        final dreams = await DreamService.instance.loadDreams();
        expect(dreams.single.text, 'Synthetic flying dream');
        expect(
            fixture.preferences.data
                .containsKey(_platform(DreamService.legacyStorageKey)),
            isFalse);

        await DreamService.instance.addOrUpdateDream(DreamEntry(
            id: 'synthetic_dream_2',
            date: DateTime.utc(2026, 3, 5),
            description: 'Synthetic second dream'));
        final raw = fixture.preferences.data[_platform(DreamService.storageKey)]
            as String;
        expect(raw, isNot(contains('Synthetic')));
        expect((await DreamService.instance.loadDreams()), hasLength(2));

        await DreamService.instance.deleteDream('synthetic_dream');
        expect((await DreamService.instance.loadDreams()).single.id,
            'synthetic_dream_2');
        fixture.expectIsolation();
      });
    });

    test('dream themes are encrypted and an old list migrates', () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        final service = DreamThemeService.instance;
        await service.resetAfterDataWipe();
        service.resumeAfterDataWipe();
        await NeuraPrefsCache.prefs.setString(
            DreamThemeService.legacyStorageKey,
            jsonEncode([
              DreamEntry(
                      id: 'synthetic_theme_1',
                      date: DateTime.utc(2026, 5, 6),
                      description: 'Synthetic falling dream')
                  .toMap()
            ]));
        await service.addDream(
            date: DateTime.utc(2026, 5, 7), text: 'Synthetic flying dream');
        expect(service.entries.map((d) => d.text),
            ['Synthetic falling dream', 'Synthetic flying dream']);
        await service.resetAfterDataWipe();
        service.resumeAfterDataWipe();
        await NeuraPrefsCache.prefs.reload();
        await service.load();
        expect(service.entries.map((d) => d.text),
            ['Synthetic falling dream', 'Synthetic flying dream']);
        final raw = fixture.preferences
            .data[_platform(DreamThemeService.storageKey)] as String;
        expect(raw, isNot(contains('Synthetic')));
        expect(
            fixture.preferences.data
                .containsKey(_platform(DreamThemeService.legacyStorageKey)),
            isFalse);
        fixture.expectIsolation();
      });
    });
  });
}
