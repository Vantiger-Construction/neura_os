import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/core/memory/record_migration_authority.dart';
import 'package:neuro_companion/core/memory/record_migration_revocation.dart';
import 'package:neuro_companion/persona/models/neura_audience.dart';
import 'package:neuro_companion/persona/services/neura_audience_service.dart';
import 'package:neuro_companion/services/app_lock_prefs.dart';
import 'package:neuro_companion/services/local_owner_login.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/sync_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/startup/startup_access_gate.dart';
import 'package:neuro_companion/widgets/auth_guard.dart';
import '../helpers/data_wipe_fixture.dart';

class _PasswordlessLogin extends Fake implements LocalOwnerLogin {
  @override
  Future<bool?> remembered() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('standalone migration UI cannot establish owner identity',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: OwnerRecordMigrationGate(child: Text('Synthetic dashboard'))));
    await tester.pumpAndSettle();
    expect(find.text('Authorize local migration'), findsNothing);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
  });

  testWidgets('passwordless owner is not authenticated for migration',
      (tester) async {
    await tester.pumpWidget(StartupAccessGate(
        login: _PasswordlessLogin(),
        ownerBuilder: (_) => const MaterialApp(
            home:
                OwnerRecordMigrationGate(child: Text('Synthetic dashboard')))));
    await tester.tap(find.text('Open my Neura'));
    await tester.pumpAndSettle();
    expect(find.text('Authorize local migration'), findsNothing);
    expect(find.text('Synthetic dashboard'), findsOneWidget);
  });

  testWidgets('required device lock cannot be inferred without AuthGuard',
      (tester) async {
    bool? eligible;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      eligible = AuthGuard.migrationUnlockedOf(context, lockRequired: true);
      return const SizedBox();
    })));
    expect(eligible, isFalse);
  });

  test('nested child scopes synchronously revoke, never restore an epoch', () {
    final epoch = RecordMigrationRevocation.epoch;
    final leaveFirst = RecordMigrationRevocation.enterChild();
    final leaveSecond = RecordMigrationRevocation.enterChild();
    expect(RecordMigrationRevocation.restricted, isTrue);
    expect(RecordMigrationRevocation.epoch, greaterThan(epoch));
    leaveFirst();
    leaveFirst();
    expect(RecordMigrationRevocation.restricted, isTrue);
    final before = RecordMigrationRevocation.epoch;
    leaveSecond();
    expect(RecordMigrationRevocation.restricted, isFalse);
    expect(RecordMigrationRevocation.epoch, greaterThan(before));
  });

  test('audience restoration and lock changes do not restore old authority',
      () async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      final audience = NeuraAudienceService.instance;
      audience.resetAfterDataWipe();
      await audience.load();
      expect(audience.migrationAdultResolved, isTrue);
      final epoch = RecordMigrationRevocation.epoch;
      final child = audience.setAudience(NeuraAudience.child);
      expect(RecordMigrationRevocation.epoch, greaterThan(epoch));
      expect(audience.migrationAdultResolved, isFalse);
      await child;
      await audience.setAudience(NeuraAudience.adult);
      expect(audience.migrationAdultResolved, isTrue);
      expect(RecordMigrationRevocation.epoch, greaterThan(epoch));
      final lock = AppLockPrefsController.instance;
      await lock.init();
      expect(lock.migrationReady, isTrue);
      final revision = lock.migrationRevision;
      final change = lock.setEnabled(true);
      expect(lock.migrationReady, isFalse);
      expect(lock.migrationRevision, greaterThan(revision));
      await change;
      await lock.setEnabled(false);
      expect(lock.migrationReady, isFalse);
      f.expectIsolation();
    });
  });

  test('fresh password proof neither creates nor changes a credential',
      () async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      final login = LocalOwnerLogin();
      expect(
          await login.verifyForMigration('synthetic fixture phrase'), isFalse);
      await login.create('synthetic fixture phrase', remember: false);
      final before = Map<String, String>.from(f.secrets);
      var writes = 0;
      f.beforeSecretWrite = (_) async {
        writes++;
      };
      expect(await login.verifyForMigration('incorrect synthetic phrase'),
          isFalse);
      expect(
          await login.verifyForMigration('synthetic fixture phrase'), isTrue);
      expect(f.secrets, before);
      expect(writes, 0);
      expect(f.deletedSecretKeys, isEmpty);
      f.expectIsolation();
    });
  });

  test('missing or revoked migration key access performs no key provisioning',
      () async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      var writes = 0;
      f.beforeSecretWrite = (_) async {
        writes++;
      };
      final before = jsonEncode(f.preferences.data);
      await expectLater(
          MemoryCrypto.forRecordMigration(() {}), throwsA(anything));
      await expectLater(MemoryCrypto.forRecordMigration(() {
        throw RecordMigrationDenied();
      }), throwsA(isA<RecordMigrationDenied>()));
      expect(writes, 0);
      expect(f.secrets, isEmpty);
      expect(f.deletedSecretKeys, isEmpty);
      expect(jsonEncode(f.preferences.data), before);
      f.expectIsolation();
    });
  });

  test('pending local journal prevents even synthetic provider fetch',
      () async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      await NeuraPrefsCache.prefs.setStringList(
          LocalJournalStore.legacyStorageKey, ['synthetic unread legacy row']);
      var online = 0, fetch = 0, push = 0;
      final sync = SyncService.forTesting(
        allowed: () => true,
        userId: () => 'synthetic-account',
        online: () async {
          online++;
          return true;
        },
        fetchPage: (_, __, ___) async {
          fetch++;
          return [];
        },
        pushRevision: (entry, _) async {
          push++;
          return entry;
        },
      );
      final result = await sync.syncAll();
      expect(result.outcome, SyncOutcome.unavailable);
      expect(online, 0);
      expect(fetch, 0);
      expect(push, 0);
      expect(
          f.preferences.data['flutter.${LocalJournalStore.legacyStorageKey}'],
          ['synthetic unread legacy row']);
      expect(f.preferences.data['flutter.${LocalJournalStore.storageKey}'],
          isNull);
      f.expectIsolation();
    });
  });

  // Must remain last: a real wipe admission is intentionally sticky until
  // process restart. No real wipe or platform deletion is invoked here.
  test('wipe revocation remains sticky after nested scopes leave', () {
    final leave = RecordMigrationRevocation.enterChild();
    final epoch = RecordMigrationRevocation.epoch;
    RecordMigrationRevocation.revokeForWipe();
    leave();
    expect(RecordMigrationRevocation.restricted, isTrue);
    expect(RecordMigrationRevocation.epoch, greaterThan(epoch));
  });
}
