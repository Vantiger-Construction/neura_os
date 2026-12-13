import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_chat_history.dart';
import 'package:neuro_companion/src/modules/privacy/privacy_home_screen.dart';

class _FakeChatHistory implements NeuraChatHistory {
  @override
  bool enabled = false;
  int deletions = 0;
  bool failNext = false;

  @override
  set clock(DateTime Function() now) {}

  @override
  Future<void> setEnabled(bool on) async {
    if (failNext) {
      failNext = false;
      throw StateError('unconfirmed');
    }
    enabled = on;
    if (!on) deletions++;
  }

  @override
  Future<void> deleteAll() async => deletions++;

  @override
  Future<List<NeuraSavedChatTurn>> load() async => const [];

  @override
  Future<void> saveExchange(String userText, String reply) async {}

  @override
  Future<void> resetAfterDataWipe() async {}

  @override
  Future<void> resumeAfterDataWipe() async {}
}

void main() {
  Future<_FakeChatHistory> pump(WidgetTester tester) async {
    final history = _FakeChatHistory();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChatHistoryToggle(history: history)),
    ));
    return history;
  }

  testWidgets('off by default; turning on saves', (tester) async {
    final history = await pump(tester);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    expect(find.text('Delete saved chats'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(history.enabled, isTrue);
    expect(find.text('Delete saved chats'), findsOneWidget);
  });

  testWidgets('turning off asks first, then deletes', (tester) async {
    final history = await pump(tester);
    history.enabled = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChatHistoryToggle(history: history)),
    ));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Turn off and delete saved chats?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(history.enabled, isTrue);
    expect(history.deletions, 0);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off and delete'));
    await tester.pumpAndSettle();
    expect(history.enabled, isFalse);
    expect(history.deletions, 1);
    expect(find.text('Saved chats were deleted.'), findsOneWidget);
  });

  testWidgets('an unconfirmed deletion is not reported as done',
      (tester) async {
    final history = await pump(tester);
    history.enabled = true;
    history.failNext = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ChatHistoryToggle(history: history)),
    ));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off and delete'));
    await tester.pumpAndSettle();
    expect(find.text('Saved chats were deleted.'), findsNothing);
    expect(find.textContaining('could not be confirmed'), findsOneWidget);
    expect(history.enabled, isTrue);
  });
}
