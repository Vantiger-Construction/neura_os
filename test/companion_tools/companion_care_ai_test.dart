import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Model extends NeuraOllamaChat {
  _Model() : super(supported: true);
  String cue = '', system = '';
  List<Map<String, dynamic>> messages = [], tools = [];
  @override
  Future<String> reply(
      {required String system,
      required List<Map<String, dynamic>> messages,
      required NeuraGenerationCancel cancel,
      void Function(String)? onPartial,
      List<Map<String, dynamic>> tools = const [],
      String cue = '',
      int? maxTokens}) async {
    this.cue = cue;
    this.system = system;
    this.messages = messages;
    this.tools = tools;
    return tools.isEmpty
        ? 'Synthetic clarification question?'
        : jsonEncode({'text': 'Synthetic reply.', 'tool_calls': []});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await AppLog.instance.resetAfterDataWipe();
  });
  setUp(() {
    SafeBoot.instance.safeMode.value = false;
  });
  const turns = [
    NeuraChatTurn(
        isUser: true, text: 'I am unsure about a fictional conversation.')
  ];
  for (final language in NeuraLanguage.values) {
    test(
        'understanding and support instructions fit the cue in ${language.code}',
        () async {
      final model = _Model();
      final ai = NeuraAiService.forTesting(
          modelRouter: NeuraSecureModelRouter(),
          configuredReader: () => false,
          ollama: model);
      var action = false;
      await ai.streamReply(turns,
          localOllama: true,
          newestSpoken: true,
          replyLanguage: language,
          companionCare: const CompanionCareTurn(
              style: CompanionSupportStyle.listen,
              understandFirst: true,
              lowDemand: true), onToolCommand: (_) async {
        action = true;
        return true;
      }).join();
      expect(model.cue, contains('Wait for confirmation before advice'));
      expect(model.cue, contains('Listen:'));
      expect(model.cue, contains('at most two short sentences'));
      expect(utf8.encode(model.cue).length,
          lessThanOrEqualTo(NeuraOllamaChat.maxCueBytes));
      expect(model.tools, isEmpty);
      expect(action, isFalse);
      expect(model.system, isNot(contains('Wait for confirmation')));
    });
  }
  test(
      'explicit care context stays bounded within the existing local history budget',
      () async {
    final model = _Model();
    final ai = NeuraAiService.forTesting(
        modelRouter: NeuraSecureModelRouter(),
        configuredReader: () => false,
        ollama: model);
    await ai
        .streamReply(turns,
            localOllama: true,
            companionCare: const CompanionCareTurn(
                context: 'Fictional circumstance: moving a bookcase.'))
        .join();
    expect(
        model.messages
            .any((m) => '${m['content']}'.contains('moving a bookcase')),
        isTrue);
    expect(
        model.messages
            .map((m) => utf8.encode(m['content'] as String).length)
            .fold(0, (a, b) => a + b),
        lessThanOrEqualTo(4000));
    expect(model.system, isNot(contains('moving a bookcase')));
  });
  test('care context cannot enter a cloud route or exceed its own byte cap',
      () async {
    final model = _Model();
    final ai = NeuraAiService.forTesting(
        modelRouter: NeuraSecureModelRouter(),
        configuredReader: () => true,
        ollama: model);
    await expectLater(
        ai
            .streamReply(turns,
                companionCare: const CompanionCareTurn(
                    context: 'Fictional private context'))
            .join(),
        throwsStateError);
    await expectLater(
        ai
            .streamReply(turns,
                localOllama: true,
                companionCare:
                    CompanionCareTurn(context: List.filled(901, 'a').join()))
            .join(),
        throwsStateError);
    expect(model.messages, isEmpty);
  });
}
