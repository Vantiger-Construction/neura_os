import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/care/models/personal_safety_plan.dart';
import 'package:neuro_companion/care/screens/personal_safety_plan_screen.dart';
import 'package:neuro_companion/care/services/personal_safety_plan_store.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';

import '../helpers/data_wipe_fixture.dart';

/// Every entry below is synthetic.
PersonalSafetyPlan _synthetic() => PersonalSafetyPlan(entries: {
      SafetyPlanSection.warningSigns: ['Synthetic sign: not sleeping'],
      SafetyPlanSection.copingOnMyOwn: ['Synthetic step: a slow walk', '  '],
      SafetyPlanSection.peopleToAsk: ['Synthetic friend, 555-0100'],
    });

class _MemoryStore extends Fake implements PersonalSafetyPlanStore {
  _MemoryStore([PersonalSafetyPlan? plan])
      : plan = plan ?? PersonalSafetyPlan();

  PersonalSafetyPlan plan;
  bool fail = false;
  int saves = 0;

  @override
  Future<PersonalSafetyPlan> load() async => plan;

  @override
  Future<PersonalSafetyPlan> save(PersonalSafetyPlan next) async {
    saves++;
    if (fail) throw StateError('Synthetic save failure');
    return plan = next;
  }
}

void main() {
  group('PersonalSafetyPlan', () {
    test('drops blank items and keeps the section order', () {
      final plan = _synthetic();
      expect(plan[SafetyPlanSection.copingOnMyOwn],
          ['Synthetic step: a slow walk']);
      expect(plan[SafetyPlanSection.saferSpace], isEmpty);
      expect(PersonalSafetyPlan().isEmpty, isTrue);
      expect(plan.isEmpty, isFalse);
      expect(SafetyPlanSection.values.first, SafetyPlanSection.warningSigns);
      expect(SafetyPlanSection.values.last, SafetyPlanSection.whatMatters);
    });

    test('round trips and skips parts it does not know', () {
      final map = _synthetic().toMap();
      (map['entries'] as Map)['fromALaterVersion'] = ['Synthetic'];
      final back = PersonalSafetyPlan.fromMap(map);
      for (final section in SafetyPlanSection.values) {
        expect(back[section], _synthetic()[section], reason: section.name);
      }
    });

    test('caps how much one part holds', () {
      final plan = PersonalSafetyPlan(entries: {
        SafetyPlanSection.whatMatters: [
          for (var i = 0; i < 40; i++) 'Synthetic reason $i',
        ],
      });
      expect(plan[SafetyPlanSection.whatMatters],
          hasLength(PersonalSafetyPlan.maxItemsPerSection));
    });
  });

  group('PersonalSafetyPlanStore', () {
    test('saves encrypted, reads back, and is removed by the wipe', () async {
      final f = await DataWipeFixture.create();
      await f.run(() async {
        final store = PersonalSafetyPlanStore.instance;
        store.documentsDirectory = () async => f.documents;
        addTearDown(() {
          store.resetWipeForTesting();
        });
        expect((await store.load()).isEmpty, isTrue);

        final saved = await store.save(_synthetic());
        expect(saved.updatedAt, isNotNull);
        final file = File(
          '${f.documents.path}/${PersonalSafetyPlanStore.directoryName}'
          '/plan.json',
        );
        expect(await file.exists(), isTrue);
        final onDisk = await file.readAsString();
        expect(onDisk, isNot(contains('Synthetic')));
        expect(onDisk, isNot(contains('555-0100')));

        final loaded = await store.load();
        expect(loaded[SafetyPlanSection.peopleToAsk],
            ['Synthetic friend, 555-0100']);

        await NeuraDataWipeService.wipeAllLocalData();
        expect(await file.exists(), isFalse);
        expect(await file.parent.exists(), isFalse);
        await expectLater(store.save(_synthetic()), throwsStateError);
        expect((await store.load()).isEmpty, isTrue);
        MemoryCrypto.resumeAfterDataWipe();
      });
    });

    test('an unreadable file opens as an empty plan', () async {
      final f = await DataWipeFixture.create();
      await f.run(() async {
        final store = PersonalSafetyPlanStore.instance;
        store.documentsDirectory = () async => f.documents;
        addTearDown(store.resetWipeForTesting);
        await f.seed('${f.documents.path}/neura_safety_plan/plan.json');
        expect((await store.load()).isEmpty, isTrue);
      });
    });
  });

  group('PersonalSafetyPlanScreen', () {
    Future<_MemoryStore> pump(WidgetTester tester,
        [PersonalSafetyPlan? plan]) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryStore(plan);
      await tester.pumpWidget(MaterialApp(
        home: PersonalSafetyPlanScreen(store: store, localeName: 'en-US'),
      ));
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('shows every part in order with the local crisis line',
        (tester) async {
      await pump(tester);
      expect(find.text('My safety plan'), findsOneWidget);
      expect(find.textContaining('988'), findsOneWidget);
      expect(find.text('Get help now'), findsOneWidget);
      double? last;
      for (final (i, section) in SafetyPlanSection.values.indexed) {
        final title = find.text('${i + 1}. ${section.title}');
        expect(title, findsOneWidget, reason: section.name);
        final y = tester.getTopLeft(title).dy;
        if (last != null) expect(y, greaterThan(last));
        last = y;
      }
    });

    testWidgets('adds and removes items, saving each change', (tester) async {
      final store = await pump(tester);
      final part = find.byKey(const ValueKey('safety-plan-copingOnMyOwn'));
      await tester.enterText(
        find.descendant(of: part, matching: find.byType(TextField)),
        'Synthetic step: cold water on my face',
      );
      await tester
          .tap(find.descendant(of: part, matching: find.byTooltip('Add')));
      await tester.pumpAndSettle();
      expect(store.saves, 1);
      expect(store.plan[SafetyPlanSection.copingOnMyOwn],
          ['Synthetic step: cold water on my face']);
      expect(find.text('Saved on this device.'), findsOneWidget);

      await tester.tap(
          find.byTooltip('Remove “Synthetic step: cold water on my face”'));
      await tester.pumpAndSettle();
      expect(store.saves, 2);
      expect(store.plan[SafetyPlanSection.copingOnMyOwn], isEmpty);
    });

    testWidgets('a failed save keeps the plan as it was', (tester) async {
      final store = await pump(tester, _synthetic());
      store.fail = true;
      await tester.tap(find.byTooltip('Remove “Synthetic sign: not sleeping”'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic sign: not sleeping'), findsOneWidget);
      expect(find.text('Could not save that change. Please try again.'),
          findsOneWidget);
    });
  });
}
