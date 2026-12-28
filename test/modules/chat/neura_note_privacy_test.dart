import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/chat/neura_chat_screen.dart';
import 'package:neuro_companion/neura_link/local_conversation_session.dart';
import 'package:neuro_companion/neura_shell/neura_shell_state.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_quick_notes.dart';
import 'package:neuro_companion/services/neura_speech_input.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/services/wake_word_prefs.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

import '../../helpers/companion_memory_fixture.dart';

class _NoModel extends Fake implements NeuraAiService {
  int requests = 0;
  @override
  bool get isConfigured => false;
  @override
  bool get cloudRequestsAllowed => false;
  @override
  Map<String, dynamic> get diagnosticsSnapshot => {};
  @override
  void cancelActiveGeneration() {}
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #streamReply) {
      requests++;
      return Stream<String>.value('FICTIONAL unexpected model reply');
    }
    if (invocation.memberName == #warmOffline) return Future<bool>.value(true);
    return super.noSuchMethod(invocation);
  }
}

class _SyntheticSpeech implements NeuraSpeechInput {
  final heard = StreamController<String>.broadcast(sync: true);
  final status = StreamController<String>.broadcast(sync: true);
  int starts = 0;
  int stops = 0;
  @override
  bool isListening = false;
  @override
  Stream<String> get transcriptStream => heard.stream;
  @override
  Stream<String> get finalPhraseStream => heard.stream;
  @override
  Stream<String> get statusStream => status.stream;
  @override
  Future<bool> startRecording() async {
    starts++;
    isListening = true;
    return true;
  }

  @override
  Future<String> stopRecording() async {
    stops++;
    isListening = false;
    return '';
  }

  Future<void> close() async {
    await heard.close();
    await status.close();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('neura/local_conversation');
  late CompanionMemoryFixture fixture;
  late _NoModel ai;
  late _SyntheticSpeech speech;
  late NeuraShellState shell;
  final nativeRequests = <String>[];
  final session = NeuraNoteSession.instance;

  setUp(() async {
    fixture = await CompanionMemoryFixture.create();
    session.discard();
    ai = _NoModel();
    speech = _SyntheticSpeech();
    shell = NeuraShellState();
    nativeRequests.clear();
    WakeWordPrefsController.instance.enabled.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await NeuraTtsService.instance.setReplySpeechMode(NeuraReplySpeechMode.off);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(native,
        (call) async {
      if (call.method == 'send') nativeRequests.add('${call.arguments}');
      return switch (call.method) {
        'start' => 'idle',
        'send' => true,
        'poll' => {'state': 'idle'},
        _ => null,
      };
    });
  });

  tearDown(() async {
    session.discard();
    await NeuraQuickNotes.drainAllForDataWipe();
    shell.dispose();
    await speech.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(native, null);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                aiService: ai,
                memoryService: fixture.memory,
                speechInput: speech,
                localSession: LocalConversationSession(supported: true)))));
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.runAsync(() async {
      // Create persistence futures outside the widget clock so a completed
      // singleton queue never carries a previous test's fake-clock callbacks.
      await tester.tap(find.byTooltip('Send'));
      await NeuraQuickNotes.drainAllForDataWipe();
    });
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
    expect(ai.requests, 0);
    expect(nativeRequests, isEmpty);
    expect(fixture.crypto.encryptions, 0,
        reason: 'No companion-memory writes.');
    expect(fixture.crypto.decryptions, 0, reason: 'No companion-memory reads.');
  }

  void background() {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  void foreground() {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> confirm(WidgetTester tester) async {
    await send(tester, 'Neura, start taking notes');
    expect(find.text('Take notes?'), findsOneWidget);
    expect(speech.starts, 0);
    expect(session.active.value, isFalse);
    await tester.runAsync(() async {
      await tester.tap(find.text('Everyone knows — start'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(session.active.value, isTrue);
    expect(speech.starts, 1);
  }

  testWidgets(
      'five-language intentional notes never enter either model or companion memory',
      (tester) async {
    await mount(tester);
    for (final command in [
      'Neura, take a note: FICTIONAL English marker',
      'Neura, toma nota: FICTIONAL Spanish marker',
      'Neura, prendi nota: FICTIONAL Italian marker',
      'Neura, notiere: FICTIONAL German marker',
      'Neura, prends note: FICTIONAL French marker',
    ]) {
      await send(tester, command);
    }
    final notes = await tester.runAsync(() => NeuraQuickNotes.instance.list());
    expect(notes, hasLength(5));
    expect(speech.starts, 0);
    await close(tester);
  });

  testWidgets(
      'typed note in offline preview is consumed before native model submission',
      (tester) async {
    await mount(tester);
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline text chat (preview)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start offline chat'));
    await tester.pumpAndSettle();
    await send(tester, 'Neura, take a note: FICTIONAL preview marker');
    expect(nativeRequests, isEmpty);
    final notes = await tester.runAsync(() => NeuraQuickNotes.instance.list());
    expect(notes!.single.text, 'FICTIONAL preview marker');
    await close(tester);
  });

  testWidgets(
      'cancelled conversation-note consent starts no capture and saves nothing',
      (tester) async {
    await mount(tester);
    await send(tester, 'Neura, start taking notes');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(speech.starts, 0);
    expect(session.active.value, isFalse);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await close(tester);
  });

  testWidgets(
      'background pauses confirmed notes, refuses late phrases, and never auto-resumes',
      (tester) async {
    await mount(tester);
    await confirm(tester);
    speech.heard.add('FICTIONAL foreground phrase');
    await tester.pump();
    expect(session.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    background();
    await tester.pumpAndSettle();
    expect(session.active.value, isFalse);
    speech.heard.add('FICTIONAL stale background phrase');
    await tester.pump();
    foreground();
    await tester.pumpAndSettle();
    expect(speech.starts, 1);
    expect(session.phrases.value, 1);
    await close(tester);
  });

  testWidgets('Safe Mode pauses notes immediately and rejects late speech',
      (tester) async {
    await mount(tester);
    await confirm(tester);
    speech.heard.add('FICTIONAL before Safe Mode');
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pumpAndSettle();
    expect(session.active.value, isFalse);
    speech.heard.add('FICTIONAL late Safe Mode phrase');
    await tester.pump();
    expect(session.phrases.value, 1);
    expect(speech.isListening, isFalse);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await close(tester);
  });

  testWidgets('consent dialog cannot survive a background and return cycle',
      (tester) async {
    await mount(tester);
    await send(tester, 'Neura, start taking notes');
    background();
    await tester.pump();
    foreground();
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('Everyone knows — start'));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(speech.starts, 0);
    expect(session.active.value, isFalse);
    await close(tester);
  });

  testWidgets(
      'covering chat pauses unsaved notes without persisting or restarting',
      (tester) async {
    await mount(tester);
    await confirm(tester);
    speech.heard.add('FICTIONAL before navigation');
    await tester.pump();
    final navigator =
        Navigator.of(tester.element(find.byType(NeuraChatScreen)));
    unawaited(navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('FICTIONAL next screen')))));
    await tester.pumpAndSettle();
    expect(session.active.value, isFalse);
    expect(session.hasUnsaved, isTrue);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(speech.starts, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await close(tester);
  });

  testWidgets(
      'profile note request is refused without falling through to a model',
      (tester) async {
    await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, true);
    await mount(tester);
    await send(tester, 'Neura, take a note: FICTIONAL profile marker');
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(find.text('Notes are not available here.'), findsOneWidget);
    await close(tester);
  });
}
