import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neuro_companion/modules/pay_it_forward/goodwill_models.dart';
import 'package:neuro_companion/planner/neura_planner_entry.dart';
import 'package:neuro_companion/relationships/models/neura_promise.dart';
import 'package:neuro_companion/wellness/neura_notices.dart';
import 'package:neuro_companion/wellness/neura_notices_card.dart';

void main() {
  final now = DateTime(2030, 6, 10, 9);

  NeuraPlannerEntry entry(
    String title,
    DateTime day, {
    NeuraPlannerKind kind = NeuraPlannerKind.event,
    int? minutes,
    bool remind = false,
  }) =>
      NeuraPlannerEntry(
        id: title,
        kind: kind,
        title: title,
        day: day,
        minutes: minutes,
        remind: remind,
        createdAt: now,
      );

  group('NeuraNotices', () {
    test('offers a reminder for a bill due tomorrow, first', () {
      final notices = NeuraNotices.from(now: now, planner: [
        entry('Synthetic party', DateTime(2030, 6, 10), minutes: 18 * 60),
        entry('Synthetic rent', DateTime(2030, 6, 11),
            kind: NeuraPlannerKind.bill),
      ]);
      expect(
          notices.first.text, contains('“Synthetic party” is today at 18:00'));
      final bill = notices.singleWhere((n) => n.text.contains('rent'));
      expect(
          bill.text,
          'Your bill “Synthetic rent” is due tomorrow. '
          'Want a reminder?');
      expect(bill.action, NeuraNoticeAction.remindMe);
      expect(bill.entryId, 'Synthetic rent');
    });

    test('skips what is past, far off, a note, or already reminded', () {
      final notices = NeuraNotices.from(now: now, planner: [
        entry('Synthetic earlier', DateTime(2030, 6, 10), minutes: 8 * 60),
        entry('Synthetic later week', DateTime(2030, 6, 14)),
        entry('Synthetic jot', DateTime(2030, 6, 10),
            kind: NeuraPlannerKind.note),
        entry('Synthetic dentist', DateTime(2030, 6, 10),
            kind: NeuraPlannerKind.appointment, minutes: 15 * 60, remind: true),
      ]);
      expect(notices, hasLength(1));
      expect(
          notices.single.text, 'You have “Synthetic dentist” today at 15:00.');
      expect(notices.single.action, NeuraNoticeAction.openPlanner);
    });

    test('a promise due within a day is noticed', () {
      final notices = NeuraNotices.from(now: now, promises: [
        NeuraPromise(
          id: 'p',
          description: 'Synthetic call back',
          createdAt: now,
          dueAt: DateTime(2030, 6, 10, 17),
        ),
        NeuraPromise(
          id: 'q',
          description: 'Synthetic someday',
          createdAt: now,
          dueAt: DateTime(2030, 6, 20),
        ),
      ]);
      expect(notices.single.text,
          'Your promise “Synthetic call back” is due today at 17:00.');
      expect(notices.single.action, NeuraNoticeAction.openPromises);
    });

    test('a live kindness streak gets a gentle nudge', () {
      KindnessAct act(DateTime t) =>
          KindnessAct(timestamp: t, category: 'other', note: '');
      final alive = NeuraNotices.from(
          now: now, kindActs: [act(DateTime(2030, 6, 9, 12))], kindStreak: 3);
      expect(alive.single.text, contains('kind 3 days in a row'));
      expect(alive.single.action, NeuraNoticeAction.logKindAct);

      final doneToday = NeuraNotices.from(
          now: now,
          kindActs: [
            act(DateTime(2030, 6, 9, 12)),
            act(DateTime(2030, 6, 10, 8)),
          ],
          kindStreak: 4);
      expect(doneToday, isEmpty);

      final broken = NeuraNotices.from(
          now: now, kindActs: [act(DateTime(2030, 6, 1))], kindStreak: 2);
      expect(broken, isEmpty);
    });

    test('never more than three', () {
      final notices = NeuraNotices.from(now: now, planner: [
        for (var i = 0; i < 6; i++)
          entry('Synthetic $i', DateTime(2030, 6, 11)),
      ]);
      expect(notices, hasLength(NeuraNotices.maxNotices));
    });
  });

  group('NeuraNoticesCard', () {
    setUp(NeuraNoticesCard.resetDismissedForTesting);

    late List<String> reminded;

    NeuraNoticesSources sources(List<NeuraPlannerEntry> planner) =>
        NeuraNoticesSources(
          planner: () async => planner,
          promises: () async => const [],
          kindActs: () async => const [],
          kindStreak: () => 0,
          setReminder: (id) async {
            reminded.add(id);
            return true;
          },
        );

    Future<void> pump(WidgetTester tester, NeuraNoticesSources s,
        {bool allowed = true}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NeuraNoticesCard(
            sources: s,
            now: () => now,
            allowed: (_) => allowed,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    setUp(() => reminded = []);

    testWidgets('offers, and saves only when the person taps', (tester) async {
      await pump(
          tester,
          sources([
            entry('Synthetic rent', DateTime(2030, 6, 11),
                kind: NeuraPlannerKind.bill),
          ]));
      expect(find.text('Neura noticed'), findsOneWidget);
      expect(reminded, isEmpty);
      await tester.tap(find.text('Remind me'));
      await tester.pumpAndSettle();
      expect(reminded, ['Synthetic rent']);
      expect(find.text('Neura noticed'), findsNothing);
    });

    testWidgets('Not now hides it for the day', (tester) async {
      final s = sources([entry('Synthetic picnic', DateTime(2030, 6, 11))]);
      await pump(tester, s);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Neura noticed'), findsNothing);
      await pump(tester, s);
      expect(find.text('Neura noticed'), findsNothing);
      expect(reminded, isEmpty);
    });

    testWidgets('stays hidden when proactive suggestions are off',
        (tester) async {
      await pump(tester, sources([entry('Synthetic', DateTime(2030, 6, 11))]),
          allowed: false);
      expect(find.byType(Card), findsNothing);
    });
  });
}
