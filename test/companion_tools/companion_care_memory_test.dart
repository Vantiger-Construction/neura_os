import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/companion_tools/companion_tools_service.dart';
import 'package:neuro_companion/companion_tools/companion_tools_store.dart';
import 'package:neuro_companion/encrypted_memory/companion_memory_service.dart';
import 'package:neuro_companion/modules/memory/memory_screen.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import '../helpers/companion_memory_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(CompanionPrivacy.reveal);
  test(
      'care records use the production encrypted envelope across an owner restart',
      () async {
    final f = await CompanionMemoryFixture.create();
    await f.disk.run(() async {
      final service = CompanionToolsService();
      addTearDown(service.dispose);
      await service.load(current: () => true);
      await service.saveChapter(
          service.beginChange(directUserGesture: true, current: () => true),
          CompanionChapter(
              id: 'fictional-chapter',
              title: 'Fictional move',
              context: 'Fictional private packing note',
              reviewAt: DateTime.now().add(const Duration(days: 2))));
      final raw = NeuraPrefsCache.prefs
          .getString(EncryptedCompanionToolsStore.storageKey)!;
      expect(raw, isNot(contains('Fictional')));
      expect(raw, isNot(contains('packing')));
      final restart = CompanionToolsService();
      addTearDown(restart.dispose);
      expect(restart.data.chapters, isEmpty);
      await restart.load(current: () => true);
      expect(restart.data.chapters.single.context,
          'Fictional private packing note');
      expect(f.disk.networkAttempts, 0);
    });
  });
  Future<CompanionMemoryFixture> reviewed(WidgetTester tester) async {
    late CompanionMemoryFixture f;
    await tester.runAsync(() async {
      f = await CompanionMemoryFixture.create();
      await f.disk.run(() async {
        await f.seed('Fictional older preference');
        await f.seed('Fictional newer preference');
      });
    });
    await tester
        .pumpWidget(MaterialApp(home: MemoryScreen(memoryService: f.memory)));
    await tester.runAsync(() async {
      await tester.tap(find.text('Review saved notes on this device'));
      await f.crypto.decrypted.future;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit or forget note').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare a possible conflict'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit or forget note').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare a possible conflict'));
    await tester.pumpAndSettle();
    return f;
  }

  testWidgets(
      'comparison makes no automatic truth choice and needs a fresh exact correction',
      (tester) async {
    final f = await reviewed(tester);
    expect(find.text('Resolve conflicting memories'), findsOneWidget);
    expect(find.textContaining('Both may describe different circumstances'),
        findsOneWidget);
    await tester.tap(find.text('Review second as outdated'));
    await tester.pumpAndSettle();
    expect(find.text('Mark this note outdated?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Mark outdated'));
    await tester.pump(const Duration(milliseconds: 350));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final grant = f.grant(CompanionMemoryUse.review);
      final records =
          await f.memory.recall(grant, use: CompanionMemoryUse.review);
      expect(records.where(CompanionMemoryService.isOutdated), hasLength(1));
      expect(records, hasLength(2));
      grant.revoke();
    });
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'privacy redacts both open comparison statements and disables their changes',
      (tester) async {
    await reviewed(tester);
    CompanionPrivacy.hide();
    await tester.pump();
    expect(find.text('Fictional older preference'), findsNothing);
    expect(find.text('Fictional newer preference'), findsNothing);
    expect(find.text('Review second as outdated'), findsNothing);
    await tester.tap(find.text('Keep both'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
