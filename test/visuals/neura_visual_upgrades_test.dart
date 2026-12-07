import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/avatar/avatar_controller.dart';
import 'package:neuro_companion/avatar/avatar_reactive_ring.dart';
import 'package:neuro_companion/avatar/avatar_rive_inputs.dart';
import 'package:neuro_companion/avatar/renderers/nebula_avatar_view.dart';
import 'package:neuro_companion/modules/chat/neura_chat_visuals.dart';
import 'package:neuro_companion/modules/chat/neura_reply_text.dart';
import 'package:neuro_companion/modules/human/human_prefs.dart';
import 'package:neuro_companion/modules/human/theme_screen.dart';
import 'package:neuro_companion/services/neura_companion_presence.dart';
import 'package:neuro_companion/theme/app_theme.dart';
import 'package:neuro_companion/widgets/neura_activity_badge.dart';

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final hi = math.max(_luminance(a), _luminance(b));
  final lo = math.min(_luminance(a), _luminance(b));
  return (hi + 0.05) / (lo + 0.05);
}

Widget _host(Widget child, {ThemeData? theme, bool still = false}) =>
    MaterialApp(
      theme: theme ?? AppTheme.dark(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Scaffold(body: Center(child: child)),
      ),
    );

/// Slide transitions added by the bubble entrance itself (not the route's).
Finder _entranceSlides(String text) => find.descendant(
      of: find.ancestor(
        of: find.text(text),
        matching: find.byType(NeuraBubbleEntrance),
      ),
      matching: find.byType(SlideTransition),
    );

void main() {
  group('upgrade 6: thinking dots', () {
    testWidgets('animates three dots while waiting', (tester) async {
      await tester.pumpWidget(_host(const NeuraThinkingDots()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.descendant(
          of: find.byType(NeuraThinkingDots),
          matching: find.byType(Container),
        ),
        findsNWidgets(3),
      );
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('is a still ellipsis under reduced motion', (tester) async {
      await tester.pumpWidget(_host(const NeuraThinkingDots(), still: true));
      expect(find.text('…'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('upgrade 7: theme-aware bubbles', () {
    test('bubble text stays readable for every theme and accent', () {
      for (final accent in NeuraAccent.values) {
        for (final highContrast in [false, true]) {
          for (final theme in [
            AppTheme.dark(highContrast: highContrast, accent: accent),
            AppTheme.light(highContrast: highContrast, accent: accent),
          ]) {
            final scheme = theme.colorScheme;
            final pairs = {
              'user': (scheme.primaryContainer, scheme.onPrimaryContainer),
              'neura': (scheme.surfaceContainerHigh, scheme.onSurface),
              'button': (scheme.primary, scheme.onPrimary),
            };
            for (final entry in pairs.entries) {
              expect(
                _contrast(entry.value.$1, entry.value.$2),
                greaterThanOrEqualTo(4.5),
                reason: '${accent.name} ${theme.brightness.name} '
                    'hc=$highContrast ${entry.key}',
              );
            }
          }
        }
      }
    });

    testWidgets('light theme bubbles are light, not hard-coded dark',
        (tester) async {
      late NeuraBubbleColors user;
      late NeuraBubbleColors neura;
      await tester.pumpWidget(_host(
        Builder(builder: (context) {
          user = NeuraBubbleColors.of(context, isUser: true);
          neura = NeuraBubbleColors.of(context, isUser: false);
          return const SizedBox();
        }),
        theme: AppTheme.light(),
      ));
      expect(user.background.computeLuminance(), greaterThan(0.6));
      expect(neura.background.computeLuminance(), greaterThan(0.6));
    });

    testWidgets('only a brand-new bubble plays its entrance', (tester) async {
      final now = DateTime(2026, 12, 7, 12);
      await tester.pumpWidget(_host(Column(children: [
        NeuraBubbleEntrance(
          createdAt: now,
          now: () => now,
          fromRight: true,
          child: const Text('fresh'),
        ),
        NeuraBubbleEntrance(
          createdAt: now.subtract(const Duration(seconds: 5)),
          now: () => now,
          fromRight: false,
          child: const Text('old'),
        ),
      ])));
      expect(_entranceSlides('fresh'), findsOneWidget);
      expect(_entranceSlides('old'), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('no entrance animation under reduced motion', (tester) async {
      final now = DateTime(2026, 12, 7, 12);
      await tester.pumpWidget(_host(
        NeuraBubbleEntrance(
          createdAt: now,
          now: () => now,
          fromRight: true,
          child: const Text('fresh'),
        ),
        still: true,
      ));
      expect(_entranceSlides('fresh'), findsNothing);
    });

    testWidgets('bubble corners keep a tail on the speaker side',
        (tester) async {
      final user = neuraBubbleRadius(isUser: true);
      final neura = neuraBubbleRadius(isUser: false);
      expect(user.bottomRight.x, lessThan(user.bottomLeft.x));
      expect(neura.bottomLeft.x, lessThan(neura.bottomRight.x));
    });

    test('code fences render in a code face without changing the text', () {
      const reply = 'Try this:\n```\nprint("hi")\n```';
      final span = NeuraReplyText.span(reply);
      expect(span.toPlainText(), 'Try this:\nprint("hi")');
      final code = span.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == 'print("hi")');
      expect(code.style, NeuraReplyText.codeStyle);
    });
  });

  group('upgrade 8: blink and wave pulses', () {
    test('each pulse advances a counter that outlives the instant', () {
      final controller = AvatarController();
      controller.pulseBlink();
      controller.pulseWave();
      controller.pulseWave();
      expect(controller.signals.blink, isFalse);
      expect(controller.signals.blinkSeq, 1);
      expect(controller.signals.waveSeq, 2);
    });

    test('nebula plays a pulse once, only while animating', () {
      final controller = AvatarController();
      final clock = NebulaPulseClock()..adopt(controller.signals);
      controller.pulseBlink();
      clock.observe(controller.signals, now: 10, animate: true);
      expect(clock.blinkAmount(10 + NebulaPulseClock.blinkSeconds / 2),
          closeTo(1, 1e-9));
      expect(clock.blinkAmount(10 + NebulaPulseClock.blinkSeconds), 0);

      controller.pulseWave();
      clock.observe(controller.signals, now: 20, animate: false);
      expect(clock.waveProgress(20.1), isNull, reason: 'still surface');

      controller.pulseWave();
      clock.observe(controller.signals, now: 30, animate: true);
      expect(clock.waveProgress(30.65), closeTo(0.5, 1e-9));
      expect(clock.waveProgress(30 + NebulaPulseClock.waveSeconds), isNull);
    });

    test('adopting a controller never replays an old pulse', () {
      final controller = AvatarController()..pulseBlink();
      final clock = NebulaPulseClock()..adopt(controller.signals);
      clock.observe(controller.signals, now: 1, animate: true);
      expect(clock.blinkAmount(1.1), 0);
    });
  });

  group('upgrade 9: reactive ring', () {
    testWidgets('idle runs no ticker; thinking animates and is labelled',
        (tester) async {
      final controller = AvatarController();
      await tester.pumpWidget(_host(AvatarReactiveRing(
        controller: controller,
        child: const SizedBox.square(dimension: 96),
      )));
      expect(tester.hasRunningAnimations, isFalse);

      controller.setThinking(true);
      await tester.pump();
      expect(find.bySemanticsLabel('Neura is thinking'), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);

      controller.setThinking(false);
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('speaking with visemes; still under reduced motion',
        (tester) async {
      final controller = AvatarController();
      await tester.pumpWidget(_host(
        AvatarReactiveRing(
          controller: controller,
          child: const SizedBox.square(dimension: 96),
        ),
        still: true,
      ));
      controller.setTalking(true);
      controller.setNumberInput(AvatarRiveInputs.viseme, 4);
      await tester.pump();
      expect(find.bySemanticsLabel('Neura is speaking'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });

    test('mode priority: speaking, then listening, then thinking', () {
      final controller = AvatarController()
        ..setThinking(true)
        ..setListening(true);
      expect(AvatarReactiveRing.modeOf(controller), AvatarRingMode.listening);
      controller.setTalking(true);
      expect(AvatarReactiveRing.modeOf(controller), AvatarRingMode.speaking);
      controller.setError(true);
      expect(AvatarReactiveRing.modeOf(controller), AvatarRingMode.idle);
    });
  });

  group('upgrade 10: accent picker and animated badge', () {
    test('accent persists in preferences; unknown values fall back to gold',
        () {
      final prefs = HumanPrefs.defaults.copyWith(accent: NeuraAccent.aqua);
      final restored = HumanPrefs.fromJsonString(prefs.toJsonString());
      expect(restored.accent, NeuraAccent.aqua);
      expect(HumanPrefs.fromJson({'accent': 'plaid'}).accent, NeuraAccent.gold);
      expect(HumanPrefs.fromJson(const {}).accent, NeuraAccent.gold);
    });

    test('the theme primary follows the accent', () {
      expect(
        AppTheme.dark(accent: NeuraAccent.rose).colorScheme.primary,
        NeuraAccent.rose.onDark,
      );
      expect(
        AppTheme.light(accent: NeuraAccent.mint).colorScheme.primary,
        NeuraAccent.mint.onLight,
      );
      expect(AppTheme.dark().colorScheme.primary, NeuraAccent.gold.onDark);
    });

    testWidgets('picker reports the chosen accent', (tester) async {
      NeuraAccent? chosen;
      await tester.pumpWidget(_host(NeuraAccentPicker(
        selected: NeuraAccent.gold,
        onChanged: (accent) => chosen = accent,
      )));
      await tester.tap(find.byKey(const ValueKey('accent-violet')));
      expect(chosen, NeuraAccent.violet);
    });

    testWidgets('badge tints its icon while active and cross-fades',
        (tester) async {
      final state = ValueNotifier(
        const NeuraPresenceSnapshot(NeuraPresencePhase.idle),
      );
      await tester.pumpWidget(_host(NeuraActivityBadge(state: state)));
      final primary = AppTheme.dark().colorScheme.primary;
      Icon icon() => tester.widget<Icon>(find.descendant(
            of: find.byType(Chip).last,
            matching: find.byType(Icon),
          ));
      expect(icon().color, isNot(primary));

      state.value = const NeuraPresenceSnapshot(NeuraPresencePhase.listening);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(Chip), findsNWidgets(2), reason: 'cross-fading');
      await tester.pumpAndSettle();
      expect(find.byType(Chip), findsOneWidget);
      expect(icon().color, primary);
      expect(find.text('Listening on this device'), findsOneWidget);
    });
  });
}
