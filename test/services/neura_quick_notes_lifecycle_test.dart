import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_quick_notes.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

import '../helpers/data_wipe_fixture.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const nativeKey = 'flutter.${NeuraQuickNotes.storageKey}';
  late DataWipeFixture f;
  final session = NeuraNoteSession.instance;

  setUp(() async {
    f = await DataWipeFixture.create();
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    session.discard();
    await MemoryCrypto.clearDeviceKey(); // Only the fixture's fake key store.
    MemoryCrypto.resumeAfterDataWipe();
  });

  tearDown(() async {
    await NeuraQuickNotes.drainAllForDataWipe();
    session.discard();
    NeuraQuickNotes.resetWipeGateForTesting();
    f.expectIsolation();
  });

  NeuraQuickNotes heldEncryption(
      Completer<void> entered, Completer<void> gate) {
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    return NeuraQuickNotes(encrypt: (json) async {
      // Run the real AES-GCM implementation, then delay its returned envelope.
      final blob = await (await MemoryCrypto.demo()).encryptJson(json);
      if (!entered.isCompleted) entered.complete();
      await gate.future;
      return blob;
    });
  }

  test('suspension cancels pending encryption and every queued operation',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = heldEncryption(entered, gate);
    final writing = expectLater(store.add('FICTIONAL alpha'), throwsStateError);
    await entered.future;
    final queued = expectLater(store.add('FICTIONAL beta'), throwsStateError);
    final deleting = expectLater(store.delete('absent'), throwsStateError);
    final reading = expectLater(store.list(), throwsStateError);
    NeuraQuickNotes.suspendAllForDataWipe();
    final other = NeuraQuickNotes();
    await expectLater(other.add('FICTIONAL late'), throwsStateError);
    await expectLater(other.list(), throwsStateError);
    var drained = false;
    final drain =
        NeuraQuickNotes.drainAllForDataWipe().then((_) => drained = true);
    await Future<void>.delayed(Duration.zero);
    expect(drained, isFalse);
    expect(() => NeuraQuickNotes.resetWipeGateForTesting(), throwsStateError);
    gate.complete();
    await Future.wait([writing, queued, deleting, reading, drain]);
    expect(f.preferences.data.containsKey(nativeKey), isFalse);
  });

  test(
      'drain waits for a submitted platform write and includes injected stores',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    f.preferences.beforeSetValue = (key) async {
      if (key == nativeKey) {
        entered.complete();
        await gate.future;
      }
    };
    final writing = expectLater(
        NeuraQuickNotes().add('FICTIONAL admitted'), throwsStateError);
    await entered.future;
    NeuraQuickNotes.suspendAllForDataWipe();
    NeuraQuickNotes.wipeDrainTimeout = const Duration(milliseconds: 20);
    await expectLater(NeuraQuickNotes.drainAllForDataWipe(),
        throwsA(isA<TimeoutException>()));
    expect(f.preferences.clearCalls, 0);
    gate.complete();
    await writing;
    await NeuraQuickNotes.drainAllForDataWipe();
    expect(f.preferences.data.containsKey(nativeKey), isTrue,
        reason:
            'Already submitted native work can settle; deletion must follow its drain.');
  });

  test('queued ordinary saves preserve both notes in order', () async {
    final store = NeuraQuickNotes();
    await Future.wait(
        [store.add('FICTIONAL alpha'), store.add('FICTIONAL beta')]);
    expect((await store.list()).map((n) => n.text),
        ['FICTIONAL beta', 'FICTIONAL alpha']);
  });

  test('separate store instances serialize their shared preference blob',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final first = heldEncryption(entered, gate);
    final one = first.add('FICTIONAL first store');
    await entered.future;
    final two = NeuraQuickNotes().add('FICTIONAL second store');
    gate.complete();
    await Future.wait([one, two]);
    expect((await first.list()).map((n) => n.text),
        ['FICTIONAL second store', 'FICTIONAL first store']);
  });

  test('individual deletion queues behind a save and preserves the other note',
      () async {
    final store = NeuraQuickNotes();
    final first = await store.add('FICTIONAL remove');
    final second = await store.add('FICTIONAL keep');
    final deletion = store.delete(first.id);
    final queued = store.add('FICTIONAL newest');
    await Future.wait([deletion, queued]);
    final loaded = await store.list();
    expect(loaded.map((n) => n.text), ['FICTIONAL newest', 'FICTIONAL keep']);
    expect(loaded.last.id, second.id);
  });

  test('suspension during decryption never returns a stale plaintext list',
      () async {
    await NeuraQuickNotes().add('FICTIONAL private');
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = NeuraQuickNotes(decrypt: (blob) async {
      final json = await (await MemoryCrypto.demo()).decryptJson(blob);
      entered.complete();
      await gate.future;
      return json;
    });
    final reading = expectLater(store.list(), throwsStateError);
    await entered.future;
    NeuraQuickNotes.suspendAllForDataWipe();
    gate.complete();
    await reading;
    await NeuraQuickNotes.drainAllForDataWipe();
  });

  test('save and restart preserve newer words and their language', () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = heldEncryption(entered, gate);
    session.start(NeuraLanguage.es);
    session.add('FICTIONAL uno', language: NeuraLanguage.es);
    final saving = session.save(store: store);
    await entered.future;
    session.start(NeuraLanguage.fr);
    session.add('FICTIONAL deux', language: NeuraLanguage.fr);
    gate.complete();
    expect((await saving)!.text, 'FICTIONAL uno');
    expect(session.active.value, isTrue);
    expect(session.phrases.value, 1);
    // Save the remaining words using production crypto with no delay.
    final newer = await session.save(store: NeuraQuickNotes());
    expect(newer!.text, 'FICTIONAL deux');
    expect(newer.languages, [NeuraLanguage.fr]);
  });

  test('overlapping Save taps share one snapshot and one persistence',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = heldEncryption(entered, gate);
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL once');
    final first = session.save(store: store);
    final second = session.save(store: store);
    expect(identical(first, second), isTrue);
    await entered.future;
    gate.complete();
    expect((await first)!.id, (await second)!.id);
    expect(await store.list(), hasLength(1));
    expect(session.hasUnsaved, isFalse);
  });

  test(
      'discard during encryption cancels old save without clearing a replacement',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = heldEncryption(entered, gate);
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL discarded');
    final saving = expectLater(session.save(store: store), throwsStateError);
    await entered.future;
    session.discard();
    session.start(NeuraLanguage.de);
    session.add('FICTIONAL replacement', language: NeuraLanguage.de);
    gate.complete();
    await saving;
    expect(f.preferences.data.containsKey(nativeKey), isFalse);
    expect((await session.save(store: NeuraQuickNotes()))!.text,
        'FICTIONAL replacement');
  });

  test('late native completion after discard leaves a newer save alone',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    var held = false;
    f.preferences.beforeSetValue = (key) async {
      if (key == nativeKey && !held) {
        held = true;
        entered.complete();
        await gate.future;
      }
    };
    final store = NeuraQuickNotes();
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL already submitted');
    final old = expectLater(session.save(store: store), throwsStateError);
    await entered.future;
    session.discard();
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL newer');
    final newer = session.save(store: store);
    gate.complete();
    await old;
    expect((await newer)!.text, 'FICTIONAL newer');
    expect(session.hasUnsaved, isFalse);
    expect((await store.list()).map((n) => n.text),
        ['FICTIONAL newer', 'FICTIONAL already submitted']);
  });

  for (final failure in ['rejected', 'thrown', 'unconfirmed']) {
    test('$failure persistence preserves words and permits retry', () async {
      final store = NeuraQuickNotes();
      session.start(NeuraLanguage.it);
      session.add('FICTIONAL retry', language: NeuraLanguage.it);
      if (failure == 'rejected') f.preferences.refusedWrites.add(nativeKey);
      if (failure == 'thrown') {
        f.preferences.beforeSetValue = (key) async {
          if (key == nativeKey) throw StateError('Synthetic failure.');
        };
      }
      if (failure == 'unconfirmed') {
        f.preferences.beforeGetAll = () async {
          f.preferences.data.remove(nativeKey);
        };
      }
      await expectLater(session.save(store: store), throwsStateError);
      expect(session.hasUnsaved, isTrue);
      expect(session.phrases.value, 1);
      f.preferences.refusedWrites.clear();
      f.preferences.beforeSetValue = null;
      f.preferences.beforeGetAll = null;
      expect(await store.list(), isEmpty,
          reason: 'No optimistic cached success.');
      expect((await session.save(store: store))!.text, 'FICTIONAL retry');
      expect(await store.list(), hasLength(1));
    });
  }

  test(
      'persisted-but-failed save retry is idempotent and retains newer phrases',
      () async {
    final store = NeuraQuickNotes();
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL committed snapshot', language: NeuraLanguage.en);
    f.preferences.misreportedWrites.add(nativeKey);
    await expectLater(session.save(store: store), throwsStateError);
    final savedId = (await store.list()).single.id;
    session.start(NeuraLanguage.es);
    session.add('FICTIONAL later phrase', language: NeuraLanguage.es);
    f.preferences.misreportedWrites.clear();
    expect((await session.save(store: store))!.id, savedId);
    expect(session.phrases.value, 1);
    final newer = await session.save(store: store);
    expect(newer!.text, 'FICTIONAL later phrase');
    expect(newer.languages, [NeuraLanguage.es]);
    expect(await store.list(), hasLength(2));
  });

  test('one failed queued save does not poison the following save', () async {
    final store = NeuraQuickNotes();
    var first = true;
    f.preferences.beforeSetValue = (key) async {
      if (key == nativeKey && first) {
        first = false;
        throw StateError('Synthetic failure.');
      }
    };
    final rejected =
        expectLater(store.add('FICTIONAL rejected'), throwsStateError);
    final accepted = store.add('FICTIONAL accepted');
    await rejected;
    await accepted;
    expect((await store.list()).map((n) => n.text), ['FICTIONAL accepted']);
  });

  test('profile mode cannot list, save, delete or collect installation notes',
      () async {
    final store = NeuraQuickNotes();
    final owner = await store.add('FICTIONAL owner');
    final blob = f.preferences.data[nativeKey];
    // Presence of either registry key closes access, even with a false flag.
    await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, false);
    expect(store.available, isFalse);
    await expectLater(store.list(), throwsStateError);
    await expectLater(store.add('FICTIONAL profile'), throwsStateError);
    await expectLater(store.delete(owner.id), throwsStateError);
    expect(() => session.start(NeuraLanguage.en), throwsStateError);
    expect(f.preferences.data[nativeKey], blob);
  });

  test('profile transition during encryption cancels before persistence',
      () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final store = heldEncryption(entered, gate);
    final writing = expectLater(store.add('FICTIONAL owner'), throwsStateError);
    await entered.future;
    await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, true);
    gate.complete();
    await writing;
    expect(f.preferences.data.containsKey(nativeKey), isFalse);
  });

  test('profile transition during decryption does not return owner plaintext',
      () async {
    await NeuraQuickNotes().add('FICTIONAL owner');
    final entered = Completer<void>();
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final store = NeuraQuickNotes(decrypt: (blob) async {
      final json = await (await MemoryCrypto.demo()).decryptJson(blob);
      entered.complete();
      await gate.future;
      return json;
    });
    final reading = expectLater(store.list(), throwsStateError);
    await entered.future;
    await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, true);
    gate.complete();
    await reading;
  });

  test('paused, background and Safe Mode sessions refuse late phrases', () {
    session.start(NeuraLanguage.en);
    session.add('FICTIONAL foreground');
    session.pause();
    expect(session.add('FICTIONAL paused'), isFalse);
    session.start(NeuraLanguage.en);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(session.add('FICTIONAL background'), isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(session.active.value, isFalse,
        reason: 'Returning does not resume consent.');
    session.start(NeuraLanguage.en);
    SafeBoot.instance.safeMode.value = true;
    expect(session.add('FICTIONAL safe mode'), isFalse);
    expect(session.phrases.value, 1);
    expect(f.preferences.data.containsKey(nativeKey), isFalse);
  });

  test(
      'production AES-GCM round trip, tamper rejection and ciphertext-only storage',
      () async {
    final store = NeuraQuickNotes();
    const text = 'FICTIONAL café, mañana, Grüße, ciao, bonjour';
    final note = await store.add(text, languages: [
      NeuraLanguage.en,
      NeuraLanguage.es,
      NeuraLanguage.it,
      NeuraLanguage.de,
      NeuraLanguage.fr
    ]);
    final loaded = (await NeuraQuickNotes().list()).single;
    expect(loaded.id, note.id);
    expect(loaded.text, text);
    expect(loaded.languages, note.languages);
    final stored = f.preferences.data[nativeKey] as String;
    final envelope = jsonDecode(stored) as Map<String, dynamic>;
    expect(envelope.keys.toSet(), {'n', 'c', 'm'});
    expect(base64Decode(envelope['n'] as String), hasLength(12));
    expect(base64Decode(envelope['m'] as String), hasLength(16));
    expect(stored, isNot(contains(text)));
    final seed = f.secrets[DataWipeFixture.memoryKey]!;
    expect(jsonEncode(f.preferences.data), isNot(contains(seed)));
    final cipher = base64Decode(envelope['c'] as String);
    cipher[0] ^= 1;
    envelope['c'] = base64Encode(cipher);
    await NeuraPrefsCache.prefs
        .setString(NeuraQuickNotes.storageKey, jsonEncode(envelope));
    await expectLater(store.list(), throwsA(isA<Exception>()));
  });
}
