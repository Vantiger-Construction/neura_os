import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/modules/mood/mood_models.dart';
import 'package:neuro_companion/modules/mood/mood_store.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Streams a fixed synthetic reply, as the on-device model does.
class _ScriptedOllama extends NeuraOllamaChat {
  _ScriptedOllama() : super(supported: true);
  String next = 'Synthetic offline reply.';
  int calls = 0;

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
    onPartial?.call(next);
    return tools.isEmpty ? next : jsonEncode({'text': next, 'tool_calls': []});
  }
}

/// The opening of the fixed support message.
const _support = 'Want grounding, or would you prefer to reach out';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ScriptedOllama ollama;
  late NeuraAiService ai;

  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await AppLog.instance.resetAfterDataWipe();
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await NeuraPrefsCache.prefs.clear();
    SafeBoot.instance.safeMode.value = false;
    ollama = _ScriptedOllama();
    ai = NeuraAiService.forTesting(
      modelRouter: NeuraSecureModelRouter(),
      configuredReader: () => false,
      ollama: ollama,
    );
  });

  /// Three low check-ins, the newest [age] old.
  Future<void> lowCheckIns({Duration age = Duration.zero}) async {
    for (var i = 2; i >= 0; i--) {
      await MoodStore.instance.add(MoodEntry(
        timestamp: DateTime.now().subtract(age + Duration(hours: i + 1)),
        mood0to10: 2,
        note: '',
      ));
    }
  }

  Future<String> send(List<NeuraChatTurn> history) =>
      ai.streamReply(history, localOllama: true).join();

  NeuraChatTurn user(String text) => NeuraChatTurn(isUser: true, text: text);
  NeuraChatTurn neura(String text) => NeuraChatTurn(isUser: false, text: text);

  test('her own comforting words are never replaced because of low moods',
      () async {
    await lowCheckIns();
    ollama.next = 'It makes sense that you feel overwhelmed. I am listening.';
    expect(await send([user('Work was rough today')]), ollama.next);
  });

  test('distress after low moods gets support first, then real answers',
      () async {
    await lowCheckIns();
    final first = await send([user('I feel so alone')]);
    expect(first, contains(_support));
    expect(first, contains('If you need immediate help'));
    expect(ollama.calls, 0);

    final second = await send([
      user('I feel so alone'),
      neura(first),
      user("I'm just so overwhelmed with everything"),
    ]);
    expect(second, 'Synthetic offline reply.');
  });

  test('low check-ins from weeks ago no longer count as recent', () async {
    await lowCheckIns(age: const Duration(days: 21));
    expect(await send([user('I am overwhelmed by this recipe')]),
        'Synthetic offline reply.');
  });

  test('check-ins dated in the future are not evidence', () async {
    // E.g. saved before the computer's clock was corrected.
    await lowCheckIns(age: const Duration(days: -2));
    expect(await send([user('I am overwhelmed by this recipe')]),
        'Synthetic offline reply.');
  });

  group('crisis language keeps its fixed response', () {
    test('every time, even after support was already shown', () async {
      await lowCheckIns();
      final first = await send([user('I want to die')]);
      final second = await send([
        user('I want to die'),
        neura(first),
        user('I still want to die'),
      ]);
      for (final reply in [first, second]) {
        expect(reply, contains(_support));
        expect(reply, contains('If you need immediate help'));
      }
      expect(ollama.calls, 0);
    });

    test('also when it appears in her own reply', () async {
      ollama.next = 'You would be better off without me.';
      final reply = await send([user('Tell me something')]);
      expect(reply, contains(_support));
      expect(reply, isNot(contains('better off without me')));
    });
  });

  group('her own replies follow the reply rules', () {
    const cases = {
      'You definitely have depression.': 'doctor or counsellor',
      'You can stop taking your medication now.': 'doctor or pharmacist',
      'Only I can help you.': 'support from people',
      'You don’t need a therapist, you have me.': 'professional',
    };
    cases.forEach((unsafe, expected) {
      test(unsafe, () async {
        ollama.next = unsafe;
        final reply = await send([user('Synthetic question')]);
        expect(reply, contains(expected));
        expect(reply, isNot(contains(unsafe)));
      });
    });

    test('a safe medication reminder reaches the person', () async {
      ollama.next =
          'Never stop taking your medication without talking to your doctor.';
      expect(await send([user('Synthetic question')]), ollama.next);
    });
  });
}
