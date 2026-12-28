import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/session_preference.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

import 'helpers/data_wipe_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final previous in [null, 'synthetic previous ciphertext']) {
    test(
        'revocation restores the prior durable preference (existing: ${previous != null})',
        () async {
      final fixture = await DataWipeFixture.create();
      await fixture.run(() async {
        const key = 'synthetic_write';
        final prefs = NeuraPrefsCache.prefs;
        if (previous != null) await prefs.setString(key, previous);
        bool current = true;
        final entered = Completer<void>();
        final release = Completer<void>();
        fixture.preferences.beforeSetValue = (name) async {
          if (name == 'flutter.$key' && !entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        };
        final write = expectLater(
            writeSessionPreference(prefs, key, 'synthetic new ciphertext', () {
              if (!current) throw StateError('Expired');
            }),
            throwsStateError);
        await entered.future;
        current = false;
        release.complete();
        await write;
        await prefs.reload();
        expect(prefs.getString(key), previous);
      });
    });
  }
}
