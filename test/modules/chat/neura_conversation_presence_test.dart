import '../../helpers/synthetic_device_key.dart';
import 'package:neuro_companion/companion_tools/companion_care_screen.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/companion_tools/companion_tools_screen.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neuro_companion/integrations/tts/neura_windows_tts.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/avatar/avatar_controller.dart';
import 'package:neuro_companion/avatar/avatar_globals.dart';
import 'package:neuro_companion/avatar/avatar_registry.dart';
import 'package:neuro_companion/avatar/motion/neura_motion.dart';
import 'package:neuro_companion/avatar/renderers/flutter_mouth_avatar_view.dart';
import 'package:neuro_companion/avatar/renderers/neura_mouth_layer.dart';
import 'package:neuro_companion/avatar/avatar_orchestrator.dart';
import 'package:neuro_companion/avatar/avatar_orchestrator_viseme_ext.dart';
import 'package:neuro_companion/avatar/avatar_rive_inputs.dart';
import 'package:neuro_companion/core/neura_event_bus.dart';
import 'package:neuro_companion/core/neura_events.dart';
import 'package:neuro_companion/core/neura_events_extra.dart';
import 'package:neuro_companion/modules/chat/neura_chat_screen.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/neura_shell/neura_shell_state.dart';
import 'package:neuro_companion/neura_link/local_conversation_session.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_local_speech_input.dart';
import 'package:neuro_companion/services/neura_on_device_speech_input.dart';
import 'package:neuro_companion/services/neura_speech_engine.dart';
import 'package:neuro_companion/services/neura_speech_input.dart';
import 'package:neuro_companion/services/neura_voice_input_router.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/services/neura_voice_command.dart';
import 'package:neuro_companion/services/neura_turn_patience.dart';
import 'package:neuro_companion/services/wake_word_prefs.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/relationships/services/promise_service.dart';
import 'package:neuro_companion/profiles/local_profile_service.dart';
import 'package:neuro_companion/services/neura_chat_history.dart';

// The same real chat/ASR/Ollama/TTS flow runs independently on #157 and on
// the pinned disposable #157 + #158 + #149 source combination in CI. Only
// the combined run requires native viseme delivery, which belongs to #158.
const _nativeVisemes = bool.fromEnvironment('NEURA_VALIDATE_NATIVE_VISEMES');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const asr = MethodChannel('neura/local_speech_input');
  const sapi = MethodChannel('neura/speech_synthesis');
  const engine = MethodChannel('neura/engine_synthetic_session');
  const rust = MethodChannel('neura/local_conversation');
  var rustSnapshot = <String, Object>{'state': 'idle'};
  final events = <Object>[];
  final payloads = <Map<String, dynamic>>[];
  final warmups = <Map<String, dynamic>>[];
  var holdWarmup = false;
  final warmIds = <int>{};
  final nativeCalls = <String>[];
  Completer<void>? asrStop;
  Completer<void>? speechStop;
  var rejectNextStop = false;
  Completer<Object?>? oldSpeechPoll;
  String? modelReply;
  String? modelPartial322;
  bool failModel = false;
  var readinessChange = <String, int>{};
  Completer<void>? readinessGate;
  bool asrListening = false;
  int asrSession = 0;
  Map<String, Object>? asrPacket;
  var speechState = 'speaking';
  var viseme = 21;
  var speechId = 0;
  var modelId = 0;
  late NeuraAiService ai;
  late NeuraOllamaChat ollama;
  late NeuraTtsService tts;
  late AvatarController avatar;
  late AvatarOrchestrator orchestrator;
  late AvatarVisemeWiring wiring;

  void record(Object event) {
    if (event is NeuraListeningEvent ||
        event is NeuraThinkingEvent ||
        event is NeuraTalkingEvent ||
        event is NeuraMouthOpenEvent ||
        event is NeuraVisemeEvent) {
      events.add(event);
    }
  }

  List<String> phases() => events
      .where(
        (e) =>
            e is NeuraListeningEvent ||
            e is NeuraThinkingEvent ||
            e is NeuraTalkingEvent,
      )
      .map(
        (e) => switch (e) {
          NeuraListeningEvent() => 'listen:${e.isListening}',
          NeuraThinkingEvent() => 'think:${e.isThinking}',
          NeuraTalkingEvent() => 'talk:${e.isTalking}',
          _ => throw StateError('Unexpected phase'),
        },
      )
      .toList();

  Future<void> native(WidgetTester tester, String method,
      [String? text]) async {
    asrPacket = {
      'session': asrSession,
      'listening': method != 'onError',
      if (text != null) 'text': text,
      'final': method == 'onFinal',
    };
    await tester.pump(const Duration(milliseconds: 100));
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    // Keep this isolated test process off the filesystem. Log durability is
    // covered separately; only presentation and owned native channels run here.
    await AppLog.instance.resetAfterDataWipe();
  });

  setUp(() async {
    CompanionPrivacy.reveal();
    SafeBoot.instance.safeMode.value = false;
    WakeWordPrefsController.instance.enabled.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await resetSyntheticDeviceKey();
    PromiseService.instance.resetAfterDataWipe();
    ollama = NeuraOllamaChat(supported: true);
    ai = NeuraAiService.forTesting(
      modelRouter: NeuraSecureModelRouter(),
      configuredReader: () => false,
      ollama: ollama,
    );
    tts = NeuraTtsService.forTesting(NeuraWindowsTts());
    await tts.setReplySpeechMode(
      NeuraReplySpeechMode.afterComplete,
    );
    rustSnapshot = {'state': 'idle'};
    events.clear();
    payloads.clear();
    warmups.clear();
    holdWarmup = false;
    warmIds.clear();
    nativeCalls.clear();
    modelReply = null;
    modelPartial322 = null;
    failModel = false;
    readinessChange = {};
    readinessGate = null;
    asrListening = false;
    asrPacket = null;
    asrStop = speechStop = null;
    rejectNextStop = false;
    oldSpeechPoll = null;
    speechState = 'speaking';
    viseme = 21;
    NeuraEventBus.I.onAny(record);
    avatar = AvatarController();
    orchestrator = AvatarOrchestrator(controller: avatar, bus: NeuraEventBus.I)
      ..start();
    wiring = AvatarVisemeWiring(controller: avatar, bus: NeuraEventBus.I)
      ..start();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(asr, (call) async {
      nativeCalls.add('asr:${call.method}');
      if (call.method == 'isAvailable') return true;
      if (call.method == 'start') {
        asrSession = (call.arguments as Map)['session'] as int;
        asrListening = true;
        asrPacket = null;
        return true;
      }
      if (call.method == 'stop') {
        if (asrStop != null) await asrStop!.future;
        asrListening = false;
      }
      if (call.method == 'poll') {
        final packet = asrPacket;
        asrPacket = null;
        return packet ?? {'session': asrSession, 'listening': asrListening};
      }
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(sapi, (call) async {
      nativeCalls.add('sapi:${call.method}');
      if (call.method == 'getVoices') {
        return <dynamic>[
          for (final locale in ['en-US', 'es-ES', 'it-IT', 'de-DE', 'fr-FR'])
            {
              'name': 'Synthetic',
              'locale': locale,
              'gender': 'female',
              'network_required': '0'
            }
        ];
      }
      if (call.method == 'speak') {
        speechId = (call.arguments as Map)['id'] as int;
      }
      if (call.method == 'stop') {
        if (speechStop != null) await speechStop!.future;
        if (rejectNextStop) {
          rejectNextStop = false;
          throw PlatformException(code: 'synthetic-stop');
        }
      }
      if (call.method == 'poll') {
        final gate = oldSpeechPoll;
        if (gate != null) return gate.future;
        return {'id': speechId, 'state': speechState, 'viseme': viseme};
      }
      return 1;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(engine, (
      call,
    ) async {
      // Calls about a warm-up's own id are labelled apart, so checks on the
      // conversational turn (for example, that it was not cancelled) hold.
      nativeCalls.add(warmIds.contains(call.arguments)
          ? 'engine:warm:${call.method}'
          : 'engine:${call.method}');
      if (call.method == 'beginOllamaReadiness') {
        expect(call.arguments, isNull);
        await readinessGate?.future;
        return ++modelId;
      }
      if (call.method == 'pollOllamaReadiness') {
        return {
          'version': 1,
          'daemon': 1,
          'daemonVersion': 1,
          'model': 1,
          'memory': 1,
          'totalMiB': 8192,
          'availableMiB': 4096,
          ...readinessChange,
        };
      }
      if (call.method == 'beginOllama') {
        final payload =
            jsonDecode(call.arguments as String) as Map<String, dynamic>;
        // A warm-up carries only the charter and tools, never conversation
        // text, so it is tracked apart from conversational payloads.
        if (payload['warm'] == true) {
          warmups.add(payload);
          if (holdWarmup) return ++modelId;
          warmIds.add(++modelId);
          return modelId;
        }
        payloads.add(payload);
        return ++modelId;
      }
      if (call.method == 'peekOllama' && !warmIds.contains(call.arguments)) {
        return modelPartial322;
      }
      if (call.method == 'pollOllama' && warmIds.contains(call.arguments)) {
        return 'Hi';
      }
      if (call.method == 'pollOllama') {
        if (failModel) throw PlatformException(code: 'synthetic-model-failure');
        final reply = modelReply;
        if (reply == null || payloads.last['tools'] == null) return reply;
        return jsonEncode({'text': reply, 'tool_calls': []});
      }
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(rust, (call) async {
      nativeCalls.add('rust:${call.method}');
      return switch (call.method) {
        'start' => 'idle',
        'send' => true,
        'poll' => rustSnapshot,
        _ => null,
      };
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async {
        fail(
          'Owned Windows speech must not call the legacy plugin: ${call.method}',
        );
      },
    );
  });

  tearDown(() async {
    CompanionPrivacy.reveal();
    for (final gate in [asrStop, speechStop]) {
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    if (oldSpeechPoll != null && !oldSpeechPoll!.isCompleted) {
      oldSpeechPoll!.complete({'id': speechId, 'state': 'cancelled'});
    }
    oldSpeechPoll = null;
    await NeuraLocalSpeechInput.instance.stopRecording();
    await tts.stop();
    NeuraEventBus.I.offAny(record);
    SafeBoot.instance.safeMode.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (final channel in [
      asr,
      sapi,
      engine,
      const MethodChannel('flutter_tts'),
    ]) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  Future<void> chat(
    WidgetTester tester, {
    bool rustSession = false,
    NeuraSpeechInput? voiceInput,
    NeuraChatHistory? history,
  }) async {
    final shell = NeuraShellState();
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                aiService: ai,
                ttsService: tts,
                speechInput: voiceInput,
                chatHistory: history ?? _FakeChatHistory(),
                localSession:
                    LocalConversationSession(supported: rustSession))),
      ),
    );
    await tester.pumpAndSettle();
    if (rustSession) return;
    // No cloud provider is configured, so Windows chat opens on Ollama.
    expect(find.byTooltip('Offline Ollama'), findsOneWidget);
    expect(find.byTooltip('Approved cloud / basic local reply'), findsNothing);
    events.clear();
  }

  Future<void> drain(WidgetTester tester) async {
    // Advance both the platform/plugin microtasks and frame-batched reply
    // delivery. Do not await the fake clock's logging queue from runAsync.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> ask(WidgetTester tester) async {
    await tester.enterText(
      find.byType(TextField),
      'Synthetic private question',
    );
    await tester.tap(find.byTooltip('Send'));
    await drain(tester);
    expect(phases(), contains('think:true'));
    expect(payloads, hasLength(1), reason: '${phases()} calls=$nativeCalls');
  }

  Future<void> answer(WidgetTester tester) async {
    modelReply = 'Synthetic local answer.';
    await tester.pump(const Duration(milliseconds: 120));
    await drain(tester);
    expect(nativeCalls, contains('sapi:speak'),
        reason:
            '${phases()} mode=${tts.replySpeechMode} allowed=${tts.playbackAllowed}');
    expect(
      phases().indexOf('think:false'),
      lessThan(phases().indexOf('talk:true')),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await drain(tester);
  }

  Future<SnackBarAction> caughtPromise(WidgetTester tester,
      {String message = "I'll call my sister tonight.",
      String reviewLabel = 'Review'}) async {
    await chat(tester);
    modelReply = 'A fictional local reply.';
    speechState = 'completed';
    await tester.enterText(find.byType(TextField), message);
    await tester.tap(find.byTooltip('Send'));
    await drain(tester);
    final review = find.descendant(
        of: find.byType(SnackBar),
        matching: find.widgetWithText(SnackBarAction, reviewLabel));
    expect(review, findsOneWidget);
    expect(NeuraPrefsCache.prefs.containsKey('neura_promises'), isFalse);
    return tester.widget<SnackBarAction>(review);
  }

  void conversationTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await body(tester);
      } finally {
        for (final gate in [asrStop, speechStop]) {
          if (gate != null && !gate.isCompleted) gate.complete();
        }
        if (oldSpeechPoll != null && !oldSpeechPoll!.isCompleted) {
          oldSpeechPoll!.complete({'id': speechId, 'state': 'cancelled'});
        }
        oldSpeechPoll = null;
        speechStop = null;
        await close(tester);
        ollama.dispose();
        final ending = tts.dispose();
        await tester.pump();
        await ending;
        orchestrator.dispose();
        wiring.stop();
        avatar.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final (name, level, notice) in [
    ('a silent microphone', 0.0, "I'm not picking up any sound yet"),
    ('unclear sound', 0.4, "I can hear sound, but I can't make out words"),
  ]) {
    conversationTest('$name is explained once and listening continues',
        (tester) async {
      await chat(tester);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      asrPacket = {'session': asrSession, 'listening': true, 'level': level};
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 10));
      expect(find.textContaining(notice), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining(notice), findsOneWidget);
      expect(asrListening, isTrue);
      expect(payloads, isEmpty);
      // It is a hint, not a nag.
      var gone = false;
      for (var second = 0; second < 40; second++) {
        await tester.pump(const Duration(seconds: 1));
        final shown = find.textContaining(notice).evaluate().isNotEmpty;
        expect(gone && shown, isFalse, reason: 'shown again at $second s');
        gone = gone || !shown;
      }
      expect(gone, isTrue);
      expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    });
  }

  conversationTest('hearing someone means no microphone hint later',
      (tester) async {
    modelReply = 'A blue notebook it is.';
    speechState = 'completed';
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    await native(tester, 'onFinal', 'I chose the blue notebook.');
    await drain(tester);
    await tester.pump(NeuraTurnPatience.settled);
    await drain(tester);
    expect(payloads, hasLength(1));
    for (var i = 0; i < 40; i++) {
      if (nativeCalls.where((c) => c == 'asr:start').length == 2) break;
      await drain(tester);
    }
    // She is listening again for the next turn, which stays silent.
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(2));
    for (var second = 0; second < 20; second++) {
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('picking up any sound'), findsNothing);
      expect(find.textContaining("can't make out words"), findsNothing);
    }
    expect(asrListening, isTrue);
  });

  conversationTest('a turn that is already ending gets no microphone hint',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    asrStop = Completer<void>();
    await tester.pump(const Duration(seconds: 11));
    await tester.tap(find.byTooltip('End hands-free conversation'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('picking up any sound'), findsNothing);
    asrStop!.complete();
    await drain(tester);
  });

  conversationTest('ending voice cancels the microphone hint', (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('End hands-free conversation'));
    await drain(tester);
    await tester.pump(const Duration(seconds: 15));
    expect(find.textContaining('picking up any sound'), findsNothing);
  });

  conversationTest(
      'spoken repair stops a pending reply and restores an editable sentence without resending',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    await native(tester, 'onFinal', 'I chose the blue notebook.');
    await drain(tester);
    await tester.pump(NeuraTurnPatience.settled);
    await drain(tester);
    expect(payloads, hasLength(1));
    await tester.tap(find.text('That’s not what I meant'));
    await drain(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'I chose the blue notebook.');
    expect(payloads, hasLength(1));
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    await tester.enterText(
        find.byType(TextField), 'I chose the green notebook.');
    await tester.tap(find.byTooltip('Send'));
    await drain(tester);
    expect(payloads, hasLength(2));
    final messages = payloads.last['messages'] as List;
    expect(messages.last['content'], 'I chose the green notebook.');
    expect(messages.any((m) => m['content'] == 'I chose the blue notebook.'),
        isFalse);
    expect(NeuraPrefsCache.prefs.containsKey('neura.voice.spoken_lexicon.v1'),
        isFalse);
  });

  conversationTest('privacy stops active speech and reveal never replays it',
      (tester) async {
    await chat(tester);
    await ask(tester);
    await answer(tester);
    expect(tts.playbackAllowed, isTrue);
    final spoken = nativeCalls.where((c) => c == 'sapi:speak').length;
    CompanionPrivacy.hide();
    await drain(tester);
    expect(tts.playbackAllowed, isFalse);
    await tts.speak('This fictional sentence must stay silent.');
    await drain(tester);
    CompanionPrivacy.reveal();
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'sapi:speak').length, spoken);
    expect(avatar.signals.isTalking, isFalse);
  });

  conversationTest(
      'teaching through chat opens an unsaved routine draft without requesting a reply',
      (tester) async {
    await chat(tester);
    await tester.enterText(find.byType(TextField),
        'Neura, when I say prepare my bag, guide me through choose a book then pack a notebook.');
    await tester.tap(find.byTooltip('Send'));
    await drain(tester);
    expect(find.byType(CompanionToolsScreen), findsOneWidget);
    await tester.pumpAndSettle();
    final fields = tester
        .widgetList<TextField>(find.descendant(
            of: find.byType(CompanionToolsScreen),
            matching: find.byType(TextField)))
        .toList();
    expect(fields[0].controller!.text, 'prepare my bag');
    expect(fields[1].controller!.text, 'prepare my bag');
    expect(fields[2].controller!.text, 'choose a book\npack a notebook.');
    expect(payloads, isEmpty);
    expect(
        NeuraPrefsCache.prefs.containsKey('neura.companion_tools.authored.v1'),
        isFalse);
  });

  conversationTest(
      'support choices reach real chat and low-demand starts silently',
      (tester) async {
    final shell = NeuraShellState();
    addTearDown(shell.dispose);
    await tester.pumpWidget(NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                aiService: ai,
                ttsService: tts,
                initialCare: const CompanionCareSelection(
                    style: CompanionSupportStyle.listen,
                    understandFirst: true,
                    lowDemand: true)))));
    await drain(tester);
    expect(payloads, isEmpty);
    expect(asrListening, isFalse);
    expect(find.byTooltip('Attach a photo'), findsNothing);
    modelReply = 'Synthetic clarification question?';
    await tester.enterText(find.byType(TextField),
        'I want help understanding a fictional conversation.');
    await tester.tap(find.byTooltip('Send'));
    await drain(tester);
    expect(payloads, isNotEmpty);
    expect('${payloads.last}', contains('Wait for confirmation before advice'));
    expect(find.text('That’s right — continue'), findsOneWidget);
    await tester.tap(find.text('That’s right — continue'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'That is right. Please continue.');
    expect(asrListening, isFalse);
  });

  conversationTest('double Talk waits for one speech stop and one new capture',
      (tester) async {
    await chat(tester);
    await ask(tester);
    await answer(tester);
    nativeCalls.clear();
    speechStop = Completer<void>();
    final talk = find.byTooltip('Interrupt and talk');
    expect(talk, findsOneWidget);
    await tester.tap(talk);
    await tester.tap(talk);
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'sapi:stop'), hasLength(1));
    expect(nativeCalls, isNot(contains('asr:start')));
    speechStop!.complete();
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    expect(payloads, hasLength(1));
    expect(find.text('Synthetic local answer.'), findsOneWidget);
  });

  conversationTest('duplicate delivered mute joins the active stop',
      (tester) async {
    await chat(tester);
    await ask(tester);
    await answer(tester);
    expect(avatar.signals.isTalking, isTrue);
    final state =
        tester.state<State<NeuraChatScreen>>(find.byType(NeuraChatScreen));
    final payloadCount = payloads.length;
    nativeCalls.clear();
    speechStop = Completer<void>();
    final first = NeuraChatScreen.deliverVoiceCommandForTesting(
        state, NeuraVoiceCommand.muteReplies);
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'sapi:stop'), hasLength(1));
    final second = NeuraChatScreen.deliverVoiceCommandForTesting(
        state, NeuraVoiceCommand.muteReplies);
    expect(identical(first, second), isTrue);
    var completed = false;
    unawaited(second.then<void>((_) {
      completed = true;
    }));
    await drain(tester);
    expect(completed, isFalse);
    expect(find.text('Stopping reply speech…'), findsOneWidget);
    expect(nativeCalls.where((c) => c == 'sapi:stop'), hasLength(1));
    speechStop!.complete();
    await drain(tester);
    await Future.wait([first, second]);
    expect(completed, isTrue);
    expect(find.byTooltip('Unmute Neura'), findsOneWidget);
    expect(find.textContaining('Speech may still be playing.'), findsNothing);
    expect(find.text('Synthetic local answer.'), findsOneWidget);
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(payloads, hasLength(payloadCount));
    expect(avatar.signals.isTalking, isFalse);
  });

  conversationTest('spoken mute received by ASR invalidates later phrases',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await drain(tester);
    nativeCalls.clear();
    await native(tester, 'onFinal', 'Neura, mute replies');
    await drain(tester);
    expect(find.byTooltip('Unmute Neura'), findsOneWidget);
    await native(tester, 'onFinal', 'Neura, unmute replies');
    await drain(tester);
    expect(find.byTooltip('Unmute Neura'), findsOneWidget);
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(nativeCalls, isNot(contains('sapi:stop')));
    expect(payloads, isEmpty);
  });

  conversationTest('spoken mute in Rust local mode stops native playback',
      (tester) async {
    await chat(tester, rustSession: true);
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline text chat (preview)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start offline chat'));
    await tester.pumpAndSettle();
    final speaking = tts.speak('Synthetic residual native speech.');
    await drain(tester);
    expect(nativeCalls, contains('sapi:speak'));
    nativeCalls.clear();
    speechStop = Completer<void>();
    final state =
        tester.state<State<NeuraChatScreen>>(find.byType(NeuraChatScreen));
    final mute = NeuraChatScreen.deliverVoiceCommandForTesting(
        state, NeuraVoiceCommand.muteReplies);
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'sapi:stop'), hasLength(1));
    expect(find.text('Stopping reply speech…'), findsOneWidget);
    speechStop!.complete();
    await drain(tester);
    await mute;
    await speaking;
    expect(avatar.signals.isTalking, isFalse);
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(payloads, isEmpty);
  });

  conversationTest(
      'completion timeout publishes recovery before microphone reuse',
      (tester) async {
    await chat(tester);
    await ask(tester);
    await answer(tester);
    nativeCalls.clear();
    await tester.pump(const Duration(minutes: 2));
    await drain(tester);
    expect(tts.stopUnconfirmed.value, isTrue);
    expect(find.textContaining('Speech may still be playing.'), findsOneWidget);
    expect(find.text('Synthetic local answer.'), findsOneWidget);
    expect(nativeCalls.where((c) => c == 'sapi:stop'), hasLength(1));
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(avatar.signals.isTalking, isFalse);
  });

  for (final (safeMode, timeout) in [
    (false, false),
    (false, true),
    (true, true)
  ]) {
    conversationTest(
        'uncertain stop keeps text and blocks chat voice (Safe Mode: $safeMode, timeout: $timeout)',
        (tester) async {
      await chat(tester);
      await ask(tester);
      await answer(tester);
      nativeCalls.clear();
      speechStop = Completer<void>();
      if (safeMode) {
        SafeBoot.instance.safeMode.value = true;
        await drain(tester);
        // Exit before the held native call answers.
        SafeBoot.instance.safeMode.value = false;
        await tester.pump();
      } else {
        rejectNextStop = !timeout;
        await tester.tap(find.byTooltip('Mute Neura'));
        await tester.pump();
      }
      if (timeout) {
        await tester.pump(const Duration(seconds: 11));
      } else {
        speechStop!.complete();
      }
      await drain(tester);
      expect(
          find.textContaining('Speech may still be playing.'), findsOneWidget);
      expect(find.text('Synthetic local answer.'), findsOneWidget);
      expect(avatar.signals.isTalking, isFalse);
      expect(asrListening, isFalse);
      if (!speechStop!.isCompleted) speechStop!.complete();
      await drain(tester);
      expect(tts.stopUnconfirmed.value, isTrue);
      expect(nativeCalls, isNot(contains('asr:start')));
      expect(nativeCalls, isNot(contains('sapi:speak')));

      await tester.enterText(
          find.byType(TextField), 'A second fictional question');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'A second fictional question');
      modelReply = 'A second fictional answer.';
      await tester.tap(find.byTooltip('Send'));
      await drain(tester);
      if (safeMode) {
        // Safe Mode revokes this process's Ollama session until restart.
        expect(nativeCalls, contains('engine:blockOllama'));
        expect(payloads, hasLength(1));
        expect(find.text('A second fictional answer.'), findsNothing);
      } else {
        expect(payloads, hasLength(2));
        expect(find.text('A second fictional answer.'), findsOneWidget);
      }
      expect(
          find.textContaining('Speech may still be playing.'), findsOneWidget);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      expect(nativeCalls, isNot(contains('asr:start')));
    });
  }

  for (final (initiallyMuted, stopFails) in [
    (false, false),
    (true, false),
    (true, true)
  ]) {
    conversationTest(
        'leaving low-demand restores regular reply speech (muted: $initiallyMuted, stop fails: $stopFails)',
        (tester) async {
      await chat(tester);
      if (initiallyMuted) {
        await tester.tap(find.byTooltip('Mute Neura'));
        await drain(tester);
      }
      await tester.tap(find.text('How can I support you?'));
      await tester.pumpAndSettle();
      final lowDemand = find.text('Low-demand companion mode');
      await tester.ensureVisible(lowDemand);
      await tester.tap(lowDemand);
      await tester.pump();
      final apply = find.text('Use these conversation controls');
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Unmute Neura'), findsOneWidget);
      expect(asrListening, isFalse);
      if (initiallyMuted) {
        // Optional unmute is temporary and must not change regular chat.
        await tester.tap(find.byTooltip('Unmute Neura'));
        await tester.pump();
        expect(find.byTooltip('Mute Neura'), findsOneWidget);
        await tester.tap(find.byTooltip('Talk freely (hands-free)'));
        await drain(tester);
        await native(tester, 'onFinal', 'Synthetic private question');
        await drain(tester);
        await tester.pump(NeuraTurnPatience.settled);
        await drain(tester);
        expect(payloads, hasLength(1));
        await answer(tester);
        expect(avatar.signals.isTalking, isTrue);
      }
      expect(nativeCalls.where((call) => call == 'asr:start'),
          hasLength(initiallyMuted ? 1 : 0));
      nativeCalls.clear();
      rejectNextStop = stopFails;
      await tester.tap(find.text('Leave low-demand mode'));
      await drain(tester);
      if (initiallyMuted) {
        expect(nativeCalls, contains('sapi:stop'));
        expect(avatar.signals.isTalking, isFalse);
      }
      if (stopFails) {
        expect(find.textContaining('Speech may still be playing.'),
            findsOneWidget);
        // Returning to the regular layout and showing recovery guidance
        // reduces the chat viewport. Read the retained reply in its list.
        await tester.scrollUntilVisible(
          find.text('Synthetic local answer.'),
          160,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.text('Synthetic local answer.'), findsOneWidget);
        expect(tts.stopUnconfirmed.value, isTrue);
      } else {
        expect(find.byTooltip(initiallyMuted ? 'Unmute Neura' : 'Mute Neura'),
            findsOneWidget);
      }
      expect(asrListening, isFalse);
      expect(nativeCalls, isNot(contains('asr:start')));
    });
  }

  conversationTest(
      'reviewed bookmark draft does not request a model or start voice',
      (tester) async {
    final shell = NeuraShellState();
    addTearDown(shell.dispose);
    await tester.pumpWidget(NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                aiService: ai,
                ttsService: tts,
                initialDraft:
                    'Continue the fictional project after choosing a sample.'))));
    await drain(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Continue the fictional project after choosing a sample.');
    expect(payloads, isEmpty);
    expect(warmups, isEmpty);
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(nativeCalls, isNot(contains('sapi:speak')));
  });

  conversationTest(
      'privacy cancels local capture and rejects late phrases without restarting on reveal',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    CompanionPrivacy.hide();
    await drain(tester);
    await native(tester, 'onFinal', 'Neura, open dream room');
    await drain(tester);
    CompanionPrivacy.reveal();
    await drain(tester);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    expect(payloads, isEmpty);
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
  });

  const commitmentCases = [
    <String, String>{
      "code": "en",
      "text": "I'll call my sister tomorrow.",
      "review": "Review",
      "title": "Save this commitment?",
      "save": "Save commitment",
      "decline": "No thanks",
      "body":
          "This saves only the commitment shown above to your local promise list. That list is encrypted on this device. It does not set a reminder or send a message.",
    },
    <String, String>{
      "code": "es",
      "text": "Voy a llamar a mi hermana mañana.",
      "review": "Revisar",
      "title": "¿Guardar este compromiso?",
      "save": "Guardar compromiso",
      "decline": "No, gracias",
      "body":
          "Solo se guarda el compromiso que aparece arriba en tu lista local de compromisos. La lista se guarda cifrada en este dispositivo. No se programa ningún recordatorio ni se envía ningún mensaje.",
    },
    <String, String>{
      "code": "it",
      "text": "Chiamerò mia sorella domani.",
      "review": "Rivedi",
      "title": "Salvare questo impegno?",
      "save": "Salva impegno",
      "decline": "No, grazie",
      "body":
          "Viene salvato solo l’impegno mostrato qui sopra nel tuo elenco locale di impegni. L’elenco è conservato in forma cifrata su questo dispositivo. Non viene impostato alcun promemoria né inviato alcun messaggio.",
    },
    <String, String>{
      "code": "de",
      "text": "Ich werde morgen meine Schwester anrufen.",
      "review": "Prüfen",
      "title": "Diese Zusage speichern?",
      "save": "Zusage speichern",
      "decline": "Nein, danke",
      "body":
          "Nur die oben gezeigte Zusage wird in deiner lokalen Zusagenliste gespeichert. Die Liste wird verschlüsselt auf diesem Gerät gespeichert. Es wird keine Erinnerung eingerichtet und keine Nachricht gesendet.",
    },
    <String, String>{
      "code": "fr",
      "text": "Je vais appeler ma sœur demain.",
      "review": "Vérifier",
      "title": "Enregistrer cet engagement ?",
      "save": "Enregistrer l’engagement",
      "decline": "Non merci",
      "body":
          "Seul l’engagement affiché ci-dessus est enregistré dans ta liste locale d’engagements. La liste est chiffrée sur cet appareil. Aucun rappel n’est programmé et aucun message n’est envoyé.",
    },
  ];
  for (final entry in commitmentCases) {
    for (final save in [false, true]) {
      conversationTest(
          'caught commitment requires exact review (${entry['code']}, save: $save)',
          (tester) async {
        final action = await caughtPromise(tester,
            message: entry['text']!, reviewLabel: entry['review']!);
        action.onPressed();
        await tester.pumpAndSettle();
        expect(find.text(entry['title']!), findsOneWidget);
        expect(NeuraPrefsCache.prefs.containsKey('neura_promises'), isFalse);
        expect(find.text('“${entry['text']}”\n\n${entry['body']}'),
            findsOneWidget);
        await tester.tap(find.text(save ? entry['save']! : entry['decline']!));
        await drain(tester);
        final stored =
            await tester.runAsync(() => PromiseService.instance.all());
        expect(stored!.length, save ? 1 : 0);
        if (save) {
          expect(stored.single.description, entry['text']);
          expect(stored.single.sourceLanguageCode, entry['code']);
          expect(stored.single.dueAt, isNull);
          // Replaying the captured action cannot create a second promise.
          action.onPressed();
          await drain(tester);
          expect(
              (await tester.runAsync(() => PromiseService.instance.all()))!
                  .length,
              1);
        }
      });
    }
  }

  for (final profile in [false, true]) {
    conversationTest('stale commitment action is rejected (profile: $profile)',
        (tester) async {
      final action = await caughtPromise(tester);
      if (profile) {
        await NeuraPrefsCache.prefs.setBool(LocalProfileService.modeKey, true);
      } else {
        SafeBoot.instance.safeMode.value = true;
      }
      action.onPressed();
      await drain(tester);
      expect(find.text('Save this commitment?'), findsNothing);
      expect(NeuraPrefsCache.prefs.containsKey('neura_promises'), isFalse);
    });
  }

  conversationTest(
      'ordinary chat readiness stays silent and requires a separate hands-free gesture',
      (tester) async {
    await chat(tester);
    expect(nativeCalls, isNot(contains('engine:beginOllamaReadiness')));
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline readiness and controls'));
    await tester.pumpAndSettle();
    expect(nativeCalls, isNot(contains('engine:beginOllamaReadiness')));
    await tester.ensureVisible(find.text('Check offline readiness'));
    await tester.tap(find.text('Check offline readiness'));
    await tester.pumpAndSettle();
    expect(
        find.text('Offline prerequisites met at this moment.'), findsOneWidget);
    expect(nativeCalls, contains('engine:beginOllamaReadiness'));
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(nativeCalls, isNot(contains('sapi:speak')));
    expect(payloads, isEmpty);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
  });

  conversationTest(
      'selected face articulates an ordinary chat reply on its route',
      (tester) async {
    orchestrator.dispose();
    wiring.stop();
    final controller = AvatarGlobals.controller;
    controller.setTalking(false);
    controller.setNumberInput('viseme', 0);
    controller.setNumberInput('mouthOpen', 0);
    orchestrator =
        AvatarOrchestrator(controller: controller, bus: NeuraEventBus.I)
          ..start();
    wiring = AvatarVisemeWiring(controller: controller, bus: NeuraEventBus.I)
      ..start();
    try {
      AvatarGlobals.service.resetForTesting();
      await AvatarGlobals.service.selectAvatar(AvatarRegistry.expressiveFaceId);
      await chat(tester);
      expect(find.byType(FlutterMouthAvatarView), findsOneWidget);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      NeuraMotion.instance.start();
      await tester.pump();
      NeuraMouthPose pose() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<NeuraMouthPainter>()
          .single
          .pose;
      await ask(tester);
      // The pending on-device reply says it is working, then gives way.
      expect(find.text(kOfflineThinkingText), findsOneWidget);
      await answer(tester);
      expect(find.text(kOfflineThinkingText), findsNothing);
      expect(find.text('Synthetic local answer.'), findsWidgets);
      expect(pose().viseme, NeuraViseme.MBP);
      expect(pose().open, 0);
      viseme = 3;
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump();
      expect(pose().viseme, NeuraViseme.O);
      expect(pose().open, greaterThan(0));
      speechState = 'completed';
      await tester.pump(const Duration(milliseconds: 40));
      await drain(tester);
      expect(pose(), NeuraMouthPose.rest);
    } finally {
      NeuraMotion.instance.stop();
      AvatarGlobals.service.resetAfterDataWipe();
    }
  });

  conversationTest(
    'microphone, thinking, first answer, speech and rest (native visemes: $_nativeVisemes)',
    (tester) async {
      await chat(tester);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(phases(), ['listen:true']);
      expect(avatar.signals.isListening, isTrue);
      await native(tester, 'onPartial', 'Synthetic private transcript');
      await tester.pump();
      expect(phases(), ['listen:true']);
      await native(tester, 'onFinal', 'Synthetic private question');
      // Patient listening: the turn ends after a short pause, not at once.
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(phases().take(3), ['listen:true', 'listen:false', 'think:true']);
      await answer(tester);
      expect(avatar.signals.isThinking, isFalse);
      expect(avatar.signals.isTalking, isTrue);
      if (_nativeVisemes) {
        expect(
          events.whereType<NeuraVisemeEvent>().last.viseme,
          NeuraViseme.MBP,
        );
        expect(events.whereType<NeuraMouthOpenEvent>().last.open, 0);
        expect(
            avatar.numberInput(AvatarRiveInputs.viseme), NeuraViseme.MBP.index);
        expect(avatar.numberInput(AvatarRiveInputs.mouthOpen), 0);
        viseme = 3;
        await tester.pump(const Duration(milliseconds: 40));
        expect(
          events.whereType<NeuraMouthOpenEvent>().last.open,
          greaterThan(0),
        );
      }
      speechState = 'completed';
      await tester.pump(const Duration(milliseconds: 40));
      await drain(tester);
      expect(
        phases(),
        containsAllInOrder([
          'think:false',
          'talk:true',
          'talk:false',
          'listen:true',
        ]),
      );
      await tester.tap(find.byTooltip('End hands-free conversation'));
      await drain(tester);
      expect(events.whereType<NeuraListeningEvent>().last.isListening, isFalse);
      expect(
        events.whereType<NeuraVisemeEvent>().last.viseme,
        NeuraViseme.rest,
      );
      expect(avatar.signals.isTalking, isFalse);
      expect(avatar.signals.isThinking, isFalse);
      expect(avatar.numberInput(AvatarRiveInputs.mouthOpen), 0);
      // Assert the entire emitted presentation schema, rather than toString():
      // every public value is a bool, bounded number or mouth-shape enum.
      for (final e in events) {
        expect(
          e,
          anyOf(
            isA<NeuraListeningEvent>(),
            isA<NeuraThinkingEvent>(),
            isA<NeuraTalkingEvent>(),
            isA<NeuraMouthOpenEvent>(),
            isA<NeuraVisemeEvent>(),
          ),
        );
      }
      // A spoken turn adds only the per-turn note that the words were heard,
      // never anything in the system prompt.
      expect(
        payloads.single.keys.toSet(),
        {'system', 'messages', 'tools', 'cue'},
      );
      final cue = payloads.single['cue'] as String;
      expect(cue, contains('aloud'));
      expect(payloads.single['system'] as String, isNot(contains(cue)));
      expect(payloads.single['tools'], isNotEmpty);
      expect((payloads.single['messages'] as List).last, {
        'role': 'user',
        'content': 'Synthetic private question',
      });
      await close(tester);
    },
  );

  conversationTest('a configured cloud provider keeps the standard route',
      (tester) async {
    final shell = NeuraShellState();
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
          home: NeuraChatScreen(
            aiService: NeuraAiService.forTesting(
              modelRouter: NeuraSecureModelRouter(),
              configuredReader: () => true,
              ollama: ollama,
            ),
            ttsService: tts,
            localSession: LocalConversationSession(supported: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
        find.byTooltip('Approved cloud / basic local reply'), findsOneWidget);
    expect(find.byTooltip('Offline Ollama'), findsNothing);
  });

  conversationTest('recognizer failure ends hands-free mode until a fresh tap',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await drain(tester);
    expect(asrListening, isTrue);
    await native(tester, 'onPartial', 'Synthetic unfinished phrase');
    await native(tester, 'onError');
    await drain(tester);
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    expect(find.text('Synthetic unfinished phrase'), findsNothing);
    expect(find.text('Local listening stopped. Tap the microphone to resume.'),
        findsOneWidget);
    expect(payloads, isEmpty);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await drain(tester);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(2));
  });

  for (final direct in [false, true]) {
    for (final result in [
      'full transcript',
      'empty transcript',
      'failure',
      'decode failure',
    ]) {
      conversationTest('Sherpa stop after a pause (direct: $direct): $result',
          (tester) async {
        const first = 'Could you check the garden?';
        const full = '$first Then tell me what needs watering.';
        final speech = _FlushTailEngine(
          stopText: result == 'empty transcript' ? '' : full,
          failStop: result == 'failure',
        );
        final adapter = result == 'decode failure'
            ? _DecodeFailureInput(engine: speech)
            : NeuraOnDeviceSpeechInput(engine: speech);
        final router = direct
            ? null
            : NeuraVoiceInputRouter(
                onDevice: () => adapter,
                optedIn: () => true,
              );
        try {
          final NeuraSpeechInput input;
          if (router == null) {
            input = adapter;
          } else {
            input = router;
          }
          await chat(tester, voiceInput: input);
          await tester.tap(find.byTooltip('Talk freely (hands-free)'));
          await drain(tester);
          expect(speech.isListening, isTrue);
          speech.finalPhrase(first);
          await drain(tester);
          expect(payloads, isEmpty);
          await tester.pump(NeuraTurnPatience.settled);
          await drain(tester);
          if (result == 'failure' || result == 'decode failure') {
            expect(adapter.lastFailure,
                result == 'failure' ? 'capture_unconfirmed' : 'decode_failed');
            expect(payloads, isEmpty);
            expect(find.byTooltip('End hands-free conversation'), findsNothing);
            expect(nativeCalls, isNot(contains('asr:start')));
          } else {
            expect(payloads, hasLength(1));
            expect((payloads.single['messages'] as List).last, {
              'role': 'user',
              'content': result == 'full transcript' ? full : first,
            });
          }
          expect(speech.isListening, isFalse);
          expect(speech.starts, 1);
        } finally {
          await close(tester);
          await tester.runAsync(() async {
            if (router != null) {
              await router.dispose();
            } else {
              await adapter.dispose();
            }
            await speech.close();
          });
        }
      });
    }
  }

  conversationTest('direct Sherpa ignores a shutdown tail after privacy revoke',
      (tester) async {
    const first = 'Could you check the garden?';
    final gate = Completer<void>();
    final speech = _FlushTailEngine(
      stopText: '$first Then tell me what needs watering.',
      failStop: false,
      stopGate: gate,
    );
    final adapter = NeuraOnDeviceSpeechInput(engine: speech);
    try {
      await chat(tester, voiceInput: adapter);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      speech.finalPhrase(first);
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(speech.stops, 1);
      expect(payloads, isEmpty);
      CompanionPrivacy.hide();
      await drain(tester);
      CompanionPrivacy.reveal();
      gate.complete();
      await drain(tester);
      expect(payloads, isEmpty);
      expect(speech.starts, 1);
      expect(speech.isListening, isFalse);
      expect(find.byTooltip('End hands-free conversation'), findsNothing);
      expect(nativeCalls, isNot(contains('asr:start')));
    } finally {
      if (!gate.isCompleted) gate.complete();
      CompanionPrivacy.reveal();
      await close(tester);
      await tester.runAsync(() async {
        await adapter.dispose();
        await speech.close();
      });
    }
  });

  for (final direct in [false, true]) {
    conversationTest('SAPI preserves both final phrases (direct: $direct)',
        (tester) async {
      const first = 'Could you check the garden?';
      const second = 'Tell me what needs watering.';
      await chat(tester,
          voiceInput: direct ? NeuraLocalSpeechInput.instance : null);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      await native(tester, 'onFinal', first);
      await tester.pump();
      await native(tester, 'onFinal', second);
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(payloads, hasLength(1));
      expect((payloads.single['messages'] as List).last, {
        'role': 'user',
        'content': '$first $second',
      });
    });
  }

  conversationTest('direct Sherpa ignores a shutdown tail after privacy revoke',
      (tester) async {
    const first = 'Could you check the garden?';
    final gate = Completer<void>();
    final speech = _FlushTailEngine(
      stopText: '$first Then tell me what needs watering.',
      failStop: false,
      stopGate: gate,
    );
    final adapter = NeuraOnDeviceSpeechInput(engine: speech);
    try {
      await chat(tester, voiceInput: adapter);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      speech.finalPhrase(first);
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(speech.stops, 1);
      expect(payloads, isEmpty);
      CompanionPrivacy.hide();
      await drain(tester);
      CompanionPrivacy.reveal();
      gate.complete();
      await drain(tester);
      expect(payloads, isEmpty);
      expect(speech.starts, 1);
      expect(speech.isListening, isFalse);
      expect(find.byTooltip('End hands-free conversation'), findsNothing);
      expect(nativeCalls, isNot(contains('asr:start')));
    } finally {
      if (!gate.isCompleted) gate.complete();
      CompanionPrivacy.reveal();
      await close(tester);
      await tester.runAsync(() async {
        await adapter.dispose();
        await speech.close();
      });
    }
  });

  for (final direct in [false, true]) {
    conversationTest('SAPI preserves both final phrases (direct: $direct)',
        (tester) async {
      const first = 'Could you check the garden?';
      const second = 'Tell me what needs watering.';
      await chat(tester,
          voiceInput: direct ? NeuraLocalSpeechInput.instance : null);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      await native(tester, 'onFinal', first);
      await tester.pump();
      await native(tester, 'onFinal', second);
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(payloads, hasLength(1));
      expect((payloads.single['messages'] as List).last, {
        'role': 'user',
        'content': '$first $second',
      });
    });
  }

  for (final cancelled in [false, true]) {
    conversationTest(
        'Ollama ${cancelled ? 'cancellation' : 'failure'} ends hands-free mode without restarting capture',
        (tester) async {
      await chat(tester);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      await native(tester, 'onFinal', 'Synthetic private question');
      // Patient listening: the turn ends after a short pause, not at once.
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(payloads, hasLength(1));
      if (cancelled) {
        ai.cancelActiveGeneration();
      } else {
        failModel = true;
      }
      await drain(tester);
      expect(find.byTooltip('End hands-free conversation'), findsNothing);
      expect(asrListening, isFalse);
      expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
      expect(nativeCalls, isNot(contains('sapi:speak')));
      expect(avatar.signals.isThinking, isFalse);
      expect(avatar.signals.isListening, isFalse);
      if (!cancelled) {
        expect(
            find.textContaining('Offline reply unavailable.'), findsOneWidget);
      }
    });
  }

  String composerText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  String lastUserText(Map<String, dynamic> payload) =>
      ((payload['messages'] as List).lastWhere((m) => m['role'] == 'user')
          as Map)['content'] as String;

  bool mentionsFailure(Map<String, dynamic> payload) =>
      (payload['messages'] as List).any((m) =>
          (m['content'] as String).contains('Offline reply unavailable'));

  conversationTest(
      'a failed offline reply can be tried again and is never sent to the model',
      (tester) async {
    await chat(tester);
    failModel = true;
    await ask(tester);
    await drain(tester);
    expect(find.textContaining('Offline reply unavailable.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    // A typed draft is never overwritten: the button waits for an empty box.
    TextButton retryButton() => tester.widget<TextButton>(find.ancestor(
        of: find.text('Try again'), matching: find.byType(TextButton)));
    await tester.enterText(find.byType(TextField), 'Unsent synthetic draft');
    await tester.pump();
    expect(retryButton().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(retryButton().onPressed, isNotNull);

    failModel = false;
    modelReply = 'Synthetic local answer.';
    await tester.tap(find.text('Try again'));
    await tester.pump(const Duration(milliseconds: 120));
    await drain(tester);
    expect(payloads, hasLength(2));
    final messages = payloads.last['messages'] as List;
    expect(messages.where((m) => m['content'] == 'Synthetic private question'),
        hasLength(1));
    expect(mentionsFailure(payloads.last), isFalse);
    expect(find.textContaining('Offline reply unavailable.'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Synthetic local answer.'), findsWidgets);
  });

  for (final (name, change, expected) in [
    (
      'Ollama is closed',
      {'daemon': 2, 'daemonVersion': 0, 'model': 0},
      "Ollama isn't running."
    ),
    ('the model is missing', {'model': 2}, "isn't installed in Ollama."),
    (
      'memory is low',
      {'memory': 2, 'availableMiB': 1024},
      'may be low on memory.'
    ),
    (
      'memory is unknown',
      {'memory': 0, 'totalMiB': 0, 'availableMiB': 0},
      "couldn't check this PC's memory."
    ),
    (
      'the version is unconfirmed',
      {'daemonVersion': 2, 'model': 0},
      "couldn't confirm that this version"
    ),
    ('everything looks fine', <String, int>{}, 'this reply did not finish.'),
  ]) {
    conversationTest('a failed offline reply says when $name', (tester) async {
      await chat(tester);
      failModel = true;
      readinessChange = change;
      await ask(tester);
      await drain(tester);
      expect(find.textContaining(expected), findsOneWidget);
      expect(find.textContaining('No cloud request was made.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  }

  conversationTest('a failure check that never answers does not block retry',
      (tester) async {
    await chat(tester);
    failModel = true;
    readinessGate = Completer<void>();
    await ask(tester);
    await drain(tester);
    final retry = find.ancestor(
        of: find.text('Try again'), matching: find.byType(TextButton));
    expect(tester.widget<TextButton>(retry).onPressed, isNull);
    await tester.pump(const Duration(seconds: 6));
    await drain(tester);
    expect(tester.widget<TextButton>(retry).onPressed, isNotNull);
    expect(find.textContaining('Check that Ollama is open'), findsOneWidget);
    readinessGate!.complete();
    await drain(tester);
  });

  conversationTest('a failure notice left in chat is not history for the model',
      (tester) async {
    await chat(tester);
    failModel = true;
    await ask(tester);
    await drain(tester);
    expect(find.textContaining('Offline reply unavailable.'), findsOneWidget);

    failModel = false;
    modelReply = 'Synthetic local answer.';
    await tester.enterText(find.byType(TextField), 'Second synthetic question');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump(const Duration(milliseconds: 120));
    await drain(tester);
    expect(payloads, hasLength(2));
    expect(mentionsFailure(payloads.last), isFalse);
    // An earlier failure cannot be retried after a later turn.
    expect(find.text('Try again'), findsNothing);
    // The notice stays visible for the user.
    expect(find.textContaining('Offline reply unavailable.'), findsOneWidget);
  });

  for (final keyboard in [false, true]) {
    conversationTest(
        'explicit composer send waits for microphone closure (keyboard: $keyboard)',
        (tester) async {
      await chat(tester);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await drain(tester);
      expect(asrListening, isTrue);
      asrStop = Completer<void>();
      await tester.enterText(
          find.byType(TextField), 'Fictional edited message');
      if (keyboard) {
        await tester.testTextInput.receiveAction(TextInputAction.send);
      } else {
        await tester.tap(find.byTooltip('Send'));
      }
      await tester.pump();
      expect(payloads, isEmpty);
      asrStop!.complete();
      await drain(tester);
      expect(asrListening, isFalse);
      expect(payloads, hasLength(1));
    });
  }

  Future<void> talkShortcut(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  // PR #312 differential probes: run unchanged at both pinned revisions.
  conversationTest(
      'PR312 shortcut pending capture stop cannot survive Safe Mode',
      (tester) async {
    await chat(tester);
    await talkShortcut(tester);
    await drain(tester);
    expect(asrListening, isTrue);
    final starts = nativeCalls.where((c) => c == 'asr:start').length;
    final stops = nativeCalls.where((c) => c == 'asr:stop').length;
    asrStop = Completer<void>();
    await talkShortcut(tester);
    await tester.pump();
    expect(
        nativeCalls.where((c) => c == 'asr:stop').length, greaterThan(stops));
    expect(asrStop!.isCompleted, isFalse);
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    await talkShortcut(tester);
    await tester.pump();
    asrStop!.complete();
    await drain(tester);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(starts));
    expect(payloads, isEmpty);
    SafeBoot.instance.safeMode.value = false;
    await drain(tester);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(starts));
  });

  conversationTest(
      'PR312 separate shortcut presses during capture stop do not restart',
      (tester) async {
    await chat(tester);
    await talkShortcut(tester);
    await drain(tester);
    expect(asrListening, isTrue);
    final starts = nativeCalls.where((c) => c == 'asr:start').length;
    final stops = nativeCalls.where((c) => c == 'asr:stop').length;
    asrStop = Completer<void>();
    await talkShortcut(tester);
    await tester.pump();
    expect(
        nativeCalls.where((c) => c == 'asr:stop').length, greaterThan(stops));
    // Separate key down/up events, not OS-generated key repeats.
    await talkShortcut(tester);
    await tester.pump();
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(starts));
    asrStop!.complete();
    await drain(tester);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(starts));
    expect(payloads, isEmpty);
  });

  conversationTest(
      'PR312 pending capture stop after disposal cannot restart capture',
      (tester) async {
    await chat(tester);
    await talkShortcut(tester);
    await drain(tester);
    expect(asrListening, isTrue);
    final starts = nativeCalls.where((c) => c == 'asr:start').length;
    final stops = nativeCalls.where((c) => c == 'asr:stop').length;
    asrStop = Completer<void>();
    await talkShortcut(tester);
    await tester.pump();
    expect(
        nativeCalls.where((c) => c == 'asr:stop').length, greaterThan(stops));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    asrStop!.complete();
    await drain(tester);
    expect(asrListening, isFalse);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(starts));
    expect(payloads, isEmpty);
    expect(tester.takeException(), isNull);
  });

  conversationTest('Ctrl+Shift+Space starts talking like the microphone',
      (tester) async {
    await chat(tester);
    expect(asrListening, isFalse);
    await talkShortcut(tester);
    await drain(tester);
    expect(asrListening, isTrue);
    expect(find.byTooltip('Done — send it'), findsOneWidget);
  });

  conversationTest('holding Ctrl+Shift+Space does not stop the recording',
      (tester) async {
    await chat(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await drain(tester);
    expect(asrListening, isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await drain(tester);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await drain(tester);
    expect(asrListening, isTrue);
    expect(payloads, isEmpty);
  });

  conversationTest('Ctrl+Shift+Space keeps the microphone off in Safe Mode',
      (tester) async {
    await chat(tester);
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    await talkShortcut(tester);
    await drain(tester);
    expect(asrListening, isFalse);
  });

  conversationTest('Enter sends and Shift+Enter keeps writing', (tester) async {
    await chat(tester);
    await tester.enterText(find.byType(TextField), 'Synthetic first line');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await drain(tester);
    // The newline itself comes from the platform text input, which widget
    // tests do not run; Shift+Enter must not send or consume the draft.
    expect(payloads, isEmpty);
    expect(composerText(tester), 'Synthetic first line');
    await tester.enterText(
        find.byType(TextField), 'Synthetic first line\nsecond line');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await drain(tester);
    expect(payloads, hasLength(1));
    expect(lastUserText(payloads.single), 'Synthetic first line\nsecond line');
    expect(composerText(tester), isEmpty);
  });

  conversationTest('repeated Enter and Send during a reply send one turn',
      (tester) async {
    await chat(tester);
    await ask(tester);
    await tester.enterText(find.byType(TextField), 'Synthetic interruption');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.tap(find.byTooltip('Interrupt and send'));
    await drain(tester);
    expect(payloads.where((p) => lastUserText(p) == 'Synthetic interruption'),
        hasLength(1));
    expect(find.text('Synthetic interruption'), findsOneWidget);
  });

  conversationTest(
    'a written reply finishes in silence after a click on another window',
    (tester) async {
      await chat(tester);
      await ask(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await drain(tester);
      expect(nativeCalls, isNot(contains('engine:cancelOllama')));
      modelReply = 'Synthetic patient answer.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      expect(find.text('Synthetic patient answer.'), findsOneWidget);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drain(tester);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      expect(nativeCalls, isNot(contains('asr:start')));
      expect(payloads, hasLength(1));
      await close(tester);
    },
  );

  conversationTest(
    'back before the reply is ready, it is spoken as usual',
    (tester) async {
      await chat(tester);
      await ask(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await drain(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drain(tester);
      events.clear();
      modelReply = 'Synthetic local answer.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      expect(nativeCalls, contains('sapi:speak'));
      await close(tester);
    },
  );

  conversationTest(
    'clicking away ends hands-free listening but not the reply',
    (tester) async {
      await chat(tester);
      await tester.tap(find.byTooltip('Talk freely (hands-free)'));
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      await native(tester, 'onFinal', 'Synthetic spoken question.');
      await drain(tester);
      await tester.pump(NeuraTurnPatience.settled);
      await drain(tester);
      expect(payloads, hasLength(1));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      modelReply = 'Synthetic patient answer.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drain(tester);
      expect(find.text('Synthetic patient answer.'), findsOneWidget);
      expect(find.byTooltip('End hands-free conversation'), findsNothing);
      expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
      expect(nativeCalls, isNot(contains('sapi:speak')));
      await close(tester);
    },
  );

  conversationTest(
    '322 focus loss while speech stop is pending preserves only text',
    (tester) async {
      await chat(tester);
      await ask(tester);
      speechStop = Completer<void>();
      asrStop = Completer<void>();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      modelReply = 'Synthetic focus answer.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      expect(find.text('Synthetic focus answer.'), findsOneWidget);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      expect(payloads, hasLength(1));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      speechStop!.complete();
      asrStop!.complete();
      await drain(tester);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      expect(nativeCalls, isNot(contains('asr:start')));
      await close(tester);
    },
  );

  conversationTest(
    '322 privacy revoke while inactive discards pending answer',
    (tester) async {
      await chat(tester);
      await ask(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      CompanionPrivacy.hide();
      modelReply = 'Synthetic stale private answer.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      CompanionPrivacy.reveal();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drain(tester);
      expect(find.text('Synthetic stale private answer.'), findsNothing);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      await close(tester);
    },
  );

  conversationTest(
    '322 profile boundary changes while inactive discard reply',
    (tester) async {
      await chat(tester);
      await ask(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      // Synthetic preference boundary, not a real profile activation.
      final prefs = NeuraPrefsCache.prefs;
      final previous = prefs.getBool(LocalProfileService.modeKey);
      try {
        await prefs.setBool(LocalProfileService.modeKey, true);
        modelReply = 'Synthetic previous profile answer.';
        await tester.pump(const Duration(milliseconds: 120));
        await drain(tester);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await drain(tester);
        expect(find.text('Synthetic previous profile answer.'), findsNothing);
        expect(nativeCalls, isNot(contains('sapi:speak')));
        await close(tester);
      } finally {
        if (previous == null) {
          await prefs.remove(LocalProfileService.modeKey);
        } else {
          await prefs.setBool(LocalProfileService.modeKey, previous);
        }
      }
    },
  );

  conversationTest(
    '322 streamed speech interrupted by inactive stays text only',
    (tester) async {
      await tts.setReplySpeechMode(NeuraReplySpeechMode.streamed);
      await chat(tester);
      await ask(tester);
      modelPartial322 =
          'This is a fictional first sentence. Another fictional sentence. ';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      final spoken = nativeCalls.where((c) => c == 'sapi:speak').length;
      expect(spoken, greaterThan(0),
          reason: 'Prove speech actually started before focus loss');
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await drain(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      modelReply = '${modelPartial322!}The final fictional sentence.';
      await tester.pump(const Duration(milliseconds: 120));
      await drain(tester);
      expect(find.text(modelReply!), findsOneWidget);
      expect(nativeCalls.where((c) => c == 'sapi:speak'), hasLength(spoken));
      expect(nativeCalls, isNot(contains('asr:start')));
      await close(tester);
    },
  );

  conversationTest(
    'minimizing clears thinking before native speech stop acknowledges',
    (tester) async {
      await chat(tester);
      await ask(tester);
      asrStop = Completer<void>();
      speechStop = Completer<void>();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(phases().last, 'think:false');
      modelReply = 'Synthetic stale answer';
      await drain(tester);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(phases().last, 'think:false');
      asrStop!.complete();
      speechStop!.complete();
      await drain(tester);
      expect(find.text('Synthetic stale answer'), findsNothing);
      await close(tester);
    },
  );

  conversationTest(
    'Safe Mode exit and rebuild do not revive a cancelled generation',
    (tester) async {
      await chat(tester);
      await ask(tester);
      speechStop = Completer<void>();
      SafeBoot.instance.safeMode.value = true;
      expect(phases().last, 'think:false');
      SafeBoot.instance.safeMode.value = false;
      await tester.tap(find.byTooltip('Conversation mode: Balanced'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quiet'));
      await tester.pump();
      expect(phases().last, 'think:false');
      modelReply = 'Synthetic stale answer';
      speechStop!.complete();
      await drain(tester);
      expect(find.text('Synthetic stale answer'), findsNothing);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      await close(tester);
    },
  );

  conversationTest(
    'interruption revokes the turn before native speech stop acknowledges',
    (tester) async {
      await chat(tester);
      await ask(tester);
      speechStop = Completer<void>();
      await tester.tap(find.byTooltip('Stop offline reply'));
      await tester.pump();
      expect(phases().last, 'think:false');
      expect(find.text(kOfflineThinkingText), findsNothing);
      modelReply = 'Synthetic stale answer';
      await drain(tester);
      expect(nativeCalls, isNot(contains('sapi:speak')));
      speechStop!.complete();
      await drain(tester);
      await close(tester);
    },
  );

  conversationTest(
    'late native viseme after background and foreground cannot reopen the mouth',
    (tester) async {
      await chat(tester);
      await ask(tester);
      await answer(tester);
      oldSpeechPoll = Completer<Object?>();
      await tester.pump(const Duration(milliseconds: 40));
      final oldId = speechId;
      speechStop = Completer<void>();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      final count = events.length;
      oldSpeechPoll!.complete({'id': oldId, 'state': 'speaking', 'viseme': 3});
      await tester.pump();
      expect(events.length, count);
      speechStop!.complete();
      oldSpeechPoll = null;
      await drain(tester);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drain(tester);
      expect(
        events.whereType<NeuraVisemeEvent>().last.viseme,
        NeuraViseme.rest,
      );
      expect(phases().last, 'talk:false');
      await close(tester);
    },
  );
  conversationTest('model cancellation clears thinking without speaking',
      (tester) async {
    await chat(tester);
    await ask(tester);
    ai.cancelActiveGeneration();
    await drain(tester);
    expect(events.whereType<NeuraThinkingEvent>().last.isThinking, isFalse);
    expect(
        events.whereType<NeuraTalkingEvent>().any((e) => e.isTalking), isFalse);
    expect(nativeCalls, contains('engine:cancelOllama'));
  });

  conversationTest(
      'opening starts one silent warm-up with the reply prompt; typing adds none',
      (tester) async {
    await chat(tester);
    // The warm-up builds the room prompt first; give it bounded time.
    for (var i = 0; i < 20 && warmups.isEmpty; i++) {
      await drain(tester);
    }
    expect(warmups, hasLength(1));
    expect(nativeCalls, isNot(contains('asr:start')));
    await tester.enterText(find.byType(TextField), 'Synth');
    await drain(tester);
    expect(warmups, hasLength(1));
    expect(payloads, isEmpty);
    await ask(tester);
    // More typing in the same room does not repeat the warm-up.
    expect(warmups, hasLength(1));
    expect(warmups.single.containsKey('messages'), isFalse);
    expect(warmups.single['system'], payloads.single['system']);
    expect(warmups.single['tools'], payloads.single['tools']);
    // Replies shown before they are spoken keep the full token budget.
    expect(payloads.single.containsKey('max_tokens'), isFalse);
  });

  conversationTest(
      'coming back to the window warms again only when the person types',
      (tester) async {
    await chat(tester);
    for (var i = 0; i < 20 && warmups.isEmpty; i++) {
      await drain(tester);
    }
    expect(warmups, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await drain(tester);
    expect(warmups, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await drain(tester);
    await drain(tester);
    expect(warmups, hasLength(1));
    await tester.enterText(find.byType(TextField), 'Synth');
    for (var i = 0; i < 20 && warmups.length < 2; i++) {
      await drain(tester);
    }
    expect(warmups, hasLength(2));
    expect(payloads, isEmpty);
    expect(nativeCalls, isNot(contains('asr:start')));
  });

  conversationTest('leaving chat stops its warm-up', (tester) async {
    holdWarmup = true;
    modelReply = null;
    await chat(tester);
    for (var i = 0; i < 20 && warmups.isEmpty; i++) {
      await drain(tester);
    }
    expect(warmups, hasLength(1));
    expect(nativeCalls, isNot(contains('engine:cancelOllama')));
    await tester.pumpWidget(const SizedBox());
    await drain(tester);
    expect(nativeCalls, contains('engine:cancelOllama'));
    expect(warmups, hasLength(1));
  });

  conversationTest(
      'microphone background and recovery discard late transcripts',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(events.whereType<NeuraListeningEvent>().last.isListening, isTrue);
    asrStop = Completer<void>();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(events.whereType<NeuraListeningEvent>().last.isListening, isFalse);
    await native(tester, 'onFinal', 'Synthetic stale transcript');
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(payloads, isEmpty);
    asrStop!.complete();
    await drain(tester);
    expect(find.text('Synthetic stale transcript'), findsNothing);
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(1));
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(nativeCalls.where((c) => c == 'asr:start'), hasLength(2));
  });

  conversationTest(
      'Rust adapter text-only grant emits thinking and never starts voice or Ollama',
      (tester) async {
    await chat(tester, rustSession: true);
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline text chat (preview)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start offline chat'));
    await tester.pumpAndSettle();
    events.clear();
    await tester.enterText(find.byType(TextField), 'Synthetic Rust question');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(events.whereType<NeuraThinkingEvent>().last.isThinking, isTrue);
    rustSnapshot = {'state': 'idle', 'text': 'Synthetic Rust answer'};
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Synthetic Rust answer'), findsOneWidget);
    expect(events.whereType<NeuraThinkingEvent>().last.isThinking, isFalse);
    expect(nativeCalls, contains('rust:send'));
    expect(nativeCalls, isNot(contains('sapi:speak')));
    expect(nativeCalls, isNot(contains('asr:start')));
    expect(payloads, isEmpty);
  });
  conversationTest(
      'approval dialogs retain the turn while opaque route coverage cancels it',
      (tester) async {
    await chat(tester);
    await ask(tester);
    final context = tester.element(find.byType(NeuraChatScreen));
    final dialog = showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('Synthetic approval')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(avatar.signals.isThinking, isTrue);
    expect(nativeCalls, isNot(contains('engine:cancelOllama')));
    Navigator.of(tester.element(find.text('Synthetic approval'))).pop();
    await dialog;
    await tester.pump();
    final covering = Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) =>
            const Scaffold(body: Text('Synthetic covering route'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await drain(tester);
    expect(avatar.signals.isThinking, isFalse);
    expect(nativeCalls, contains('engine:cancelOllama'));
    modelReply = 'Synthetic covered stale answer';
    Navigator.of(tester.element(find.text('Synthetic covering route'))).pop();
    await covering;
    await drain(tester);
    expect(find.text('Synthetic covered stale answer'), findsNothing);
    expect(avatar.signals.isThinking, isFalse);
    expect(avatar.signals.isListening, isFalse);
  });

  conversationTest(
      'covering chat clears its continuity before a fresh avatar turn',
      (tester) async {
    await chat(tester);
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conversation thread'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Current topic or goal'),
      'Synthetic private continuity marker',
    );
    await tester.tap(find.text('Apply for this session'));
    await tester.pumpAndSettle();
    expect(find.text('Temporary conversation thread on'), findsOneWidget);
    await ask(tester);
    expect(jsonEncode(payloads.single),
        contains('Synthetic private continuity marker'));

    final navigator =
        Navigator.of(tester.element(find.byType(NeuraChatScreen)));
    final covering = navigator.push<void>(MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('Continuity route'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await drain(tester);
    expect(avatar.signals.isThinking, isFalse);
    expect(nativeCalls, contains('engine:cancelOllama'));
    navigator.pop();
    await covering;
    await drain(tester);
    expect(find.text('Temporary conversation thread on'), findsNothing);

    payloads.clear();
    events.clear();
    await ask(tester);
    expect(jsonEncode(payloads.single),
        isNot(contains('Synthetic private continuity marker')));
  });

  conversationTest('saved chats are shown but never sent to the model',
      (tester) async {
    final history = _FakeChatHistory(enabled: true, saved: [
      NeuraSavedChatTurn(
          isUser: true,
          text: 'Synthetic saved question',
          at: DateTime.utc(2026, 12, 1)),
      NeuraSavedChatTurn(
          isUser: false,
          text: 'Synthetic saved answer',
          at: DateTime.utc(2026, 12, 1)),
    ]);
    await chat(tester, history: history);
    expect(find.text('Saved earlier on this PC'), findsOneWidget);
    expect(find.text('Synthetic saved question'), findsOneWidget);
    expect(find.text('Synthetic saved answer'), findsOneWidget);
    await ask(tester);
    expect(jsonEncode(payloads.single), isNot(contains('Synthetic saved')));
  });

  conversationTest('a finished exchange is saved only when saving is on',
      (tester) async {
    final off = _FakeChatHistory();
    await chat(tester, history: off);
    await ask(tester);
    await answer(tester);
    expect(off.exchanges, isEmpty);
  });

  conversationTest('with saving on, a finished exchange is saved',
      (tester) async {
    final on = _FakeChatHistory(enabled: true);
    await chat(tester, history: on);
    await ask(tester);
    await answer(tester);
    expect(on.exchanges, [
      ('Synthetic private question', 'Synthetic local answer.'),
    ]);
  });
}

class _FakeChatHistory implements NeuraChatHistory {
  _FakeChatHistory({this.enabled = false, this.saved = const []});

  @override
  bool enabled;
  final List<NeuraSavedChatTurn> saved;
  final exchanges = <(String, String)>[];

  @override
  set clock(DateTime Function() now) {}

  @override
  Future<List<NeuraSavedChatTurn>> load() async => enabled ? saved : const [];

  @override
  Future<void> saveExchange(String userText, String reply) async {
    if (enabled) exchanges.add((userText, reply));
  }

  @override
  Future<void> setEnabled(bool on) async => enabled = on;

  @override
  Future<void> deleteAll() async {}

  @override
  Future<void> resetAfterDataWipe() async {}

  @override
  void resumeAfterDataWipe() {}
}

// Isolates chat failure handling without a native decoder or status event.
class _DecodeFailureInput extends NeuraOnDeviceSpeechInput {
  _DecodeFailureInput({required NeuraSpeechEngine engine})
      : super(engine: engine);

  bool _decodeFailed = false;

  @override
  String? get lastFailure =>
      _decodeFailed ? 'decode_failed' : super.lastFailure;

  @override
  Future<String> stopRecording() async {
    if ((await super.stopRecording()).isNotEmpty) _decodeFailed = true;
    return '';
  }
}

// Isolates chat failure handling without a native decoder or status event.
class _FlushTailEngine implements NeuraSpeechEngine {
  _FlushTailEngine({
    required this.stopText,
    required this.failStop,
    this.stopGate,
  });

  final String stopText;
  final bool failStop;
  final Completer<void>? stopGate;
  int starts = 0;
  int stops = 0;
  final _segments = StreamController<NeuraSpeechSegment>.broadcast();

  @override
  String get id => 'synthetic-sherpa';

  @override
  NeuraSpeechEngineCapabilities get capabilities =>
      const NeuraSpeechEngineCapabilities(
        onDevice: true,
        supportsPartialResults: false,
        supportsConfidence: false,
        supportedPlatforms: {'windows'},
      );

  @override
  Stream<NeuraSpeechSegment> get segments => _segments.stream;

  @override
  bool isListening = false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> start() async {
    starts++;
    isListening = true;
    return true;
  }

  void finalPhrase(String text) {
    _segments.add(NeuraSpeechSegment(
      engineId: id,
      text: text,
      isFinal: true,
      observedAtUtc: DateTime.utc(2026),
    ));
  }

  @override
  Future<String> stop() async {
    if (!isListening) return '';
    stops++;
    isListening = false;
    final gate = stopGate;
    if (gate != null) await gate.future;
    if (failStop) throw StateError('Synthetic stop failure');
    return stopText;
  }

  Future<void> close() async => _segments.close();
}
