import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_kokoro_voice.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_offline_model_install.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/widgets/neura_kokoro_voice_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kokoroKey = 'neura.tts.kokoro.v1';

/// Records system-voice calls; no native speech.
class _SystemTts extends FlutterTts {
  final spoken = <String>[];

  Future<void> event(String method) =>
      platformCallHandler(MethodCall(method, null));

  @override
  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) async => 1;
  @override
  Future<dynamic> setSpeechRate(double rate) async => 1;
  @override
  Future<dynamic> setPitch(double pitch) async => 1;
  @override
  Future<dynamic> setVolume(double volume) async => 1;
  @override
  Future<dynamic> setVoice(Map<String, String> voice) async => 1;
  @override
  Future<dynamic> setLanguage(String language) async => 1;
  @override
  Future<dynamic> get getVoices async => <dynamic>[
        {
          'name': 'Synthetic',
          'locale': 'en-US',
          'gender': 'female',
          'network_required': '0',
        },
      ];
  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    spoken.add(text);
    return 1;
  }

  @override
  Future<dynamic> stop() async => 1;
}

/// Records Kokoro calls; a reply "plays" until [finish] or it is stopped.
class _FakeKokoro extends NeuraKokoroVoice {
  final spoken = <String>[];
  final speeds = <double>[];
  int stops = 0;
  bool fail = false;
  bool hang = false;
  Completer<void>? stopGate;
  Completer<void>? _playing;

  void finish() => _playing?.complete();

  @override
  Future<void> speak(
    String text, {
    required double speed,
    required bool Function() current,
  }) async {
    if (fail) throw StateError('The offline voice is unavailable.');
    spoken.add(text);
    speeds.add(speed);
    final playing = _playing = Completer<void>();
    if (hang) return Completer<void>().future; // Never ends, ignores Stop.
    while (!playing.isCompleted) {
      if (!current()) {
        await stop();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  @override
  Future<void> stop() async {
    stops++;
    await stopGate?.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.remove(_kokoroKey);
    SafeBoot.instance.safeMode.value = false;
  });

  NeuraTtsService service(_SystemTts native, _FakeKokoro kokoro) =>
      NeuraTtsService.forTesting(
        native,
        nativeCommandTimeout: const Duration(seconds: 1),
        speechTimeout: const Duration(seconds: 3),
        kokoro: kokoro,
      );

  testWidgets('English replies use Kokoro only when chosen', (tester) async {
    final native = _SystemTts();
    final kokoro = _FakeKokoro();
    final tts = service(native, kokoro);
    addTearDown(tts.dispose);
    expect(tts.kokoroSelected, isFalse);

    var done = tts.speak('System voice first.');
    await tester.pump();
    await native.event('speak.onComplete');
    await done;
    expect(native.spoken, ['System voice first.']);
    expect(kokoro.spoken, isEmpty);

    await tts.setKokoroSelected(true);
    done = tts.speak('Hello from Kokoro.');
    await tester.pump(const Duration(milliseconds: 50));
    expect(kokoro.spoken, ['Hello from Kokoro.']);
    expect(kokoro.speeds.single, 1.0, reason: 'rate 0.5 is normal speed');
    kokoro.finish();
    await tester.pump(const Duration(milliseconds: 50));
    await done;
    expect(native.spoken, ['System voice first.'], reason: 'no system voice');

    await tts.setKokoroSelected(false);
    expect(NeuraPrefsCache.prefs.containsKey(_kokoroKey), isFalse);
  });

  testWidgets('other languages and the startup greeting keep the system voice',
      (tester) async {
    final native = _SystemTts();
    final kokoro = _FakeKokoro();
    final tts = service(native, kokoro);
    addTearDown(tts.dispose);
    await tts.setKokoroSelected(true);

    final greeting = tts.speak('Good morning.', requireCompletion: true);
    await tester.pump();
    await native.event('speak.onComplete');
    await greeting;
    expect(native.spoken, ['Good morning.']);

    tts.setReplyLanguage(NeuraLanguage.es);
    final spanish = tts.speak('Hola.');
    await tester.pump();
    await native.event('speak.onComplete');
    await spanish.catchError((_) {});
    expect(kokoro.spoken, isEmpty);
  });

  testWidgets('Stop silences Kokoro at once and ends the reply', (
    tester,
  ) async {
    final native = _SystemTts();
    final kokoro = _FakeKokoro();
    final tts = service(native, kokoro);
    addTearDown(tts.dispose);
    await tts.setKokoroSelected(true);

    final done = tts.speak('A long reply.');
    await tester.pump(const Duration(milliseconds: 50));
    expect(kokoro.spoken, hasLength(1));
    await tts.stop();
    expect(kokoro.stops, greaterThanOrEqualTo(1));
    await tester.pump(const Duration(milliseconds: 50));
    await done;
  });

  for (final timeout in [false, true]) {
    testWidgets('Kokoro stop blocks voice until confirmed (timeout: $timeout)',
        (tester) async {
      final native = _SystemTts();
      final gate = Completer<void>();
      final kokoro = _FakeKokoro()
        ..hang = true
        ..stopGate = gate;
      final tts = service(native, kokoro);
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await tts.dispose();
      });
      await tts.setKokoroSelected(true);
      final done = tts.speak('Synthetic reply.').catchError((_) {});
      await tester.pump(const Duration(milliseconds: 50));
      expect(kokoro.spoken, hasLength(1));
      final stop = tts.stop();
      final checked = expectLater(
          stop, timeout ? throwsA(isA<TimeoutException>()) : completes);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tts.stopInFlight, isTrue);
      expect(tts.stopUnconfirmed.value, isFalse);
      expect(kokoro.stops, 1);
      if (timeout) {
        await tester.pump(const Duration(seconds: 2));
        expect(tts.stopUnconfirmed.value, isTrue);
      }
      gate.complete();
      await tester.pump();
      await checked;
      await done;
      expect(tts.stopInFlight, isFalse);
      expect(tts.stopUnconfirmed.value, timeout);
      expect(native.spoken, isEmpty);
    });
  }

  testWidgets('only the offline voice gets longer limits and waits its turn', (
    tester,
  ) async {
    final tts = service(_SystemTts(), _FakeKokoro());
    addTearDown(tts.dispose);
    addTearDown(() => NeuraTtsService.debugProcessorCount = null);
    const base = Duration(minutes: 2);
    final long = 'a' * 1000;
    NeuraTtsService.debugProcessorCount = 4;
    expect(tts.speechLimit(long, base), base);
    expect(tts.waitsForOfflineReply, isFalse);
    await tts.setKokoroSelected(true);
    expect(tts.speechLimit(long, base), const Duration(minutes: 7));
    expect(tts.waitsForOfflineReply, isTrue);
    // Other languages are spoken by the system voice.
    tts.setReplyLanguage(NeuraLanguage.es);
    expect(tts.speechLimit(long, base), base);
    expect(tts.waitsForOfflineReply, isFalse);
    tts.setReplyLanguage(NeuraLanguage.en);
    expect(tts.waitsForOfflineReply, isTrue);
    NeuraTtsService.debugProcessorCount = 8;
    expect(tts.waitsForOfflineReply, isFalse);
  });

  testWidgets('a Kokoro reply that never ends is cut off by the timeout', (
    tester,
  ) async {
    final native = _SystemTts();
    final kokoro = _FakeKokoro()..hang = true;
    final tts = NeuraTtsService.forTesting(
      native,
      nativeCommandTimeout: const Duration(seconds: 1),
      speechTimeout: const Duration(milliseconds: 300),
      kokoro: kokoro,
    );
    addTearDown(tts.dispose);
    await tts.setKokoroSelected(true);

    var finished = false;
    const text = 'A reply that hangs.';
    final done = tts.speak(text).whenComplete(() {
      finished = true;
    });
    await tester.pump(const Duration(milliseconds: 50));
    expect(kokoro.spoken, hasLength(1));
    // The limit grows with the text: synthesis alone can take minutes.
    await tester.pump(const Duration(milliseconds: 400));
    expect(finished, isFalse);
    await tester.pump(const Duration(milliseconds: 300) * text.length);
    await done;
    expect(finished, isTrue);
    expect(kokoro.stops, greaterThanOrEqualTo(1));
    expect(native.spoken, isEmpty, reason: 'no system voice fallback');
  });

  testWidgets('a failed Kokoro reply stays silent, never the system voice', (
    tester,
  ) async {
    final native = _SystemTts();
    final gate = Completer<void>();
    final kokoro = _FakeKokoro()
      ..fail = true
      ..stopGate = gate;
    final tts = service(native, kokoro);
    addTearDown(tts.dispose);
    await tts.setKokoroSelected(true);

    final done = tts.speak('Hello.');
    await tester.pump(const Duration(milliseconds: 50));
    // A failed poll may leave the native voice playing: stop it, and finish
    // the reply only after the stop is acknowledged.
    expect(kokoro.stops, 1);
    expect(tts.stopInFlight, isTrue);
    gate.complete();
    await tester.pump();
    await done;
    expect(native.spoken, isEmpty);
  });

  group('native channel', () {
    const channel = MethodChannel('neura/engine_synthetic_session');
    late List<MethodCall> calls;
    late List<Object?> states;

    setUp(() {
      calls = [];
      states = [0, 0, 1];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'speakKokoro':
            return 4;
          case 'kokoroState':
            return states.length > 1 ? states.removeAt(0) : states.first;
          case 'kokoroInstalled':
            return true;
        }
        return null;
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('speak sends text and a bounded speed, then waits to finish',
        () async {
      final voice = NeuraKokoroVoice(pollInterval: Duration.zero);
      await voice.speak('Hi.', speed: 9, current: () => true);
      expect(calls.first.method, 'speakKokoro');
      expect(calls.first.arguments, {'text': 'Hi.', 'speed': 2.0});
      expect(calls.where((c) => c.method == 'kokoroState'), hasLength(3));
      expect(await voice.installed(), isTrue);
    });

    test('a reply that is no longer current is stopped', () async {
      states = [0];
      final voice = NeuraKokoroVoice(pollInterval: Duration.zero);
      var polls = 0;
      await voice.speak('Hi.', speed: 1, current: () => polls++ < 2);
      expect(calls.last.method, 'stopKokoro');
    });

    test('native Stop rejection is visible to the speech service', () async {
      final voice = NeuraKokoroVoice(pollInterval: Duration.zero);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'synthetic-stop-failure');
      });
      await expectLater(voice.stop(), throwsA(isA<PlatformException>()));
    });

    test('a late poll cannot issue a second Stop after acknowledgement',
        () async {
      final polled = Completer<void>();
      final release = Completer<int>();
      final voice = NeuraKokoroVoice(pollInterval: Duration.zero);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'speakKokoro') return 5;
        if (call.method == 'kokoroState') {
          polled.complete();
          return release.future;
        }
        return null;
      });
      var current = true;
      final speech =
          voice.speak('Synthetic reply.', speed: 1, current: () => current);
      await polled.future;
      current = false;
      await voice.stop();
      release.complete(0);
      await speech;
      expect(calls.where((c) => c.method == 'stopKokoro'), hasLength(1));
    });

    test('a failed reply reports an error', () async {
      states = [2];
      final voice = NeuraKokoroVoice(pollInterval: Duration.zero);
      expect(
        voice.speak('Hi.', speed: 1, current: () => true),
        throwsStateError,
      );
    });
  });

  group('voice card', () {
    testWidgets('install asks first and only then downloads', (tester) async {
      final voice = _CardVoice(installedNow: false);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: NeuraKokoroVoiceCard(voice: voice)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kokoro-voice-switch')), findsNothing);
      await tester.tap(find.byKey(const Key('kokoro-install-button')));
      await tester.pumpAndSettle();
      expect(find.text('Install the offline voice?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(voice.installs, 0);

      await tester.tap(find.byKey(const Key('kokoro-install-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download and install'));
      await tester.pumpAndSettle();
      expect(voice.installs, 1);
      expect(find.byKey(const Key('kokoro-voice-switch')), findsOneWidget);
      expect(find.textContaining('Installed and turned on'), findsOneWidget);
      expect(
        NeuraPrefsCache.prefs.getBool(_kokoroKey),
        isTrue,
        reason: 'a finished install turns the voice on',
      );
      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('kokoro-voice-switch')),
      );
      expect(toggle.value, isTrue);
    });

    testWidgets('the switch saves the choice; Safe Mode disables it', (
      tester,
    ) async {
      final voice = _CardVoice(installedNow: true);
      final tts = NeuraTtsService.forTesting(_SystemTts(), kokoro: voice);
      addTearDown(tts.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: NeuraKokoroVoiceCard(voice: voice, service: tts)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kokoro-voice-switch')));
      await tester.pumpAndSettle();
      expect(NeuraPrefsCache.prefs.getBool(_kokoroKey), isTrue);

      SafeBoot.instance.safeMode.value = true;
      await tester.pump();
      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('kokoro-voice-switch')),
      );
      expect(toggle.onChanged, isNull);
      SafeBoot.instance.safeMode.value = false;
    });
  });
}

class _CardVoice extends _FakeKokoro {
  _CardVoice({required this.installedNow});
  bool installedNow;
  int installs = 0;

  @override
  Future<bool> installed() async => installedNow;

  @override
  Future<NeuraModelInstallProgress> install({
    required NeuraGenerationCancel cancel,
    void Function(NeuraModelInstallProgress progress)? onProgress,
  }) async {
    installs++;
    onProgress?.call(const NeuraModelInstallProgress(
      NeuraModelInstallPhase.downloading,
      completed: 5,
      total: 10,
    ));
    installedNow = true;
    return const NeuraModelInstallProgress(NeuraModelInstallPhase.installed);
  }
}
