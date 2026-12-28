import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/encrypted_memory/companion_memory_service.dart';
import 'package:neuro_companion/kids/screens/kids_neura_chat_screen.dart';
import 'package:neuro_companion/persona/agents/agent_persona_catalog.dart';
import 'package:neuro_companion/persona/services/neura_conversation_mode.dart';
import 'package:neuro_companion/reference/neura_reference_shelf.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_offline_budget.dart';
import 'package:neuro_companion/services/neura_selected_context.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records each request and lets the test decide how the reply goes.
class _FakeAi extends NeuraAiService {
  _FakeAi()
      : super.forTesting(
            modelRouter: NeuraSecureModelRouter(),
            configuredReader: () => true);

  final requests = <List<NeuraChatTurn>>[];
  bool fail = false;
  StreamController<String>? pending;
  bool cancelled = false;

  @override
  Stream<String> streamReply(
    List<NeuraChatTurn> history, {
    String agentId = AgentPersonaCatalog.generalId,
    String roomId = 'penthouse',
    String? generationId,
    NeuraToolCommandHandler? onToolCommand,
    NeuraCloudApprovalHandler? requestCloudApproval,
    NeuraSelectedContext? selectedContext,
    bool includePermittedMemory = false,
    CompanionMemoryPermission? memoryPermission,
    bool historyIncludesPrivateContext = false,
    NeuraConversationMode conversationMode = NeuraConversationMode.balanced,
    bool localOllama = false,
    NeuraOfflineBudget offlineBudget = NeuraOfflineBudget.standard,
    String threadContext = '',
    NeuraReferenceGrant? offlineReference,
    int? offlineMaxTokens,
    bool newestSpoken = false,
    NeuraLanguage? replyLanguage,
    CompanionCareTurn? companionCare,
    bool finishWhenUnfocused = false,
  }) {
    requests.add(List.of(history));
    if (fail) return Stream.error(StateError('synthetic failure'));
    return (pending =
            StreamController<String>(onCancel: () => cancelled = true))
        .stream;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    // Replies are not read aloud here, so no native speech is awaited.
    NeuraTtsService.instance.enabled = false;
  });
  tearDownAll(() => NeuraTtsService.instance.enabled = true);

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump();
  }

  Future<void> answer(WidgetTester tester, _FakeAi ai, String text) async {
    ai.pending!.add(text);
    await ai.pending!.close();
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
      'a failed exchange is shown but never sent; earlier turns are kept',
      (tester) async {
    final ai = _FakeAi();
    await tester
        .pumpWidget(MaterialApp(home: KidsNeuraChatScreen(aiService: ai)));
    await tester.pump();
    await send(tester, 'Synthetic first question');
    await answer(tester, ai, 'Synthetic first answer');

    ai.fail = true;
    await send(tester, 'Synthetic failed question');
    expect(find.textContaining("couldn't think of a reply"), findsOneWidget);
    expect(find.text('Synthetic failed question'), findsOneWidget);

    ai.fail = false;
    await send(tester, 'Synthetic third question');
    expect(
      ai.requests.last.map((t) => '${t.isUser ? 'U' : 'N'}:${t.text}'),
      [
        'U:Synthetic first question',
        'N:Synthetic first answer',
        'U:Synthetic third question',
      ],
    );
    await answer(tester, ai, 'Done');
  });

  testWidgets('leaving mid-reply cancels the reply at once', (tester) async {
    final ai = _FakeAi();
    await tester
        .pumpWidget(MaterialApp(home: KidsNeuraChatScreen(aiService: ai)));
    await tester.pump();
    await send(tester, 'Synthetic question');
    ai.pending!.add('Partial ');
    await tester.pump();
    expect(find.textContaining('Partial'), findsOneWidget);
    expect(ai.cancelled, isFalse);

    // The stream is waiting for its next chunk when the child leaves.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(ai.cancelled, isTrue);
    expect(ai.pending!.hasListener, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late words and a late failure after leaving touch nothing',
      (tester) async {
    final ai = _FakeAi();
    await tester
        .pumpWidget(MaterialApp(home: KidsNeuraChatScreen(aiService: ai)));
    await tester.pump();
    await send(tester, 'Synthetic question');
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    // The subscription is gone, so neither event reaches the closed screen.
    ai.pending!.add('late words');
    ai.pending!.addError(StateError('late failure'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
