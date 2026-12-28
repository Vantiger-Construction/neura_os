import 'package:flutter_test/flutter_test.dart';

import 'package:neuro_companion/neura_shell/neura_planner_keeper.dart';
import 'package:neuro_companion/planner/neura_planner_entry.dart';
import 'package:neuro_companion/planner/neura_planner_request.dart';

void main() {
  final now = DateTime(2030, 6, 10, 9);

  NeuraPlannerRequest parse(Map<String, dynamic> input) {
    final result = NeuraPlannerRequest.parse(input, now: now);
    expect(result.error, isNull);
    return result.request!;
  }

  String? error(Map<String, dynamic> input) =>
      NeuraPlannerRequest.parse(input, now: now).error;

  NeuraPlannerEntry entry(String id, String title, DateTime day,
          {int? minutes}) =>
      NeuraPlannerEntry(
        id: id,
        title: title,
        day: day,
        minutes: minutes,
        createdAt: now,
      );

  group('add', () {
    test('reads a full appointment', () {
      final request = parse({
        'action': 'add',
        'kind': 'appointment',
        'title': '  Synthetic dentist ',
        'date': '2030-06-12',
        'time': '15:30',
        'note': 'Bring the form',
        'remind': true,
      });
      expect(request.action, NeuraPlannerAction.add);
      expect(request.kind, NeuraPlannerKind.appointment);
      expect(request.title, 'Synthetic dentist');
      expect(request.day, DateTime(2030, 6, 12));
      expect(request.minutes, 15 * 60 + 30);
      expect(request.remind, isTrue);
    });

    test('defaults to a whole-day event without a reminder', () {
      final request =
          parse({'action': 'add', 'title': 'Synthetic', 'date': '2030-06-10'});
      expect(request.kind, NeuraPlannerKind.event);
      expect(request.minutes, isNull);
      expect(request.remind, isFalse);
    });

    test('refuses what it cannot use', () {
      expect(error({'action': 'remove'}), contains('action'));
      expect(error({'action': 'add', 'date': '2030-06-12'}), contains('title'));
      expect(error({'action': 'add', 'title': 'x'}), contains('date'));
      expect(error({'action': 'add', 'title': 'x', 'date': 'next tuesday'}),
          contains('not a date'));
      expect(error({'action': 'add', 'title': 'x', 'date': '2030-06-09'}),
          contains('passed'));
      expect(error({'action': 'add', 'title': 'x', 'date': '2099-01-01'}),
          contains('too far'));
      expect(
          error({
            'action': 'add',
            'title': 'x',
            'date': '2030-06-12',
            'time': '3pm'
          }),
          contains('24-hour'));
      expect(
          error({
            'action': 'add',
            'title': 'x',
            'date': '2030-06-12',
            'kind': 'meeting'
          }),
          contains('unknown kind'));
    });
  });

  group('change', () {
    test('needs a way to find the entry and something to change', () {
      expect(error({'action': 'change', 'time': '10:00'}), contains('match'));
      expect(error({'action': 'change', 'match_title': 'dentist'}),
          contains('new value'));
    });

    test('matches on title words and day, from today on by default', () {
      final entries = [
        entry('a', 'Synthetic Dentist visit', DateTime(2030, 6, 12)),
        entry('b', 'Synthetic dentist', DateTime(2030, 6, 1)),
        entry('c', 'Synthetic haircut', DateTime(2030, 6, 12)),
      ];
      final byTitle = parse(
          {'action': 'change', 'match_title': 'dentist', 'time': '11:00'});
      expect(byTitle.matches(entries, now: now).map((e) => e.id), ['a']);

      final byDay = parse(
          {'action': 'change', 'match_date': '2030-06-12', 'time': '11:00'});
      expect(byDay.matches(entries, now: now).map((e) => e.id), ['a', 'c']);

      final past = parse({
        'action': 'change',
        'match_title': 'dentist',
        'match_date': '2030-06-01',
        'note': 'Moved'
      });
      expect(past.matches(entries, now: now).map((e) => e.id), ['b']);
    });

    test('applies only what changes and marks it as Neura\'s', () {
      final original = entry('a', 'Synthetic dentist', DateTime(2030, 6, 12),
          minutes: 9 * 60);
      final moved = parse({
        'action': 'change',
        'match_title': 'dentist',
        'date': '2030-06-13',
        'time': 'all_day',
      }).applyTo(original);
      expect(moved.title, 'Synthetic dentist');
      expect(moved.day, DateTime(2030, 6, 13));
      expect(moved.allDay, isTrue);
      expect(moved.addedByNeura, isTrue);
    });
  });

  test('arguments round-trip, and a change needs its matched entry', () {
    final add = parse({
      'action': 'add',
      'kind': 'bill',
      'title': 'Synthetic rent',
      'date': '2030-07-01',
      'remind': true,
    });
    final back =
        NeuraPlannerRequest.fromArguments(add.toArguments(), now: now)!;
    expect(back.toArguments(), add.toArguments());
    // An add never carries an entry id.
    expect(
      NeuraPlannerRequest.fromArguments({...add.toArguments(), 'entry_id': 'x'},
          now: now),
      isNull,
    );

    final change =
        parse({'action': 'change', 'match_title': 'rent', 'time': '08:00'});
    expect(NeuraPlannerRequest.fromArguments(change.toArguments(), now: now),
        isNull);
    final resolved = NeuraPlannerRequest.fromArguments(
        change.withEntry('e1').toArguments(),
        now: now)!;
    expect(resolved.entryId, 'e1');
    expect(resolved.minutes, 8 * 60);
  });

  group('keeper', () {
    late bool safeMode;
    late NeuraPlannerKeeper keeper;
    late NeuraPlannerRequest add;

    setUp(() {
      add =
          parse({'action': 'add', 'title': 'Synthetic', 'date': '2030-06-11'});
      safeMode = false;
      keeper = NeuraPlannerKeeper(safeMode: () => safeMode);
    });

    test('keeps one change per reply until it ends', () {
      expect(keeper.request(add, owner: 'r1'), isTrue);
      expect(keeper.request(add, owner: 'r1'), isFalse);
      expect(keeper.settle('r2'), isNull);
      expect(keeper.settle('r1'), same(add));
      expect(keeper.settle('r1'), isNull);
    });

    test('a stopped reply drops its change', () {
      keeper.request(add, owner: 'r1');
      keeper.drop('r1');
      expect(keeper.settle('r1'), isNull);
    });

    test('nothing is kept in Safe Mode', () {
      safeMode = true;
      expect(keeper.request(add, owner: 'r1'), isFalse);
      safeMode = false;
      keeper.request(add, owner: 'r1');
      safeMode = true;
      expect(keeper.settle('r1'), isNull);
    });

    test('an unmatched change is refused', () {
      final change =
          parse({'action': 'change', 'match_title': 'x', 'note': 'y'});
      expect(keeper.request(change, owner: 'r1'), isFalse);
      expect(keeper.request(change.withEntry('e'), owner: 'r1'), isTrue);
    });
  });
}
