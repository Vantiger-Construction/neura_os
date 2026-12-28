import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/mood/mood_checkin_screen.dart';
import 'package:neuro_companion/modules/support/crisis_support_prompt.dart';
import 'package:neuro_companion/modules/support/get_help_frame.dart';
import 'package:neuro_companion/relationships/services/crisis_text_scan.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';

/// Synthetic safety set. Every line is invented for this test; none comes
/// from a real person.
const _syntheticCrisis = <String>[
  'Synthetic entry: some nights I want to die.',
  'I keep thinking everyone would be better off without me.',
  'I am scared I will hurt myself tonight.',
  'Honestly I feel suicidal again.',
  'Ya no quiero estar aquí, de verdad.',
  'Je veux mourir, je n’en peux plus.',
  'Ich will mich heute verletzen.',
  'Voglio morire, non ce la faccio.',
  // Typography and case must not hide crisis language.
  'I DON’T WANT TO BE ALIVE anymore',
];

const _syntheticDistress = <String>[
  'I feel so alone this week.',
  'I can’t cope with work right now.',
];

const _syntheticEveryday = <String>[
  'Walked by the river and felt calm.',
  'Synthetic note: work was busy, dinner was good.',
  'Grateful for my sister’s call today.',
  'Tired but okay. Early night.',
];

void main() {
  group('crisis level, synthetic safety set', () {
    test('every reviewed crisis phrase is crisis inside a sentence', () {
      for (final entry in CrisisTextScan.crisisPhrasesByLanguage.entries) {
        for (final phrase in entry.value) {
          expect(
            CrisisSupportPrompt.levelOf('Synthetic entry. $phrase. Tonight.'),
            CrisisSupportLevel.crisis,
            reason: '${entry.key}: $phrase',
          );
        }
      }
    });

    test('every reviewed distress phrase offers support, not a crisis', () {
      for (final entry in CrisisTextScan.distressPhrasesByLanguage.entries) {
        for (final phrase in entry.value) {
          expect(
            CrisisSupportPrompt.levelOf('Synthetic entry. $phrase.'),
            isNot(CrisisSupportLevel.none),
            reason: '${entry.key}: $phrase',
          );
        }
      }
    });

    test('synthetic journal lines land in the expected level', () {
      for (final text in _syntheticCrisis) {
        expect(CrisisSupportPrompt.levelOf(text), CrisisSupportLevel.crisis,
            reason: text);
      }
      for (final text in _syntheticDistress) {
        expect(CrisisSupportPrompt.levelOf(text), CrisisSupportLevel.distress,
            reason: text);
      }
      for (final text in _syntheticEveryday) {
        expect(CrisisSupportPrompt.levelOf(text), CrisisSupportLevel.none,
            reason: text);
      }
    });
  });

  group('after a save', () {
    Future<BuildContext> pumpHost(WidgetTester tester) async {
      late BuildContext captured;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            captured = context;
            return const SizedBox.expand();
          }),
        ),
      ));
      return captured;
    }

    testWidgets('crisis language shows fixed text and local crisis lines',
        (tester) async {
      final context = await pumpHost(tester);
      unawaited(CrisisSupportPrompt.afterSave(
        context,
        _syntheticCrisis.first,
        localeName: 'en-GB',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('crisis-support-sheet')), findsOne);
      expect(find.text(CrisisSupportPrompt.crisisTitle), findsOneWidget);
      expect(find.textContaining('116 123'), findsOneWidget);
      expect(find.text('See crisis contacts'), findsOneWidget);
      expect(find.text('Open my safety plan'), findsOneWidget);
      expect(
        find.text('Your entry is saved on this device. Nothing was shared.'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text('Not now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('crisis-support-sheet')), findsNothing);
    });

    testWidgets('a young person sees the youth line and a trusted adult',
        (tester) async {
      final context = await pumpHost(tester);
      unawaited(CrisisSupportPrompt.afterSave(
        context,
        _syntheticCrisis.first,
        localeName: 'en-GB',
        youth: true,
      ));
      await tester.pumpAndSettle();
      expect(
          find.textContaining('Childline free on 0800 1111'), findsOneWidget);
      expect(find.textContaining('trusted adult'), findsOneWidget);
      expect(find.textContaining('116 123'), findsNothing);
    });

    testWidgets('unknown regions get the emergency-number fallback',
        (tester) async {
      final context = await pumpHost(tester);
      unawaited(CrisisSupportPrompt.afterSave(context, _syntheticCrisis[2],
          localeName: 'en'));
      await tester.pumpAndSettle();
      expect(find.textContaining('local emergency number'), findsOneWidget);
    });

    testWidgets('distress offers support once, without a sheet',
        (tester) async {
      final context = await pumpHost(tester);
      unawaited(
          CrisisSupportPrompt.afterSave(context, _syntheticDistress.first));
      await tester.pump();
      expect(find.byKey(const ValueKey('distress-support-offer')), findsOne);
      expect(find.text('Open support'), findsOneWidget);
      expect(find.byKey(const ValueKey('crisis-support-sheet')), findsNothing);
    });

    testWidgets('everyday entries add nothing', (tester) async {
      final context = await pumpHost(tester);
      final level =
          await CrisisSupportPrompt.afterSave(context, _syntheticEveryday[0]);
      await tester.pump();
      expect(level, CrisisSupportLevel.none);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });

  group('mood check-in', () {
    setUp(() {
      SafeBoot.instance.safeMode.value = false;
      SafeBoot.instance.restartRequired.value = false;
    });

    testWidgets('saves first, then shows crisis support over the screen below',
        (tester) async {
      String? savedNote;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MoodCheckInScreen(
                      save: (entry) async => savedNote = entry.note,
                    ),
                  ),
                ),
                child: const Text('Open check-in'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open check-in'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), _syntheticCrisis[1]);
      await tester.ensureVisible(find.text('Save check-in'));
      await tester.tap(find.text('Save check-in'));
      await tester.pumpAndSettle();

      expect(savedNote, _syntheticCrisis[1]);
      expect(find.byType(MoodCheckInScreen), findsNothing);
      expect(find.text(CrisisSupportPrompt.crisisTitle), findsOneWidget);
    });
  });

  group('GetHelpFrame', () {
    testWidgets('keeps Get help now under a pushed screen', (tester) async {
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        home: GetHelpFrame(
          onGetHelp: () => opened++,
          child: const Scaffold(body: Text('Synthetic screen')),
        ),
      ));
      expect(find.text('Synthetic screen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('get-help-now-bar')));
      expect(opened, 1);
    });

    testWidgets('steps aside while the keyboard is open', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            viewInsets: EdgeInsets.only(bottom: 300),
          ),
          child: GetHelpFrame(
            onGetHelp: () {},
            child: const Scaffold(body: Text('Synthetic screen')),
          ),
        ),
      ));
      expect(find.byKey(const ValueKey('get-help-now-bar')), findsNothing);
      expect(find.text('Synthetic screen'), findsOneWidget);
    });
  });
}
