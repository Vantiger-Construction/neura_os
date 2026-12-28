import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/mood/mood_models.dart';
import 'package:neuro_companion/teaching/teach_neura_screen.dart';
import 'package:neuro_companion/wellness/wellness_practices_screen.dart';
import 'package:neuro_companion/wellness/wellness_today_card.dart';
import 'package:neuro_companion/wellness/wellness_today_summary.dart';

MoodEntry _entry(DateTime t, int mood) =>
    MoodEntry(timestamp: t, mood0to10: mood, note: '');

void main() {
  final now = DateTime(2026, 3, 10, 15);

  group('WellnessTodaySummary', () {
    test('empty history has no streak', () {
      final s = WellnessTodaySummary.from(const <MoodEntry>[], now);
      expect(s.checkedInToday, isFalse);
      expect(s.streakDays, 0);
      expect(s.weekCount, 0);
      expect(s.weekMoodAverage, isNull);
    });

    test('counts consecutive days ending today', () {
      final s = WellnessTodaySummary.from(<MoodEntry>[
        _entry(DateTime(2026, 3, 6, 9), 4), // gap on the 7th breaks it
        _entry(DateTime(2026, 3, 8, 22), 6),
        _entry(DateTime(2026, 3, 9, 8), 7),
        _entry(DateTime(2026, 3, 10, 7), 5),
        _entry(DateTime(2026, 3, 10, 12), 9),
      ], now);
      expect(s.checkedInToday, isTrue);
      expect(s.streakDays, 3);
      expect(s.weekCount, 5);
      expect(s.weekMoodAverage, closeTo(31 / 5, 1e-9));
    });

    test('a streak ending yesterday still counts before today is done', () {
      final s = WellnessTodaySummary.from(<MoodEntry>[
        _entry(DateTime(2026, 3, 8, 10), 5),
        _entry(DateTime(2026, 3, 9, 10), 5),
      ], now);
      expect(s.checkedInToday, isFalse);
      expect(s.streakDays, 2);
    });

    test('future-dated entries are ignored', () {
      final s = WellnessTodaySummary.from(<MoodEntry>[
        _entry(DateTime(2026, 3, 10, 20), 5),
      ], now);
      expect(s.checkedInToday, isFalse);
      expect(s.streakDays, 0);
    });

    test('streak crosses a month boundary', () {
      final s = WellnessTodaySummary.from(<MoodEntry>[
        _entry(DateTime(2026, 2, 28, 10), 5),
        _entry(DateTime(2026, 3, 1, 10), 5),
      ], DateTime(2026, 3, 1, 12));
      expect(s.streakDays, 2);
    });
  });

  group('WellnessTodayCard', () {
    testWidgets('shows streak and week from local check-ins', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WellnessTodayCard(
            now: () => now,
            load: () async => <MoodEntry>[
              _entry(DateTime(2026, 3, 9, 8), 6),
              _entry(DateTime(2026, 3, 10, 8), 8),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Your wellness today'), findsOneWidget);
      expect(find.textContaining('You checked in today'), findsOneWidget);
      expect(find.text('Check in again'), findsOneWidget);
      expect(find.text('days in a row'), findsOneWidget);
      expect(find.text('7.0'), findsOneWidget);
    });

    testWidgets('invites a first check-in and survives a read failure',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WellnessTodayCard(
            now: () => now,
            load: () async => throw StateError('locked'),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
          find.textContaining('could not read your check-ins'), findsOneWidget);
      expect(find.text('Check in now'), findsOneWidget);
      expect(find.text('See my history'), findsNothing);
    });

    testWidgets('reloads after returning from a check-in', (tester) async {
      var entries = <MoodEntry>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WellnessTodayCard(
            now: () => now,
            load: () async => entries,
            checkInBuilder: (_) => const Scaffold(body: Text('fake check-in')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Check in now'), findsOneWidget);

      await tester.tap(find.text('Check in now'));
      await tester.pumpAndSettle();
      expect(find.text('fake check-in'), findsOneWidget);

      entries = <MoodEntry>[_entry(DateTime(2026, 3, 10, 14), 6)];
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Check in again'), findsOneWidget);
    });
    testWidgets('reads again after a check-in saved elsewhere', (tester) async {
      var entries = <MoodEntry>[];
      await tester.pumpWidget(MaterialApp(
        navigatorObservers: <NavigatorObserver>[teachNeuraRouteObserver],
        home: Scaffold(
          body: WellnessTodayCard(now: () => now, load: () async => entries),
        ),
      ));
      await tester.pumpAndSettle();

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      entries = <MoodEntry>[_entry(DateTime(2026, 3, 10, 14), 6)];
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Check in again'), findsOneWidget);
    });
  });

  group('WellnessPracticesScreen', () {
    test('every practice id is unique', () {
      final ids = <String>[
        for (final g in wellnessPracticeGroups)
          for (final p in g.practices) p.id,
      ];
      expect(ids.toSet().length, ids.length);
      expect(ids, contains('gentle-breathing'));
    });

    testWidgets('opens a practice and the urgent-help link', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: WellnessPracticesScreen(
          groups: <WellnessPracticeGroup>[
            WellnessPracticeGroup('Settle', 'test', <WellnessPractice>[
              WellnessPractice(
                id: 'fake',
                title: 'Fake practice',
                detail: 'detail',
                icon: Icons.air,
                minutes: '1 min',
                builder: (_) => const Scaffold(body: Text('practice body')),
              ),
            ]),
          ],
          urgentBuilder: (_) => const Scaffold(body: Text('urgent body')),
        ),
      ));

      await tester.tap(find.byKey(const ValueKey<String>('practice-fake')));
      await tester.pumpAndSettle();
      expect(find.text('practice body'), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey<String>('practices-urgent-help')));
      await tester.pumpAndSettle();
      expect(find.text('urgent body'), findsOneWidget);
    });
  });
}
