import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/care/screens/care_check_in_later_card.dart';
import 'package:neuro_companion/care/services/care_check_in_later_store.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/modules/support/crisis_support_prompt.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';

import '../helpers/data_wipe_fixture.dart';

class _MemoryStore extends Fake implements CareCheckInLaterStore {
  _MemoryStore([this.pending]);

  CareCheckInLater? pending;
  int clears = 0;

  @override
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  @override
  Future<CareCheckInLater?> load() async => pending;

  @override
  Future<CareCheckInLater> schedule(DateTime dueAt, {DateTime? now}) async {
    changes.value++;
    return pending = CareCheckInLater(askedAt: now ?? _now, dueAt: dueAt);
  }

  @override
  Future<void> clear() async {
    clears++;
    pending = null;
    changes.value++;
  }
}

final _now = DateTime(2026, 12, 23, 14);

void main() {
  setUp(() {
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
  });
  tearDown(() {
    SafeBoot.instance.safeMode.value = false;
  });

  group('CareCheckInLater', () {
    test('choices land a few hours later or at 9 the next morning', () {
      expect(CareCheckInLater.laterToday(_now), DateTime(2026, 12, 23, 17));
      expect(CareCheckInLater.tomorrowMorning(_now), DateTime(2026, 12, 24, 9));
      expect(CareCheckInLater.tomorrowMorning(DateTime(2026, 12, 31, 23)),
          DateTime(2027, 1, 1, 9));
    });

    test('is due at its time and lapses three days later', () {
      final c = CareCheckInLater(askedAt: _now, dueAt: _now);
      expect(c.isDue(_now.subtract(const Duration(minutes: 1))), isFalse);
      expect(c.isDue(_now), isTrue);
      expect(c.hasLapsed(_now.add(const Duration(days: 2))), isFalse);
      expect(c.hasLapsed(_now.add(const Duration(days: 3))), isTrue);
    });

    test('keeps only two times', () {
      final map = CareCheckInLater(askedAt: _now, dueAt: _now).toMap();
      expect(map.keys, unorderedEquals(<String>['asked', 'due']));
    });
  });

  group('CareCheckInLaterStore', () {
    test('saves encrypted, clears, and is removed by the wipe', () async {
      final f = await DataWipeFixture.create();
      await f.run(() async {
        final store = CareCheckInLaterStore.instance;
        store.documentsDirectory = () async => f.documents;
        addTearDown(store.resetWipeForTesting);
        expect(await store.load(), isNull);

        final due = DateTime(2026, 12, 24, 9);
        final before = store.changes.value;
        await store.schedule(due, now: _now);
        expect(store.changes.value, greaterThan(before));
        final file = File('${f.documents.path}/'
            '${CareCheckInLaterStore.directoryName}/check_in.json');
        expect(await file.readAsString(), isNot(contains('2026-12-24')));
        expect((await store.load())!.dueAt, due);

        await store.clear();
        expect(await store.load(), isNull);
        await store.schedule(due, now: _now);

        await NeuraDataWipeService.wipeAllLocalData();
        expect(await file.parent.exists(), isFalse);
        await expectLater(store.schedule(due), throwsStateError);
        expect(await store.load(), isNull);
        MemoryCrypto.resumeAfterDataWipe();
      });
    });

    test('an unreadable file reads as no check-in', () async {
      final f = await DataWipeFixture.create();
      await f.run(() async {
        final store = CareCheckInLaterStore.instance;
        store.documentsDirectory = () async => f.documents;
        addTearDown(store.resetWipeForTesting);
        await f.seed('${f.documents.path}/neura_care_check_in/check_in.json');
        expect(await store.load(), isNull);
      });
    });
  });

  group('CareCheckInLaterCard', () {
    Future<_MemoryStore> pump(WidgetTester tester, CareCheckInLater? pending,
        {DateTime? now}) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryStore(pending);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CareCheckInLaterCard(
            store: store,
            now: () => now ?? _now,
            checkInBuilder: (_) => const Text('Synthetic check-in'),
            safetyPlanBuilder: (_) => const Text('Synthetic plan'),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('shows nothing when no check-in was asked for', (tester) async {
      await pump(tester, null);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('before it is due, says when and can be cancelled',
        (tester) async {
      final store = await pump(tester,
          CareCheckInLater(askedAt: _now, dueAt: DateTime(2026, 12, 24, 9)));
      expect(find.byKey(const ValueKey('care-check-in-later-pending')),
          findsOneWidget);
      expect(find.textContaining('tomorrow, around 9:00 AM'), findsOneWidget);
      expect(find.text('Here on Today. No notifications.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.clears, 1);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('once due, asks how they are and opens a check-in',
        (tester) async {
      final store = await pump(
          tester,
          CareCheckInLater(
              askedAt: _now, dueAt: _now.add(const Duration(hours: 3))),
          now: _now.add(const Duration(hours: 4)));
      expect(find.text(CareCheckInLaterCard.dueTitle), findsOneWidget);
      expect(find.text(CareCheckInLaterCard.dueBody), findsOneWidget);
      expect(find.text('Open my safety plan'), findsOneWidget);
      await tester.tap(find.text('Check in now'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic check-in'), findsOneWidget);
      expect(store.clears, 1);
    });

    testWidgets('"I’m okay for now" clears it', (tester) async {
      final store =
          await pump(tester, CareCheckInLater(askedAt: _now, dueAt: _now));
      await tester.tap(find.text('I’m okay for now'));
      await tester.pumpAndSettle();
      expect(store.clears, 1);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('a lapsed check-in is cleared without showing', (tester) async {
      final store = await pump(
          tester, CareCheckInLater(askedAt: _now, dueAt: _now),
          now: _now.add(const Duration(days: 4)));
      expect(find.byType(Card), findsNothing);
      expect(store.clears, 1);
    });

    testWidgets('hidden in Safe Mode', (tester) async {
      SafeBoot.instance.safeMode.value = true;
      await pump(tester, CareCheckInLater(askedAt: _now, dueAt: _now));
      expect(find.byType(Card), findsNothing);
    });
  });

  group('crisis sheet', () {
    Future<BuildContext> host(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext captured;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: (context) {
          captured = context;
          return const SizedBox.expand();
        })),
      ));
      return captured;
    }

    testWidgets('offers a later check-in only when the person picks a time',
        (tester) async {
      final store = _MemoryStore();
      final context = await host(tester);
      unawaited(CrisisSupportPrompt.afterSave(
          context, 'Synthetic entry: some nights I want to die.',
          localeName: 'en-US',
          youth: false,
          offerCheckInLater: true,
          checkInStore: store));
      await tester.pumpAndSettle();
      expect(store.pending, isNull);

      await tester.ensureVisible(find.text('Check in with me later'));
      await tester.tap(find.text('Check in with me later'));
      await tester.pumpAndSettle();
      expect(store.pending, isNull, reason: 'nothing saved before a choice');
      expect(
          find.text(CrisisSupportPrompt.checkInLaterQuestion), findsOneWidget);
      await tester.ensureVisible(find.text('Tomorrow morning'));
      await tester.tap(find.text('Tomorrow morning'));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('check-in-later-saved')), findsOneWidget);
      expect(find.textContaining('No notifications'), findsOneWidget);
      expect(store.pending!.dueAt.hour, 9);
    });

    testWidgets('is not offered where it cannot be shown', (tester) async {
      final context = await host(tester);
      unawaited(CrisisSupportPrompt.afterSave(
          context, 'Synthetic entry: some nights I want to die.',
          localeName: 'en-US', youth: false, offerCheckInLater: false));
      await tester.pumpAndSettle();
      expect(find.text('Check in with me later'), findsNothing);
      expect(find.text('See crisis contacts'), findsOneWidget);
    });
  });
}
