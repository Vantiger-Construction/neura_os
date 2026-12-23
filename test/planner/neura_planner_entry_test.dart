import 'package:flutter_test/flutter_test.dart';

import 'package:neuro_companion/planner/neura_planner_entry.dart';

void main() {
  final created = DateTime(2030, 1, 2, 8);

  test('keeps a local day and time and round-trips through JSON', () {
    final entry = NeuraPlannerEntry(
      id: 'a',
      kind: NeuraPlannerKind.appointment,
      title: 'Synthetic dentist visit',
      day: DateTime(2030, 3, 4, 17, 30),
      minutes: 15 * 60 + 30,
      note: 'Bring the card',
      remind: true,
      createdAt: created,
      addedByNeura: true,
    );
    expect(entry.day, DateTime(2030, 3, 4));
    expect(entry.start, DateTime(2030, 3, 4, 15, 30));
    expect(entry.reminderAt, DateTime(2030, 3, 4, 15, 30));

    final copy = NeuraPlannerEntry.fromJson(entry.toJson());
    expect(copy.toJson(), entry.toJson());
    expect(copy.kind, NeuraPlannerKind.appointment);
    expect(copy.addedByNeura, isTrue);
  });

  test('an all-day entry reminds in the morning, and only when asked', () {
    final bill = NeuraPlannerEntry(
      id: 'b',
      kind: NeuraPlannerKind.bill,
      title: 'Synthetic water bill',
      day: DateTime(2030, 5, 1),
      remind: true,
      createdAt: created,
    );
    expect(bill.allDay, isTrue);
    expect(bill.reminderAt,
        DateTime(2030, 5, 1, NeuraPlannerEntry.allDayReminderHour));
    expect(bill.copyWith(remind: false).reminderAt, isNull);
  });

  test('cleans titles and notes and limits their length', () {
    final entry = NeuraPlannerEntry(
      id: 'c',
      title: '  Call\u0000 the\n\tbank  ',
      day: DateTime(2030, 1, 1),
      note: 'line one\r\nline two\u0007',
      createdAt: created,
    );
    expect(entry.title, 'Call the bank');
    expect(entry.note, 'line one\nline two');
    expect(
      NeuraPlannerEntry.cleanTitle('x' * 500).length,
      NeuraPlannerEntry.maxTitle,
    );
    expect(
      NeuraPlannerEntry.cleanNote('y' * 500).length,
      NeuraPlannerEntry.maxNote,
    );
  });

  test('copyWith can clear the time', () {
    final entry = NeuraPlannerEntry(
      id: 'd',
      title: 'Synthetic party',
      day: DateTime(2030, 1, 1),
      minutes: 600,
      createdAt: created,
    );
    expect(entry.copyWith(clearTime: true).allDay, isTrue);
    expect(entry.copyWith(minutes: 60).minutes, 60);
  });

  test('day keys must be real calendar days', () {
    expect(NeuraPlannerEntry.parseDayKey('2030-02-28'), DateTime(2030, 2, 28));
    expect(() => NeuraPlannerEntry.parseDayKey('2030-02-30'),
        throwsFormatException);
    expect(
        () => NeuraPlannerEntry.parseDayKey('tomorrow'), throwsFormatException);
  });

  test('unknown kinds read back as events', () {
    final json = NeuraPlannerEntry(
      id: 'e',
      title: 'Synthetic',
      day: DateTime(2030, 1, 1),
      createdAt: created,
    ).toJson()
      ..['kind'] = 'mystery';
    expect(NeuraPlannerEntry.fromJson(json).kind, NeuraPlannerKind.event);
  });
}
