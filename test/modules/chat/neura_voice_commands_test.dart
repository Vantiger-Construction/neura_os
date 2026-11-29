import 'dart:async';

import 'package:cross_file/cross_file.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neuro_companion/modules/chat/neura_chat_screen.dart';
import 'package:neuro_companion/encrypted_memory/companion_memory_service.dart';
import '../../helpers/companion_memory_fixture.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/modules/mood/mood_checkin_screen.dart';
import 'package:neuro_companion/modules/review/weekly_review_screen.dart';
import 'package:neuro_companion/modules/review/weekly_review_store.dart';
import 'package:neuro_companion/modules/support/guided_support_screen.dart';
import 'package:neuro_companion/modules/support/guided_support_store.dart';
import 'package:neuro_companion/neura_shell/models/neura_room.dart';
import 'package:neuro_companion/neura_shell/neura_shell_state.dart';
import 'package:neuro_companion/notifications/neura_notifications_prefs.dart';
import 'package:neuro_companion/notifications/notifications_settings_screen.dart';
import 'package:neuro_companion/persona/services/agent_selection_service.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_language_prefs.dart';
import 'package:neuro_companion/services/neura_quick_notes.dart';
import 'package:neuro_companion/screens/neura_voice_settings_screen.dart';
import 'package:neuro_companion/services/neura_speech_to_text_service.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/services/wake_word_prefs.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/src/modules/focus/focus_controller.dart';
import 'package:neuro_companion/src/modules/focus/focus_office_screen.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neura/speech_recognition');
  const codec = StandardMethodCodec();
  final calls = <String>[];
  Completer<void>? stopGate;
  late NeuraShellState shell;

  Future<void> native(String method, [String? text]) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(MethodCall(method, text)),
      (_) {},
    );
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    FilePickerPlatform.instance = _ContextFilePicker();
  });

  setUp(() async {
    calls.clear();
    stopGate = null;
    NeuraNoteSession.instance.discard();
    NeuraLanguagePrefs.instance.resetAfterDataWipe();
    SafeBoot.instance.safeMode.value = false;
    WakeWordPrefsController.instance.enabled.value = false;
    await NeuraPrefsCache.prefs.clear();
    await NeuraTtsService.instance.setReplySpeechMode(NeuraReplySpeechMode.off);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      if (call.method == 'getVoices') {
        return [
          {
            'name': 'Synthetic offline',
            'locale': 'en-US',
            'network_required': '0'
          }
        ];
      }
      return 1;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      if (call.method == 'stop') {
        final gate = stopGate;
        if (gate != null) await gate.future;
        await native('onStopped');
      }
      return null;
    });
  });

  tearDown(() async {
    NeuraNoteSession.instance.discard();
    if (stopGate != null && !stopGate!.isCompleted) stopGate!.complete();
    await NeuraSpeechToTextService.instance.stopRecording();
    SafeBoot.instance.safeMode.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), null);
  });

  Future<void> pumpChat(WidgetTester tester,
      {NeuraRoom? room, CompanionMemoryService? memory}) async {
    shell = NeuraShellState();
    addTearDown(shell.dispose);
    if (room != null) await shell.setRoom(room);
    await tester.pumpWidget(NeuraShellScope(
      notifier: shell,
      // Keep command routing covered for the legacy adapter as well. The
      // default local recognizer is exercised by conversation integration.
      child: MaterialApp(
          home: NeuraChatScreen(
              memoryService: memory,
              speechInput: NeuraSpeechToTextService.instance)),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> startListening(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Talk freely (hands-free)'));
    // Subscription cancellation can complete outside the widget test clock.
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(NeuraSpeechToTextService.instance.isListening, isTrue,
        reason: 'Native calls: $calls');
  }

  Future<void> say(WidgetTester tester, String phrase) async {
    await startListening(tester);
    await native('onFinal', phrase);
    await tester.pumpAndSettle();
  }

  testWidgets('en: navigation waits for stop and returns mic-off',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, open dream room");
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, open dream room"), findsNothing);
    await say(tester, "Neura, open voice settings");
    expect(find.byType(NeuraVoiceSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(NeuraVoiceSettingsScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop', 'start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('en: a partial mode command cannot act', (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await native('onPartial', "Neura, coach mode");
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    await native('onFinal', "Neura, coach mode");
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text("Neura, coach mode"), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('en: Safe Mode cancels a pending translated command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, open dream room");
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, open dream room"), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('en: unmute never overrides saved Off', (tester) async {
    await pumpChat(tester);
    await say(tester, "Neura, unmute replies");
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets(
      'en: voice help uses the request language without changing recognition',
      (tester) async {
    await pumpChat(tester);
    final before = NeuraLanguagePrefs.instance.listeningLanguage;
    await say(tester, "Neura, voice help");
    expect(find.text("Voice commands"), findsOneWidget);
    expect(NeuraLanguagePrefs.instance.listeningLanguage, before);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets(
      'en: immediate Stop revokes the chat session before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, stop speaking");
    await tester.pump();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await native('onFinal', "Neura, open dream room");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'en: stop control 0 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.en);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.en);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, stop listening");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, open dream room");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'en: stop control 1 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.en);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.en);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, stop speaking");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, open dream room");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'en: stop control 2 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.en);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.en);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, mute replies");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, open dream room");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('es: navigation waits for stop and returns mic-off',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, abre el atrio de los sueños");
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, abre el atrio de los sueños"), findsNothing);
    await say(tester, "Neura, abre los ajustes de voz");
    expect(find.byType(NeuraVoiceSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(NeuraVoiceSettingsScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop', 'start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('es: a partial mode command cannot act', (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await native('onPartial', "Neura, modo guía");
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    await native('onFinal', "Neura, modo guía");
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text("Neura, modo guía"), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('es: Safe Mode cancels a pending translated command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, abre el atrio de los sueños");
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, abre el atrio de los sueños"), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('es: unmute never overrides saved Off', (tester) async {
    await pumpChat(tester);
    await say(tester, "Neura, activa el sonido de las respuestas");
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets(
      'es: voice help uses the request language without changing recognition',
      (tester) async {
    await pumpChat(tester);
    final before = NeuraLanguagePrefs.instance.listeningLanguage;
    await say(tester, "Neura, ayuda");
    expect(find.text("Comandos de voz"), findsOneWidget);
    expect(NeuraLanguagePrefs.instance.listeningLanguage, before);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets(
      'es: immediate Stop revokes the chat session before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, deja de hablar");
    await tester.pump();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await native('onFinal', "Neura, abre el atrio de los sueños");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'es: stop control 0 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.es);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.es);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, deja de escuchar");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, abre el atrio de los sueños");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'es: stop control 1 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.es);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.es);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, deja de hablar");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, abre el atrio de los sueños");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'es: stop control 2 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.es);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.es);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, silencia las respuestas");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, abre el atrio de los sueños");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('it: navigation waits for stop and returns mic-off',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, apri l’atrio dei sogni"), findsNothing);
    await say(tester, "Neura, apri le impostazioni vocali");
    expect(find.byType(NeuraVoiceSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(NeuraVoiceSettingsScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop', 'start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('it: a partial mode command cannot act', (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await native('onPartial', "Neura, modalità guida");
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    await native('onFinal', "Neura, modalità guida");
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text("Neura, modalità guida"), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('it: Safe Mode cancels a pending translated command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, apri l’atrio dei sogni"), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('it: unmute never overrides saved Off', (tester) async {
    await pumpChat(tester);
    await say(tester, "Neura, riattiva l’audio delle risposte");
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets(
      'it: voice help uses the request language without changing recognition',
      (tester) async {
    await pumpChat(tester);
    final before = NeuraLanguagePrefs.instance.listeningLanguage;
    await say(tester, "Neura, aiuto");
    expect(find.text("Comandi vocali"), findsOneWidget);
    expect(NeuraLanguagePrefs.instance.listeningLanguage, before);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets(
      'it: immediate Stop revokes the chat session before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, smetti di parlare");
    await tester.pump();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'it: stop control 0 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.it);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.it);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, smetti di ascoltare");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'it: stop control 1 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.it);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.it);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, smetti di parlare");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'it: stop control 2 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.it);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.it);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, silenzia le risposte");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, apri l’atrio dei sogni");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('de: navigation waits for stop and returns mic-off',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, öffne das atrium der träume");
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, öffne das atrium der träume"), findsNothing);
    await say(tester, "Neura, öffne die spracheinstellungen");
    expect(find.byType(NeuraVoiceSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(NeuraVoiceSettingsScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop', 'start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('de: a partial mode command cannot act', (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await native('onPartial', "Neura, coach-modus");
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    await native('onFinal', "Neura, coach-modus");
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text("Neura, coach-modus"), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('de: Safe Mode cancels a pending translated command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, öffne das atrium der träume");
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, öffne das atrium der träume"), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('de: unmute never overrides saved Off', (tester) async {
    await pumpChat(tester);
    await say(tester, "Neura, schalte die antworten wieder ein");
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets(
      'de: voice help uses the request language without changing recognition',
      (tester) async {
    await pumpChat(tester);
    final before = NeuraLanguagePrefs.instance.listeningLanguage;
    await say(tester, "Neura, hilfe");
    expect(find.text("Sprachbefehle"), findsOneWidget);
    expect(NeuraLanguagePrefs.instance.listeningLanguage, before);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets(
      'de: immediate Stop revokes the chat session before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, hör auf zu reden");
    await tester.pump();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await native('onFinal', "Neura, öffne das atrium der träume");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'de: stop control 0 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.de);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.de);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, hör auf zuzuhören");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, öffne das atrium der träume");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'de: stop control 1 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.de);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.de);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, hör auf zu reden");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, öffne das atrium der träume");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'de: stop control 2 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.de);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.de);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, schalte die antworten stumm");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, öffne das atrium der träume");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('fr: navigation waits for stop and returns mic-off',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, ouvre l’atrium des rêves"), findsNothing);
    await say(tester, "Neura, ouvre les réglages de la voix");
    expect(find.byType(NeuraVoiceSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(NeuraVoiceSettingsScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop', 'start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('fr: a partial mode command cannot act', (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await native('onPartial', "Neura, mode conseil");
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    await native('onFinal', "Neura, mode conseil");
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text("Neura, mode conseil"), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('fr: Safe Mode cancels a pending translated command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(find.text("Neura, ouvre l’atrium des rêves"), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('fr: unmute never overrides saved Off', (tester) async {
    await pumpChat(tester);
    await say(tester, "Neura, rétablis le son des réponses");
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets(
      'fr: voice help uses the request language without changing recognition',
      (tester) async {
    await pumpChat(tester);
    final before = NeuraLanguagePrefs.instance.listeningLanguage;
    await say(tester, "Neura, aide");
    expect(find.text("Commandes vocales"), findsOneWidget);
    expect(NeuraLanguagePrefs.instance.listeningLanguage, before);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets(
      'fr: immediate Stop revokes the chat session before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, arrête de parler");
    await tester.pump();
    expect(find.byTooltip('End hands-free conversation'), findsNothing);
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'fr: stop control 0 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.fr);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.fr);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, arrête d’écouter");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'fr: stop control 1 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.fr);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.fr);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, arrête de parler");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'fr: stop control 2 pauses synthetic notes before native stop finishes',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    final notes = NeuraNoteSession.instance;
    notes.start(NeuraLanguage.fr);
    notes.add('The fictional plant is purple.', language: NeuraLanguage.fr);
    stopGate = Completer<void>();
    await native('onFinal', "Neura, coupe le son des réponses");
    await tester.pump();
    expect(notes.active.value, isFalse);
    expect(notes.hasUnsaved, isTrue);
    expect(notes.phrases.value, 1);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    await native('onFinal', "Neura, ouvre l’atrium des rêves");
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(notes.hasUnsaved, isTrue);
    expect(
        NeuraPrefsCache.prefs.containsKey(NeuraQuickNotes.storageKey), isFalse);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'only completed speech changes mode and consumes the local command',
      (tester) async {
    await pumpChat(tester);
    expect(calls, isEmpty);
    await startListening(tester);
    await native('onPartial', 'Neura, coach mode');
    await tester.pump();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);

    await native('onFinal', 'Neura, coach mode');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Coach'), findsOneWidget);
    expect(find.text('Neura, coach mode'), findsNothing);
    expect(calls, ['start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);

    await native('onFinal', 'Neura, open mood');
    await tester.pumpAndSettle();
    expect(find.byType(MoodCheckInScreen), findsNothing);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('opens an existing local screen after stopping the microphone',
      (tester) async {
    await pumpChat(tester);
    await say(tester, 'Hey Neura, open mood check in');
    expect(find.byType(MoodCheckInScreen), findsOneWidget);
    expect(calls, ['start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);

    Navigator.of(tester.element(find.byType(MoodCheckInScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Talk freely (hands-free)'), findsOneWidget);
    expect(calls, ['start', 'stop']);
    expect(find.text('Hey Neura, open mood check in'), findsNothing);
  });

  testWidgets('room commands navigate locally and report the current room',
      (tester) async {
    await pumpChat(tester);
    expect(shell.room.id, NeuraRoom.penthouse.id);

    await say(tester, 'Neura, open dream room');
    expect(shell.room.id, NeuraRoom.dreamAtrium.id);
    expect(find.text('Dream Atrium opened.'), findsOneWidget);
    expect(find.text('Neura, open dream room'), findsNothing);

    await say(tester, 'Neura, where are we');
    expect(find.text('You are in Dream Atrium.'), findsOneWidget);
    expect(shell.room.id, NeuraRoom.dreamAtrium.id);
    expect(calls, ['start', 'stop', 'start', 'stop']);
  });

  testWidgets('every room command selects its local room and stops capture',
      (tester) async {
    await pumpChat(tester);
    const destinations = {
      'open reflection bay': NeuraRoom.reflectionBay,
      'open joy lounge': NeuraRoom.joyLounge,
      'open mood den': NeuraRoom.moodDen,
      'open dream atrium': NeuraRoom.dreamAtrium,
      'open legacy vault': NeuraRoom.legacyVault,
      'go home': NeuraRoom.penthouse,
    };
    for (final entry in destinations.entries) {
      final phrase = 'Neura, ${entry.key}';
      await say(tester, phrase);
      expect(shell.room, same(entry.value));
      expect(NeuraPrefsCache.prefs.getString('neura_shell.room_id'),
          entry.value.id);
      expect(find.text('${entry.value.title} opened.'), findsOneWidget);
      expect(find.text(phrase), findsNothing);
      expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    }
    expect(calls, [
      for (final _ in destinations.entries) ...['start', 'stop']
    ]);
  });

  testWidgets('room navigation waits for native capture to stop',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', 'Neura, open dream room');
    await tester.pump();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraPrefsCache.prefs.getString('neura_shell.room_id'), isNull);
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.dreamAtrium));
    expect(calls, ['start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('Safe Mode cancels a room command while native stop is pending',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', 'Neura, open legacy vault');
    await tester.pump();
    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(shell.room, same(NeuraRoom.penthouse));
    expect(NeuraPrefsCache.prefs.getString('neura_shell.room_id'), isNull);
    expect(find.text('Legacy Vault opened.'), findsNothing);
    expect(find.text('Neura, open legacy vault'), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('mute and unmute keep the saved reply-speech policy',
      (tester) async {
    await NeuraTtsService.instance
        .setReplySpeechMode(NeuraReplySpeechMode.afterComplete);
    await pumpChat(tester);
    await say(tester, 'Neura, mute replies');
    expect(find.byTooltip('Unmute Neura'), findsOneWidget);
    expect(NeuraTtsService.instance.replySpeechMode,
        NeuraReplySpeechMode.afterComplete);

    await say(tester, 'Neura, unmute replies');
    expect(find.byTooltip('Mute Neura'), findsOneWidget);
    expect(NeuraTtsService.instance.replySpeechMode,
        NeuraReplySpeechMode.afterComplete);
  });

  testWidgets('Safe Mode preserves a typed draft when voice is inactive',
      (tester) async {
    await pumpChat(tester);
    await tester.enterText(find.byType(TextField), 'Keep my typed draft.');
    SafeBoot.instance.safeMode.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Keep my typed draft.'), findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('guided support waits for native stop and consumes the command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', 'Neura, help me through this');
    await tester.pump();
    expect(find.byType(GuidedSupportScreen), findsNothing);
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(GuidedSupportScreen), findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(NeuraPrefsCache.prefs.containsKey(GuidedSupportStore.storageKey),
        isFalse);
    Navigator.of(tester.element(find.byType(GuidedSupportScreen))).pop();
    await tester.pumpAndSettle();
    expect(calls, ['start', 'stop']);
    expect(find.text('Neura, help me through this'), findsNothing);
  });

  testWidgets(
      'guided support aliases stop capture and return with the microphone off',
      (tester) async {
    await pumpChat(tester);
    for (final phrase in [
      'Neura, open guided support',
      'Neura, I need a moment',
    ]) {
      await say(tester, phrase);
      expect(find.byType(GuidedSupportScreen), findsOneWidget);
      expect(NeuraSpeechToTextService.instance.isListening, isFalse);
      expect(NeuraPrefsCache.prefs.containsKey(GuidedSupportStore.storageKey),
          isFalse);
      Navigator.of(tester.element(find.byType(GuidedSupportScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(GuidedSupportScreen), findsNothing);
      expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    }
    expect(calls, ['start', 'stop', 'start', 'stop']);
  });

  testWidgets('manual guided support stops an active chat microphone',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    await tester.tap(find.text('Help me through this'));
    await tester.pumpAndSettle();
    expect(find.byType(GuidedSupportScreen), findsOneWidget);
    expect(calls, ['start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('manual guided support remains available in Safe Mode',
      (tester) async {
    await pumpChat(tester);
    SafeBoot.instance.safeMode.value = true;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help me through this'));
    await tester.pumpAndSettle();
    expect(find.byType(GuidedSupportScreen), findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('unmute cannot turn on globally disabled reply speech',
      (tester) async {
    await pumpChat(tester);
    await say(tester, 'Neura, unmute');
    expect(NeuraTtsService.instance.replySpeechMode, NeuraReplySpeechMode.off);
    expect(find.text('Enable reply speech in Voice settings first.'),
        findsOneWidget);
    expect(find.byTooltip('Reply speech is off in Voice settings'),
        findsOneWidget);
  });

  testWidgets('Safe Mode during recognition stop cancels the command',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', 'Neura, coach mode');
    await tester.pump();
    expect(calls, ['start', 'stop']);

    SafeBoot.instance.safeMode.value = true;
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Conversation mode: Balanced'), findsOneWidget);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    final mic = tester.widget<IconButton>(find.byWidgetPredicate(
      (widget) =>
          widget is IconButton && widget.tooltip == 'Talk freely (hands-free)',
    ));
    expect(mic.onPressed, isNull);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('ending a session discards a late command while stop is pending',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    stopGate = Completer<void>();
    await tester.tap(find.byTooltip('End hands-free conversation'));
    await tester.pump();
    await native('onFinal', 'Neura, open mood');
    await tester.pump();
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(MoodCheckInScreen), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets(
      'backgrounding stops capture and does not resume it automatically',
      (tester) async {
    await pumpChat(tester);
    await startListening(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await native('onFinal', 'Neura, open mood');
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(MoodCheckInScreen), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('voice help is discoverable and never starts recording',
      (tester) async {
    await pumpChat(tester);
    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voice commands'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('“Neura, stop listening”'), 200,
        scrollable: find.descendant(
            of: find.byType(BottomSheet), matching: find.byType(Scrollable)));
    expect(find.text('“Neura, stop listening”'), findsOneWidget);
    expect(find.text('Chat controls'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('“Neura, where am i”'),
      350,
      scrollable: find.descendant(
          of: find.byType(BottomSheet), matching: find.byType(Scrollable)),
    );
    expect(find.text('Neura rooms'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('“Neura, exclude memories”'),
      350,
      scrollable: find.descendant(
          of: find.byType(BottomSheet), matching: find.byType(Scrollable)),
    );
    expect(find.text('Next reply context'), findsOneWidget);
    expect(
        find.text(
            'Uncheck memories for the next reply; saved memories stay intact.'),
        findsOneWidget);
    expect(calls, isEmpty);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('focus navigation waits for native stop and keeps the saved mode',
      (tester) async {
    await pumpChat(tester);
    final original = FocusController.instance.state.value;
    await startListening(tester);
    stopGate = Completer<void>();
    await native('onFinal', 'Neura, open focus office');
    await tester.pump();
    expect(find.byType(FocusOfficeScreen), findsNothing);
    stopGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(FocusOfficeScreen), findsOneWidget);
    expect(FocusController.instance.state.value, same(original));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('opening weekly review does not generate or save a review',
      (tester) async {
    await pumpChat(tester);
    await say(tester, 'Neura, open weekly review');
    expect(find.byType(WeeklyReviewScreen), findsOneWidget);
    expect(find.text('No review yet'), findsOneWidget);
    expect(await WeeklyReviewStore.instance.getAll(), isEmpty);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('opening notifications does not enable notifications',
      (tester) async {
    await pumpChat(tester);
    final original =
        NeuraNotificationsPrefsController.instance.prefs.value.toMap();
    await say(tester, 'Neura, open notification settings');
    expect(find.byType(NotificationsSettingsScreen), findsOneWidget);
    expect(NeuraNotificationsPrefsController.instance.prefs.value.toMap(),
        original);
    expect(calls, ['start', 'stop']);
  });

  testWidgets('companion picker needs a choice and closing it leaves mic off',
      (tester) async {
    await pumpChat(tester);
    final original = AgentSelectionService.instance.explicitAgentId;
    await say(tester, 'Neura, choose a companion');
    expect(find.text('Auto'), findsOneWidget);
    expect(AgentSelectionService.instance.explicitAgentId, original);
    Navigator.of(tester.element(find.text('Auto'))).pop();
    await tester.pumpAndSettle();
    expect(AgentSelectionService.instance.explicitAgentId, original);
    expect(calls, ['start', 'stop']);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('context commands remove only the selected next-reply inputs',
      (tester) async {
    late CompanionMemoryFixture memory;
    await tester
        .runAsync(() async => memory = await CompanionMemoryFixture.create());
    // A prior voice-command case initialized local output. The memory fixture
    // still forbids capture/speech; allow only acknowledged output shutdown.
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      expect(call.method, 'stop');
      return 1;
    });
    await pumpChat(tester, memory: memory.memory);
    await tester.tap(find.byTooltip('Select text for the next reply'));
    await tester.pumpAndSettle();
    expect(find.text('Next reply: notes.txt'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue);

    await say(tester, 'Neura, remove selected file');
    expect(find.text('Next reply: notes.txt'), findsNothing);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue);
    await say(tester, 'Neura, do not use memories');
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse);
    expect(find.text('Neura, do not use memories'), findsNothing);
    expect(find.text('Neura, remove selected file'), findsNothing);
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });

  testWidgets('scroll commands move through chat within its bounds',
      (tester) async {
    await pumpChat(tester, room: NeuraRoom.reflectionBay);
    expect(NeuraAiService.instance.isConfigured, isFalse);
    await tester.enterText(find.byType(TextField),
        List.filled(35, 'A line of local conversation.').join('\n'));
    // Submit outside the fake clock so the logging queue can drain normally.
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Send'));
      await AppLog.instance.init();
    });
    await tester.pumpAndSettle();
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));

    await say(tester, 'Neura, go to first message');
    expect(scroll.offset, closeTo(scroll.position.minScrollExtent, 0.1));
    await say(tester, 'Neura, page down');
    final afterDown = scroll.offset;
    expect(afterDown, greaterThan(scroll.position.minScrollExtent));
    await say(tester, 'Neura, page up');
    expect(scroll.offset, lessThan(afterDown));
    await say(tester, 'Neura, show latest message');
    expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 0.1));
    expect(NeuraSpeechToTextService.instance.isListening, isFalse);
  });
}

class _ContextFilePicker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async =>
      _ContextFile();
}

final class _ContextFile extends PlatformFile {
  @override
  String get name => 'notes.txt';

  @override
  Uri get uri => Uri.parse('content://selected/notes.txt');

  @override
  XFile get xFile =>
      XFile.fromData(Uint8List.fromList([97, 98, 99]), name: name);

  @override
  int? lengthSync() => 3;

  @override
  Future<int?> length() async => lengthSync();

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList([97, 98, 99]);

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
}
