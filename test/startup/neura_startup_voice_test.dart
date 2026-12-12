import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:neuro_companion/modules/chat/neura_chat_screen.dart';
import 'package:neuro_companion/neura_shell/neura_shell_state.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_local_speech_input.dart';
import 'package:neuro_companion/services/neura_speech_input.dart';
import 'package:neuro_companion/services/neura_startup_voice_prefs.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

class _LocalInput implements NeuraSpeechInput {
  final transcripts = StreamController<String>.broadcast();
  final finals = StreamController<String>.broadcast();
  final statuses = StreamController<String>.broadcast();
  int starts = 0;
  int stops = 0;
  @override
  bool isListening = false;
  @override
  Stream<String> get transcriptStream => transcripts.stream;
  @override
  Stream<String> get finalPhraseStream => finals.stream;
  @override
  Stream<String> get statusStream => statuses.stream;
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
    await transcripts.close();
    await finals.close();
    await statuses.close();
  }
}

class _BorrowedTts extends FlutterTts {
  final spoken = <String>[];
  int stops = 0;

  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    spoken.add(text);
    return 1;
  }

  @override
  Future<dynamic> stop() async {
    stops++;
    return 1;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  const codec = StandardMethodCodec();
  late _LocalInput input;
  late NeuraShellState shell;
  final spoken = <String>[];
  bool rejectGreeting = false;

  Future<void> completeGreeting() async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(channel.name,
        codec.encodeMethodCall(const MethodCall('speak.onComplete')), (_) {});
  }

  Future<void> cancelGreeting() async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(channel.name,
        codec.encodeMethodCall(const MethodCall('speak.onCancel')), (_) {});
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });
  setUp(() async {
    await NeuraPrefsCache.prefs.clear();
    spoken.clear();
    rejectGreeting = false;
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    NeuraStartupVoicePrefs.instance.enabled.value = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'getVoices') {
        return [
          {
            'name': 'Synthetic offline',
            'locale': 'en-US',
            'network_required': '0'
          }
        ];
      }
      if (call.method == 'speak') {
        spoken.add(call.arguments is Map
            ? (call.arguments as Map)['text'] as String
            : call.arguments as String);
        if (rejectGreeting) return 0;
      }
      return 1;
    });
  });
  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    NeuraStartupVoicePrefs.instance.enabled.value = false;
    NeuraTtsService.instance.enabled = true;
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> pumpChat(WidgetTester tester,
      {bool startup = true,
      bool listenNow = false,
      NeuraTtsService? ttsService}) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    input = _LocalInput();
    shell = NeuraShellState();
    await tester.pumpWidget(NeuraShellScope(
        notifier: shell,
        child: MaterialApp(
            home: NeuraChatScreen(
                startWithVoice: startup,
                listenNow: listenNow,
                speechInput: input,
                ttsService: ttsService))));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pump();
  }

  void startupTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      final platform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        final stopping = NeuraTtsService.instance.stop();
        await tester.pump();
        await stopping;
        await input.close();
        shell.dispose();
        debugDefaultTargetPlatformOverride = platform;
      }
    });
  }

  startupTest(
      'saved opt-in greets once, then opens the microphone after completion',
      (tester) async {
    await pumpChat(tester);
    expect(spoken, hasLength(1));
    expect(input.starts, 0, reason: 'Neura must not transcribe her greeting.');
    await completeGreeting();
    await tester.pump();
    expect(input.starts, 1);
    expect(input.isListening, isTrue);
    await tester.pump();
    expect(spoken, hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(input.isListening, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(input.starts, 1,
        reason: 'Foreground return cannot restart capture silently.');
    await tester.pumpWidget(const SizedBox());
  });

  for (final useBorrowed in [false, true]) {
    for (final reason in [
      'opt-out',
      'safe-mode',
      'restart-required',
      'background',
      'dispose',
      'stop'
    ]) {
      startupTest(
          '${useBorrowed ? 'borrowed TTS: ' : ''}$reason during the greeting prevents a late microphone start',
          (tester) async {
        final native = useBorrowed ? _BorrowedTts() : null;
        final borrowed =
            native == null ? null : NeuraTtsService.forTesting(native);
        try {
          await pumpChat(tester, ttsService: borrowed);
          expect(native?.spoken ?? spoken, hasLength(1));
          expect(input.starts, 0);
          if (native != null) expect(spoken, isEmpty);
          final stopsBeforeRevocation = native?.stops;
          switch (reason) {
            case 'opt-out':
              NeuraStartupVoicePrefs.instance.enabled.value = false;
            case 'safe-mode':
              SafeBoot.instance.safeMode.value = true;
            case 'restart-required':
              SafeBoot.instance.restartRequired.value = true;
            case 'background':
              binding
                  .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            case 'dispose':
              await tester.pumpWidget(const SizedBox());
            case 'stop':
              await tester.tap(find.byTooltip('Talk freely (hands-free)'));
          }
          await tester.pump();
          if (native == null) {
            await completeGreeting();
          } else {
            expect(native.stops, greaterThan(stopsBeforeRevocation!));
            // A native completion can arrive after the owner revoked the turn.
            await native
                .platformCallHandler(const MethodCall('speak.onComplete'));
          }
          await tester.pump();
          expect(input.starts, 0);
          expect(input.isListening, isFalse);
          if (reason == 'background') {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await tester.pump();
            expect(input.starts, 0,
                reason: 'Returning cannot revive a revoked greeting.');
          }
          await tester.pumpWidget(const SizedBox());
        } finally {
          if (borrowed != null) {
            final disposing = borrowed.dispose();
            await tester.pump();
            await disposing;
          }
        }
      });
    }
  }

  startupTest(
      'closing startup chat stops capture and leaves completed borrowed TTS idle',
      (tester) async {
    final native = _BorrowedTts();
    final borrowed = NeuraTtsService.forTesting(native);
    try {
      await pumpChat(tester, ttsService: borrowed);
      expect(native.spoken, hasLength(1));
      expect(spoken, isEmpty,
          reason: 'The process TTS service is not this turn owner.');
      expect(input.starts, 0);
      await native.platformCallHandler(const MethodCall('speak.onComplete'));
      await tester.pump();
      expect(input.starts, 1);
      final stopsBeforeClose = native.stops;
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(input.isListening, isFalse);
      expect(native.stops, greaterThan(stopsBeforeClose),
          reason: 'Route disposal orders an explicit initialized-engine Stop.');
      expect(borrowed.playbackAllowed, isTrue,
          reason: 'The caller retains ownership of the injected service.');
    } finally {
      final disposing = borrowed.dispose();
      await tester.pump();
      await disposing;
    }
  });

  startupTest('doubtful words stay in the box for review, never sent',
      (tester) async {
    await pumpChat(tester, startup: false, listenNow: true);
    expect(input.isListening, isTrue);
    input.transcripts.add('Synthetic misheard words');
    await tester.pump();
    input.statuses.add(NeuraLocalSpeechInput.unsureHeard);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller!.text, 'Synthetic misheard words');
    expect(find.text(NeuraLocalSpeechInput.unsureHeard), findsOneWidget);
    // A late final for the abandoned capture cannot send the draft.
    input.finals.add('Synthetic misheard words');
    await tester.pump();
    expect(field.controller!.text, 'Synthetic misheard words');
    await tester.pumpWidget(const SizedBox());
  });

  startupTest('ordinary chat stays silent even with startup opt-in',
      (tester) async {
    await pumpChat(tester, startup: false);
    expect(spoken, isEmpty);
    expect(input.starts, 0);
    await tester.pumpWidget(const SizedBox());
  });

  startupTest('a rejected greeting never opens the microphone', (tester) async {
    rejectGreeting = true;
    await pumpChat(tester);
    expect(spoken, hasLength(1));
    expect(input.starts, 0);
    expect(find.text('Startup voice could not start. You can still type.'),
        findsOneWidget);
  });

  startupTest('a cancelled greeting never opens the microphone',
      (tester) async {
    await pumpChat(tester);
    await cancelGreeting();
    await tester.pump();
    expect(input.starts, 0);
    expect(input.isListening, isFalse);
  });

  startupTest(
      'disabled speech cannot skip the greeting and open the microphone',
      (tester) async {
    NeuraTtsService.instance.enabled = false;
    await pumpChat(tester);
    expect(spoken, isEmpty);
    expect(input.starts, 0);
  });

  startupTest('closing startup chat releases status and consent listeners',
      (tester) async {
    await pumpChat(tester);
    expect(input.statuses.hasListener, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(input.statuses.hasListener, isFalse);
    final stops = input.stops;
    input.statuses.add('Synthetic late shutdown status');
    NeuraStartupVoicePrefs.instance.enabled.value = false;
    await completeGreeting();
    await tester.pump();
    expect(input.starts, 0);
    expect(input.stops, stops,
        reason: 'A disposed route must not respond to consent changes.');
    expect(tester.takeException(), isNull);
  });

  startupTest('a mic tap opens the microphone at once, without a greeting',
      (tester) async {
    NeuraStartupVoicePrefs.instance.enabled.value = false;
    await pumpChat(tester, startup: false, listenNow: true);
    expect(spoken, isEmpty, reason: 'The user is waiting to speak.');
    expect(input.starts, 1);
    expect(input.isListening, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(input.isListening, isFalse);
  });

  for (final reason in ['safe-mode', 'restart-required']) {
    startupTest('a mic tap never opens the microphone in $reason',
        (tester) async {
      if (reason == 'safe-mode') {
        SafeBoot.instance.safeMode.value = true;
      } else {
        SafeBoot.instance.restartRequired.value = true;
      }
      await pumpChat(tester, startup: false, listenNow: true);
      expect(input.starts, 0);
      expect(input.isListening, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  }

  startupTest('startup route without a saved opt-in never activates audio',
      (tester) async {
    NeuraStartupVoicePrefs.instance.enabled.value = false;
    await pumpChat(tester);
    expect(spoken, isEmpty);
    expect(input.starts, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
