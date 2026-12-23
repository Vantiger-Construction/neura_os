import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neuro_companion/planner/neura_planner_entry.dart';
import 'package:neuro_companion/planner/neura_planner_store.dart';

import '../helpers/synthetic_device_key.dart';

class _RecordingScheduler implements PlannerReminderScheduler {
  final scheduled = <String, DateTime>{};
  final cancelled = <String>[];

  @override
  Future<void> schedulePlannerReminder(NeuraPlannerEntry entry) async {
    scheduled[entry.id] = entry.reminderAt!;
  }

  @override
  Future<void> cancelPlannerReminder(String entryId) async {
    cancelled.add(entryId);
    scheduled.remove(entryId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingScheduler scheduler;
  late NeuraPlannerStore store;
  final now = DateTime.now();
  final tomorrow = DateTime(now.year, now.month, now.day + 1);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await resetSyntheticDeviceKey();
    scheduler = _RecordingScheduler();
    store = NeuraPlannerStore.forTesting(scheduler: scheduler);
  });

  test('saves entries encrypted and lists them earliest first', () async {
    await store.create(
      title: 'Synthetic late lunch',
      day: tomorrow,
      minutes: 14 * 60,
    );
    await store.create(
      kind: NeuraPlannerKind.bill,
      title: 'Synthetic phone bill',
      day: tomorrow,
    );
    await store.create(
        title: 'Synthetic breakfast', day: tomorrow, minutes: 8 * 60);

    final titles = (await store.all()).map((e) => e.title).toList();
    expect(titles, [
      'Synthetic phone bill',
      'Synthetic breakfast',
      'Synthetic late lunch',
    ]);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(NeuraPlannerStore.storageKey)!;
    expect(raw, isNot(contains('Synthetic')));

    // A fresh store reads the same entries back from the device.
    final reopened = NeuraPlannerStore.forTesting(scheduler: scheduler);
    expect((await reopened.all()).map((e) => e.title), titles);
  });

  test('a reminder is scheduled only when asked and in the future', () async {
    final reminded = await store.create(
      title: 'Synthetic appointment',
      day: tomorrow,
      minutes: 10 * 60,
      remind: true,
    );
    final quiet = await store.create(title: 'Synthetic note', day: tomorrow);
    final past = await store.create(
      title: 'Synthetic old thing',
      day: DateTime(now.year - 1, 1, 1),
      remind: true,
    );

    expect(scheduler.scheduled, {reminded.id: reminded.reminderAt});
    expect(scheduler.cancelled, containsAll([quiet.id, past.id]));
  });

  test('reminders stay off while the preference is off', () async {
    final off = NeuraPlannerStore.forTesting(
      scheduler: scheduler,
      remindersEnabled: () => false,
    );
    await off.create(title: 'Synthetic', day: tomorrow, remind: true);
    expect(scheduler.scheduled, isEmpty);
  });

  test('update, delete and restore', () async {
    final entry = await store.create(
      title: 'Synthetic haircut',
      day: tomorrow,
      minutes: 9 * 60,
      remind: true,
    );
    final moved = await store.update(entry.copyWith(minutes: 11 * 60));
    expect(moved!.start.hour, 11);
    expect(scheduler.scheduled[entry.id]!.hour, 11);

    final removed = await store.delete(entry.id);
    expect(removed!.id, entry.id);
    expect(await store.all(), isEmpty);
    expect(scheduler.scheduled, isEmpty);

    await store.restore(removed);
    expect((await store.all()).single.start.hour, 11);
    expect(scheduler.scheduled, contains(entry.id));

    expect(await store.update(entry.copyWith(title: 'x')), isNotNull);
    expect(await store.delete('missing'), isNull);
    expect(
      await store.update(NeuraPlannerEntry(
        id: 'missing',
        title: 'Synthetic',
        day: tomorrow,
        createdAt: now,
      )),
      isNull,
    );
  });

  test('between returns the asked days only', () async {
    await store.create(title: 'Synthetic today', day: now);
    await store.create(title: 'Synthetic tomorrow', day: tomorrow);
    final onlyTomorrow = await store.between(tomorrow, tomorrow);
    expect(onlyTomorrow.map((e) => e.title), ['Synthetic tomorrow']);
  });

  test('an entry needs a title', () async {
    await expectLater(
      store.create(title: '   ', day: tomorrow),
      throwsArgumentError,
    );
  });

  test('a withdrawn request never reaches storage', () async {
    var allowed = true;
    final pending = store.create(
      title: 'Synthetic',
      day: tomorrow,
      stillAllowed: () => allowed,
    );
    allowed = false;
    await expectLater(pending, throwsStateError);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(NeuraPlannerStore.storageKey), isFalse);
  });

  test('a wipe closes the store', () async {
    store.suspendForDataWipe();
    await expectLater(
      store.create(title: 'Synthetic', day: tomorrow),
      throwsStateError,
    );
  });

  test('listeners hear about changes', () async {
    var heard = 0;
    store.addListener(() => heard++);
    final entry = await store.create(title: 'Synthetic', day: tomorrow);
    await store.delete(entry.id);
    expect(heard, 2);
  });
}
