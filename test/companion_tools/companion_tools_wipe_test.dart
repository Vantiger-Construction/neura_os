import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_tools_models.dart';
import 'package:neuro_companion/companion_tools/companion_tools_service.dart';
import 'package:neuro_companion/companion_tools/companion_tools_store.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import '../helpers/companion_memory_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'actual wipe drains a pending tools encryption-key write before removing ciphertext and key',
      () async {
    final f = await CompanionMemoryFixture.create();
    final keyWrite = Completer<void>(), release = Completer<void>();
    await f.disk.run(() async {
      await MemoryCrypto.clearDeviceKey();
      MemoryCrypto.resumeAfterDataWipe();
      final owner = CompanionToolsService();
      addTearDown(owner.dispose);
      await owner.load(current: () => true);
      f.disk.beforeSecretWrite = (key) async {
        if (key == 'neura.memoryGraph.seed.v2') {
          if (!keyWrite.isCompleted) keyWrite.complete();
          await release.future;
        }
      };
      final permit =
          owner.beginChange(directUserGesture: true, current: () => true);
      final pending = expectLater(
          owner.saveBookmark(
              permit,
              CompanionBookmark(
                  id: 'fictional',
                  title: 'Fictional task',
                  progress: 'Fictional progress',
                  nextStep: 'Fictional next step',
                  updatedAt: DateTime.now())),
          throwsStateError);
      await keyWrite.future;
      var wiped = false;
      final wipe =
          NeuraDataWipeService.wipeAllLocalData().then((_) => wiped = true);
      await Future<void>.delayed(Duration.zero);
      expect(wiped, isFalse);
      expect(owner.data.isEmpty, isTrue);
      release.complete();
      await pending;
      await wipe;
      expect(
          NeuraPrefsCache.prefs
              .containsKey(EncryptedCompanionToolsStore.storageKey),
          isFalse);
      expect(f.disk.secrets.containsKey('neura.memoryGraph.seed.v2'), isFalse);
      expect(f.disk.networkAttempts, 0);
      expect(f.disk.escapedPaths, isEmpty);
      SafeBoot.instance.safeMode.value = false;
      expect(
          () => owner.beginChange(directUserGesture: true, current: () => true),
          throwsStateError);
    });
  });
}
