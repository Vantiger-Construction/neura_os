import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_quick_notes.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';

import 'helpers/data_wipe_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const nativeKey = 'flutter.${NeuraQuickNotes.storageKey}';

  for (final stage in ['encryption', 'platform write']) {
    test(
        'full synthetic wipe waits for pending $stage and queued notes before deletion',
        () async {
      final f = await DataWipeFixture.create();
      final gate = Completer<void>();
      final entered = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      await f.run(() async {
        SafeBoot.instance.safeMode.value = false;
        SafeBoot.instance.restartRequired.value = false;
        await MemoryCrypto.clearDeviceKey();
        MemoryCrypto.resumeAfterDataWipe();
        f.deletedSecretKeys.clear();
        final sentinel =
            await f.seed('${f.documents.path}/neura_memory/synthetic.enc');
        final session = NeuraNoteSession.instance;
        session.discard();
        session.start(NeuraLanguage.en);
        session.add('FICTIONAL pending words');
        final store = stage == 'encryption'
            ? NeuraQuickNotes(encrypt: (json) async {
                final blob =
                    await (await MemoryCrypto.demo()).encryptJson(json);
                entered.complete();
                await gate.future;
                return blob;
              })
            : NeuraQuickNotes();
        if (stage == 'platform write') {
          f.preferences.beforeSetValue = (key) async {
            if (key == nativeKey) {
              entered.complete();
              await gate.future;
            }
          };
        }
        final saving =
            expectLater(session.save(store: store), throwsStateError);
        await entered.future;
        final queued =
            expectLater(store.add('FICTIONAL queued'), throwsStateError);
        final seed = f.secrets[DataWipeFixture.memoryKey];
        NeuraQuickNotes.wipeDrainTimeout = const Duration(milliseconds: 20);
        await expectLater(
            NeuraDataWipeService.wipeAllLocalData(),
            throwsA(isA<NeuraDataWipeException>().having((e) => e.failedSteps,
                'failed steps', contains('quick-note storage drain'))));
        expect(session.hasUnsaved, isFalse);
        expect(session.active.value, isFalse);
        expect(f.preferences.clearCalls, 0);
        expect(f.secrets[DataWipeFixture.memoryKey], seed);
        expect(f.deletedSecretKeys, isNot(contains(DataWipeFixture.memoryKey)));
        expect(await sentinel.exists(), isTrue);
        await expectLater(
            NeuraQuickNotes.instance.add('FICTIONAL late'), throwsStateError);
        gate.complete();
        await Future.wait([saving, queued]);
        await NeuraQuickNotes.drainAllForDataWipe();
        await NeuraDataWipeService.wipeAllLocalData();
        await Future<void>.delayed(Duration.zero);
        expect(f.preferences.data, isEmpty);
        expect(f.preferences.data.containsKey(nativeKey), isFalse);
        expect(f.secrets.containsKey(DataWipeFixture.memoryKey), isFalse);
        expect(await sentinel.exists(), isFalse);
        await expectLater(store.list(), throwsStateError,
            reason: 'Successful deletion does not reopen note admission.');
        f.expectIsolation();
      });
    });
  }
}
