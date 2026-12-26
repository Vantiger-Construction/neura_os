import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/wellness/guided_check_in.dart';
import 'package:neuro_companion/wellness/guided_check_in_screen.dart';
import 'package:neuro_companion/wellness/wellness_practices_screen.dart';

void main() {
  group('GuidedCheckIn', () {
    test('asks a follow-up that fits the mood', () {
      expect(GuidedCheckIn.followUpQuestion(2), contains('heaviest'));
      expect(GuidedCheckIn.followUpQuestion(5), contains('energy'));
      expect(GuidedCheckIn.followUpQuestion(9), contains('helping'));
      expect(GuidedCheckIn.bandOf(3), GuidedCheckInBand.low);
      expect(GuidedCheckIn.bandOf(4), GuidedCheckInBand.middle);
      expect(GuidedCheckIn.bandOf(7), GuidedCheckInBand.good);
    });

    test('the model sees only this check-in', () {
      final prompt =
          GuidedCheckIn.reflectionPrompt(4, '  Synthetic: busy week  ');
      expect(prompt, contains('Mood: 4 out of 10.'));
      expect(prompt, contains('They said: "Synthetic: busy week"'));
      expect(GuidedCheckIn.reflectionPrompt(4, ''),
          contains('chose not to add words'));
      expect(GuidedCheckIn.reflectionSystem, contains('do not diagnose'));
      expect(GuidedCheckIn.reflectionSystem, contains('medication'));
    });

    test('offers a practice that exists on the Practices screen', () {
      final ids = {
        for (final g in wellnessPracticeGroups)
          for (final p in g.practices) p.id,
      };
      const cases = <(int, String, String)>[
        (2, 'Synthetic: I feel so alone', 'reach-someone'),
        (5, 'Synthetic: worried about work', 'gentle-breathing'),
        (5, 'Synthetic: so tired today', 'two-minute-rescue'),
        (2, '', 'grounding'),
        (5, '', 'small-plan'),
        (9, '', 'kindness'),
        (5, 'Synthetic: I want to die', 'reach-someone'),
      ];
      for (final (mood, answer, id) in cases) {
        expect(GuidedCheckIn.practiceFor(mood, answer), id, reason: answer);
        expect(ids, contains(id));
      }
    });

    test('fallback wording exists for every band and passes the crisis scan',
        () {
      for (final mood in [1, 5, 9]) {
        for (final answer in ['', 'Synthetic words']) {
          final text = GuidedCheckIn.fallbackReflection(mood, answer);
          expect(text, isNotEmpty);
          expect(GuidedCheckIn.needsCrisisSupport(text), isFalse);
        }
      }
    });
  });

  group('GuidedCheckInScreen', () {
    setUp(() {
      SafeBoot.instance.safeMode.value = false;
      SafeBoot.instance.restartRequired.value = false;
    });

    Future<List<String>> pump(WidgetTester tester,
        {Future<String?> Function(String, String)? reflect,
        List<(int, String)>? saved}) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prompts = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: GuidedCheckInScreen(
          reflect: (system, prompt) async {
            prompts.add(prompt);
            return reflect == null ? null : reflect(system, prompt);
          },
          saveBuilder: (mood, note) {
            saved?.add((mood, note));
            return Text('Synthetic save $mood $note');
          },
          practiceBuilder: (id) => (_) => Text('Synthetic practice $id'),
        ),
      ));
      return prompts;
    }

    Future<void> answer(WidgetTester tester, String words) async {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('guided-check-in-answer')), words);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }

    testWidgets('shows Neura’s reflection and one practice, saves nothing',
        (tester) async {
      final saved = <(int, String)>[];
      final prompts = await pump(tester,
          reflect: (_, __) async => 'Synthetic reflection from the model.',
          saved: saved);
      expect(find.text(GuidedCheckIn.firstQuestion), findsOneWidget);
      await answer(tester, 'Synthetic: worried about work');

      expect(prompts.single, contains('worried about work'));
      expect(find.text('Synthetic reflection from the model.'), findsOneWidget);
      expect(
          find.text('Written by Neura’s AI on this device.'), findsOneWidget);
      expect(
          find.byKey(
              const ValueKey('guided-check-in-practice-gentle-breathing')),
          findsOneWidget);
      expect(saved, isEmpty);

      await tester.tap(find.text('Save this check-in'));
      await tester.pumpAndSettle();
      expect(saved, [(5, 'Synthetic: worried about work')]);
      expect(find.text('Synthetic save 5 Synthetic: worried about work'),
          findsOneWidget);
    });

    testWidgets('uses fixed wording when no model answers', (tester) async {
      await pump(tester);
      await answer(tester, '');
      expect(
          find.text(GuidedCheckIn.fallbackReflection(5, '')), findsOneWidget);
      expect(find.text('Written by Neura’s AI on this device.'), findsNothing);
    });

    Future<NeuraGenerationCancel> pending(
      WidgetTester tester,
      Completer<String?> reply,
    ) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late NeuraGenerationCancel token;
      await tester.pumpWidget(MaterialApp(
        home: GuidedCheckInScreen(
          reflectWithCancel: (_, __, cancel) {
            token = cancel;
            return reply.future;
          },
        ),
      ));
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pump();
      return token;
    }

    testWidgets('45 seconds cancels and ignores a late reply', (tester) async {
      final reply = Completer<String?>();
      final token = await pending(tester, reply);
      await tester.pump(const Duration(seconds: 44));
      expect(token.isCancelled, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(token.isCancelled, isTrue);
      reply.complete('stale');
      await tester.pumpAndSettle();
      expect(find.text('stale'), findsNothing);
      expect(
          find.text(GuidedCheckIn.fallbackReflection(5, '')), findsOneWidget);
    });

    testWidgets('unmount cancels before a late error', (tester) async {
      final reply = Completer<String?>();
      final token = await pending(tester, reply);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(token.isCancelled, isTrue);
      reply.completeError(StateError('late'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('privacy revokes an in-flight reflection', (tester) async {
      final reply = Completer<String?>();
      final token = await pending(tester, reply);
      addTearDown(CompanionPrivacy.reveal);
      CompanionPrivacy.hide();
      expect(token.isCancelled, isTrue);
      reply.complete('private');
      await tester.pumpAndSettle();
      expect(find.text('private'), findsNothing);
      expect(
          find.byKey(const ValueKey('guided-check-in-answer')), findsNothing);
    });

    testWidgets('a model that throws also falls back', (tester) async {
      await pump(tester, reflect: (_, __) async => throw StateError('x'));
      await answer(tester, 'Synthetic: so tired today');
      expect(
          find.text(
              GuidedCheckIn.fallbackReflection(5, 'Synthetic: so tired today')),
          findsOneWidget);
    });

    testWidgets('crisis language never reaches the model', (tester) async {
      final prompts =
          await pump(tester, reflect: (_, __) async => 'Should not show');
      await answer(tester, 'Synthetic entry: some nights I want to die.');
      expect(prompts, isEmpty);
      expect(find.text(GuidedCheckIn.crisisReflection), findsOneWidget);
      expect(find.text('Get help now'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('guided-check-in-practice-reach-someone')),
          findsOneWidget);
    });

    testWidgets('opens the offered practice', (tester) async {
      await pump(tester);
      await answer(tester, '');
      final title = wellnessPracticeGroups
          .expand((g) => g.practices)
          .firstWhere((p) => p.id == 'small-plan')
          .title;
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic practice small-plan'), findsOneWidget);
    });

    testWidgets('Safe Mode drops the draft', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('guided-check-in-answer')), 'Synthetic');
      SafeBoot.instance.safeMode.value = true;
      addTearDown(() => SafeBoot.instance.safeMode.value = false);
      await tester.pumpAndSettle();
      expect(find.text(GuidedCheckIn.firstQuestion), findsOneWidget);
    });
  });
}
