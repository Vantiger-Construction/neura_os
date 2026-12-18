import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/core/memory/record_migration_authority.dart';
import 'package:neuro_companion/dreams/services/dream_service.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';
import 'package:neuro_companion/persona/services/neura_audience_service.dart';
import 'package:neuro_companion/services/app_lock_prefs.dart';
import 'package:neuro_companion/services/local_journal_store.dart';
import 'package:neuro_companion/services/local_owner_login.dart';
import 'package:neuro_companion/startup/startup_access_gate.dart';
import 'data_wipe_fixture.dart';

const syntheticMigrationPhrase = 'synthetic migration fixture phrase';
const _dashboard = 'Synthetic owner migration dashboard';
const _authorize = 'Authorize local migration';

// Existing startup test seam only. The production migration gate still verifies
// the actual singleton credential against the isolated synthetic secure disk.
class _StartupOwner extends Fake implements LocalOwnerLogin {
  @override
  Future<bool?> remembered() async => false;
  @override
  Future<bool> unlock(String password, {required bool remember}) async =>
      password == syntheticMigrationPhrase;
}

// Call ONLY inside DataWipeFixture.run; no real storage is permitted.
Future<void> resetSyntheticRecordStores() async {
  await LocalJournalStore.resetAfterDataWipe();
  await DreamService.instance.resetAfterDataWipe();
  await DreamThemeService.instance.resetAfterDataWipe();
  await MemoryCrypto.clearDeviceKey();
  MemoryCrypto.resumeAfterDataWipe();
  LocalJournalStore.resumeAfterDataWipe();
  DreamService.instance.resumeAfterDataWipe();
  DreamThemeService.instance.resumeAfterDataWipe();
}

// Keep real async storage and password derivation outside the fake widget clock.
Future<void> fixtureAsync(WidgetTester tester, DataWipeFixture f,
    Future<void> Function() work) async {
  final result = await tester.runAsync(() => f.run(() async {
        await work();
        return true;
      }));
  expect(result, isTrue, reason: 'Synthetic fixture operation did not finish');
}

Future<DataWipeFixture> createOwnerMigrationFixture(WidgetTester tester) async {
  final fixture = await tester.runAsync(() async {
    final f = await DataWipeFixture.create();
    await f.run(() async {
      await resetSyntheticRecordStores();
      // Create the profile writer queue on the same real async clock used
      // for storage and wipe. Migration is available only to the local owner.
      expect(LocalProfileService.instance.enabled, isFalse);
      // This is synthetic initial key setup, not part of the migration flow.
      await MemoryCrypto.demo();
      await LocalOwnerLogin.instance
          .create(syntheticMigrationPhrase, remember: false);
      NeuraAudienceService.instance.resetAfterDataWipe();
      await NeuraAudienceService.instance.load();
      await AppLockPrefsController.instance.init();
    });
    return f;
  });
  expect(fixture, isNotNull);
  return fixture!;
}

// Bounded pumping observes actual UI states, not an arbitrary sleep or a
// production-only test mint. Keep the fake clock and real KDF progress separate.
Future<void> waitForMigrationWidget(WidgetTester tester, Finder finder) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 45)) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  expect(finder, findsOneWidget, reason: 'Timed out waiting for migration UI');
}

Future<void> openOwnerMigration(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(StartupAccessGate(
      login: _StartupOwner(),
      ownerBuilder: (_) => MaterialApp(
          navigatorObservers: [RecordMigrationRouteObserver()],
          home: const OwnerRecordMigrationGate(child: Text(_dashboard)))));
  await waitForMigrationWidget(tester, find.text('Open my Neura'));
  await tester.tap(find.text('Open my Neura'));
  await waitForMigrationWidget(tester, find.text('Unlock'));
  await tester.enterText(
      find.byType(TextField).first, syntheticMigrationPhrase);
  await tester.tap(find.text('Unlock'));
  await waitForMigrationWidget(tester, find.text(_authorize));
  expect(find.text(_dashboard), findsNothing);
}

Future<void> authorizeMigration(WidgetTester tester, DataWipeFixture f,
    {required bool succeeds,
    String password = syntheticMigrationPhrase}) async {
  await tester.enterText(find.byKey(const Key('migration-password')), password);
  await tester.ensureVisible(find.text(_authorize));
  await tester.pumpAndSettle();
  final submit = tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, _authorize))
      .onPressed!;
  await fixtureAsync(tester, f, submit as Future<void> Function());
  final expected = succeeds
      ? find.text(_dashboard)
      : find.textContaining('Migration did not complete');
  await waitForMigrationWidget(tester, expected);
  expect(expected, findsOneWidget);
  if (!succeeds) expect(find.text(_dashboard), findsNothing);
  f.expectIsolation();
}

Future<void> closeOwnerMigration(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}
