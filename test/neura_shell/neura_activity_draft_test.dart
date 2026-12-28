import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/mood/mood_checkin_screen.dart';
import 'package:neuro_companion/modules/mood/mood_models.dart';
import 'package:neuro_companion/modules/navigation/neura_screen_targets.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_map.dart';
import 'package:neuro_companion/neura_shell/neura_activity_draft.dart';
import 'package:neuro_companion/neura_shell/neura_screen_opener.dart';
import 'package:neuro_companion/planning/neura_daily_plan_screen.dart';
import 'package:neuro_companion/screens/journal_prompt_screen.dart';

void main() {
  group('NeuraActivityDraft.parse', () {
    test('reads a mood check-in, clamping the score', () {
      final draft = NeuraActivityDraft.parse({
        'activity': 'mood_check_in',
        'mood0to10': 14.4,
        'note': '  Slept badly  ',
      })!;
      expect(draft.activity, NeuraActivity.moodCheckIn);
      expect(draft.mood, 10);
      expect(draft.note, 'Slept badly');
      expect(
        NeuraActivityDraft.parse(
                {'activity': 'mood_check_in', 'mood0to10': -2})!
            .mood,
        0,
      );
    });

    test('reads journal text, keeping line breaks only there', () {
      final draft = NeuraActivityDraft.parse({
        'activity': 'journal',
        'text': 'Today I noticed\nsomething small.\u0007',
      })!;
      expect(draft.text, 'Today I noticed\nsomething small.');
      final mood = NeuraActivityDraft.parse({
        'activity': 'mood_check_in',
        'mood0to10': 4,
        'note': 'two\nlines',
      })!;
      expect(mood.note, 'two lines');
    });

    test('reads a day plan, bounding the goal and steps', () {
      final draft = NeuraActivityDraft.parse({
        'activity': 'daily_plan',
        'goal': 'g' * 400,
        'steps': [
          'Walk ten minutes',
          '',
          42,
          for (var i = 0; i < 12; i++) 'Step $i',
        ],
      })!;
      expect(draft.goal, hasLength(NeuraActivityDraft.maxLine));
      expect(draft.steps, hasLength(NeuraActivityDraft.maxSteps));
      expect(draft.steps.first, 'Walk ten minutes');
    });

    test('refuses unknown activities and empty drafts', () {
      for (final arguments in <Map<String, dynamic>>[
        {'activity': 'wipe_data'},
        {'activity': 'mood_check_in'},
        {'activity': 'mood_check_in', 'mood0to10': 'seven'},
        {'activity': 'journal', 'text': '   '},
        {'activity': 'daily_plan', 'goal': 'Rest'},
        {
          'activity': 'daily_plan',
          'steps': ['Rest']
        },
        {},
      ]) {
        expect(NeuraActivityDraft.parse(arguments), isNull,
            reason: '$arguments');
      }
    });

    test('round-trips through its tool arguments', () {
      for (final arguments in <Map<String, dynamic>>[
        {'activity': 'mood_check_in', 'mood0to10': 6, 'note': 'ok'},
        {'activity': 'journal', 'text': 'Hello'},
        {
          'activity': 'daily_plan',
          'goal': 'A calm day',
          'steps': ['Water', 'Walk'],
        },
      ]) {
        final draft = NeuraActivityDraft.parse(arguments)!;
        expect(draft.toArguments(), arguments);
      }
    });

    test('every activity opens a screen Neura may open', () {
      for (final activity in NeuraActivity.values) {
        expect(NeuraScreenOpener.canOpen(activity.screenId), isTrue,
            reason: activity.id);
        expect(NeuraAppMap.byId(activity.screenId).route, isNotNull);
      }
    });
  });

  group('opener', () {
    test('settles an activity with its draft, one action per reply', () {
      final opener = NeuraScreenOpener(safeMode: () => false);
      final draft =
          NeuraActivityDraft.parse({'activity': 'journal', 'text': 'Hi'})!;
      expect(opener.requestActivity(draft, owner: 'r1'), isTrue);
      expect(opener.request('quests', owner: 'r1'), isFalse);
      final settled = opener.settle('r1')!;
      expect(settled.screen.id, 'journal-prompt');
      expect(settled.draft, same(draft));
    });

    test('never queues an activity in Safe Mode', () {
      final opener = NeuraScreenOpener(safeMode: () => true);
      final draft =
          NeuraActivityDraft.parse({'activity': 'journal', 'text': 'Hi'})!;
      expect(opener.requestActivity(draft, owner: 'r1'), isFalse);
    });
  });

  group('targets', () {
    test('each activity opens its own screen with the draft', () {
      final mood = neuraActivityTarget(NeuraActivityDraft.parse(
          {'activity': 'mood_check_in', 'mood0to10': 3, 'note': 'tired'})!)!;
      expect(mood.route, NeuraAppMap.byId('mood-check-in').route);
      final journal = neuraActivityTarget(
          NeuraActivityDraft.parse({'activity': 'journal', 'text': 'Hi'})!)!;
      expect(journal.route, NeuraAppMap.byId('journal-prompt').route);
      final plan = neuraActivityTarget(NeuraActivityDraft.parse({
        'activity': 'daily_plan',
        'goal': 'Rest',
        'steps': ['Nap'],
      })!)!;
      expect(plan.route, NeuraAppMap.byId('daily-plan').route);

      // Builders only construct widgets; nothing is shown or saved.
      final context = _FakeContext();
      final moodWidget = mood.builder(context) as MoodCheckInScreen;
      expect(moodWidget.initialMood, 3);
      expect(moodWidget.initialNote, 'tired');
      final journalWidget = journal.builder(context) as JournalPromptScreen;
      expect(journalWidget.draftResponse, 'Hi');
      final planWidget = plan.builder(context) as NeuraDailyPlanScreen;
      expect(planWidget.initialGoal, 'Rest');
      expect(planWidget.initialSteps, ['Nap']);
    });
  });

  testWidgets('a mood draft fills the form and saves only on Save',
      (tester) async {
    final saved = <MoodEntry>[];
    await tester.pumpWidget(MaterialApp(
      home: MoodCheckInScreen(
        initialMood: 3,
        initialNote: 'tired',
        save: (entry) async => saved.add(entry),
      ),
    ));
    await tester.pump();
    expect(find.text('Low · 3/10'), findsOneWidget);
    expect(find.text('tired'), findsOneWidget);
    expect(saved, isEmpty);
  });
}

class _FakeContext extends Fake implements BuildContext {}
