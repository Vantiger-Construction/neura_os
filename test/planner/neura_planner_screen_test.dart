import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neuro_companion/planner/neura_planner_entry.dart';
import 'package:neuro_companion/planner/neura_planner_screen.dart';
import 'package:neuro_companion/planner/neura_planner_store.dart';

import '../helpers/synthetic_device_key.dart';

class _NoReminders implements PlannerReminderScheduler {
  @override
  Future<void> schedulePlannerReminder(NeuraPlannerEntry entry) async {}

  @override
  Future<void> cancelPlannerReminder(String entryId) async {}
}

void main() {
  late NeuraPlannerStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await resetSyntheticDeviceKey();
    store = NeuraPlannerStore.forTesting(scheduler: _NoReminders());
  });

  // Storage encryption runs on real async work, so let it finish between
  // frames instead of waiting for a settle that a spinner would prevent.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(WidgetTester tester) async {
    await tester
        .pumpWidget(MaterialApp(home: NeuraPlannerScreen(store: store)));
    await settle(tester);
  }

  testWidgets('shows a friendly empty state', (tester) async {
    await pump(tester);
    expect(find.textContaining('Nothing planned yet'), findsOneWidget);
  });

  testWidgets('adds an entry through the editor', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Add'));
    await settle(tester);
    await tester.tap(find.text('Bill due'));
    await tester.enterText(
        find.widgetWithText(TextField, 'What is it?'), 'Synthetic rent');
    await tester.tap(find.text('Save'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    final saved = await tester.runAsync(store.all);
    expect(saved!.single.title, 'Synthetic rent');
    expect(saved.single.kind, NeuraPlannerKind.bill);
    expect(find.text('Synthetic rent'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
  });

  testWidgets('removing asks first and can be undone', (tester) async {
    final now = DateTime.now();
    await tester.runAsync(() => store.create(
          title: 'Synthetic checkup',
          day: now,
          minutes: 23 * 60 + 59,
          addedByNeura: true,
        ));
    await pump(tester);
    expect(find.textContaining('Added by Neura'), findsOneWidget);

    await tester.tap(find.text('Synthetic checkup'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(find.text('Remove this from your planner?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(await tester.runAsync(store.all), isEmpty);

    await tester.tap(find.text('Undo'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(
        (await tester.runAsync(store.all))!.single.title, 'Synthetic checkup');
  });
}
