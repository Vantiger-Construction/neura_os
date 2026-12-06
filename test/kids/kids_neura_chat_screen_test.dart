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
  }) {
    requests.add(List.of(history));
    if (fail) return Stream.error(StateError('synthetic failure'));
    return (pending = StreamController<String>()).stream;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a failure notice is shown but never sent to the model',
      (tester) async {
    final ai = _FakeAi()..fail = true;
    await tester
        .pumpWidget(MaterialApp(home: KidsNeuraChatScreen(aiService: ai)));
    await tester.pump();
    await send(tester, 'Synthetic first question');
    expect(find.textContaining("couldn't think of a reply"), findsOneWidget);

    ai.fail = false;
    await send(tester, 'Synthetic second question');
    final history = ai.requests.last;
    expect(history.last.text, 'Synthetic second question');
    expect(history.any((t) => t.text.contains("couldn't think")), isFalse);
    expect(history.where((t) => !t.isUser), isEmpty);
    await ai.pending!.close();
    await tester.pump();
  });

  testWidgets('leaving mid-reply does not touch the closed screen',
      (tester) async {
    final ai = _FakeAi();
    await tester
        .pumpWidget(MaterialApp(home: KidsNeuraChatScreen(aiService: ai)));
    await tester.pump();
    await send(tester, 'Synthetic question');
    ai.pending!.add('Partial ');
    await tester.pump();
    expect(find.textContaining('Partial'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    // A late delta and a late failure after disposal must be ignored.
    ai.pending!.add('late words');
    ai.pending!.addError(StateError('late failure'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
