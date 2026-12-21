import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/modules/chat/neura_chat_screen.dart';
import 'package:neuro_companion/modules/chat/neura_unanswered_question.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/neura_shell/neura_shell_state.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Says [partial], if any, then never finishes until it is cancelled.
class _SlowOllama extends NeuraOllamaChat {
  _SlowOllama() : super(supported: true);
  String partial = '';
  int calls = 0;

  @override
  Future<bool> warm({
    required String system,
    List<Map<String, dynamic>> tools = const [],
  }) async =>
      true;

  @override
  Future<String> reply({
    required String system,
    required List<Map<String, dynamic>> messages,
    required NeuraGenerationCancel cancel,
    void Function(String textSoFar)? onPartial,
    List<Map<String, dynamic>> tools = const [],
    String cue = '',
    int? maxTokens,
  }) async {
    calls++;
    if (partial.isNotEmpty) onPartial?.call(partial);
    await cancel.whenCancelled;
    cancel.throwIfCancelled();
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kept = NeuraUnansweredQuestion.instance;
  const question = 'What should I cook tonight?';
  const notice = 'You left before I could answer';

  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await AppLog.instance.resetAfterDataWipe();
  });

  setUp(() async {
    await NeuraPrefsCache.prefs.clear();
    await NeuraTtsService.instance.setReplySpeechMode(NeuraReplySpeechMode.off);
    SafeBoot.instance.safeMode.value = false;
    CompanionPrivacy.active.value = false;
    kept
      ..clear()
      ..now = DateTime.now;
  });
  tearDown(() {
    SafeBoot.instance.safeMode.value = false;
    CompanionPrivacy.active.value = false;
  });

  void keep(String text) =>
      kept.keep(text, profileEpoch: LocalProfileService.instance.epoch);

  group('kept question', () {
    test('is dropped once privacy or Safe Mode turns on, even briefly', () {
      for (final flag in [
        CompanionPrivacy.active,
        SafeBoot.instance.safeMode
      ]) {
        keep(question);
        flag.value = true;
        flag.value = false;
        expect(kept.take(), isNull);
      }
    });

    test('from before a profile change is not kept', () {
      kept.keep(question, profileEpoch: LocalProfileService.instance.epoch - 1);
      expect(kept.take(), isNull);
    });

    test('is handed over once', () {
      keep(question);
      expect(kept.take(), question);
      expect(kept.take(), isNull);
    });

    test('expires, and does not survive a clock moved back', () {
      final start = DateTime(2026, 12, 18, 9);
      for (final later in [
        start.add(const Duration(minutes: 31)),
        start.subtract(const Duration(minutes: 1)),
      ]) {
        kept.now = () => start;
        keep(question);
        kept.now = () => later;
        expect(kept.take(), isNull, reason: '$later');
      }
    });

    test('is not kept or offered in privacy or Safe Mode', () {
      for (final flag in [
        CompanionPrivacy.active,
        SafeBoot.instance.safeMode
      ]) {
        flag.value = true;
        keep(question);
        flag.value = false;
        expect(kept.take(), isNull);

        keep(question);
        flag.value = true;
        expect(kept.take(), isNull);
        flag.value = false;
      }
    });
  });

  group('leaving chat', () {
    late _SlowOllama ollama;

    Future<void> openChat(WidgetTester tester) async {
      final shell = NeuraShellState();
      addTearDown(shell.dispose);
      await tester.pumpWidget(NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                aiService: NeuraAiService.forTesting(
                    modelRouter: NeuraSecureModelRouter(),
                    configuredReader: () => false,
                    ollama: ollama))),
      ));
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> sendAndLeave(WidgetTester tester, String text,
        {bool minimizeFirst = false}) async {
      await openChat(tester);
      await tester.enterText(find.byType(TextField).last, text);
      await tester.tap(find.byTooltip('Send'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (minimizeFirst) {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }

    String draft(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField).last).controller!.text;

    setUp(() => ollama = _SlowOllama());

    testWidgets('an unanswered question waits in the box, unsent',
        (tester) async {
      await sendAndLeave(tester, question);
      expect(ollama.calls, 1);
      await openChat(tester);
      expect(draft(tester), question);
      expect(find.textContaining(notice), findsOneWidget);
      expect(ollama.calls, 1, reason: 'nothing is sent by itself');
      await tester.pumpWidget(const SizedBox.shrink());
      await openChat(tester);
      expect(draft(tester), isEmpty, reason: 'offered once');
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('also after the window was minimized first', (tester) async {
      await sendAndLeave(tester, question, minimizeFirst: true);
      await openChat(tester);
      expect(draft(tester), question);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('a reply that had started is not offered again',
        (tester) async {
      ollama.partial = 'Try a simple soup. It is warm and quick.';
      await sendAndLeave(tester, question);
      await openChat(tester);
      expect(ollama.calls, 1);
      expect(draft(tester), isEmpty);
      expect(find.textContaining(notice), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });
}
