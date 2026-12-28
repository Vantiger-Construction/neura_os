import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_local_speech_input.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neura/local_speech_input');
  late NeuraLocalSpeechInput input;
  late bool foreground;
  late bool granted;
  late List<MethodCall> calls;
  Future<Object?> Function(MethodCall)? handler;

  setUp(() {
    foreground = true;
    granted = true;
    calls = [];
    handler = null;
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      if (handler != null) return handler!(call);
      return call.method == 'isAvailable' || call.method == 'start'
          ? true
          : null;
    });
  });

  tearDown(() async {
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  void localTest(String name, Future<void> Function() body) {
    test(name, () async {
      input = NeuraLocalSpeechInput(
          foreground: () => foreground, requestPermission: () async => granted);
      try {
        await body();
      } finally {
        await input.dispose();
      }
    });
  }

  localTest('a late native Stop cannot lift the capture quarantine', () async {
    final ack = Completer<void>();
    handler = (call) async {
      if (call.method == 'stop') {
        await ack.future;
        return null;
      }
      return true;
    };
    expect(await input.startRecording(), isTrue);
    expect(await input.stopRecording(), isEmpty);
    expect(input.shutdownUnconfirmed, isTrue);
    ack.complete();
    await Future<void>.delayed(Duration.zero);
    expect(await input.startRecording(), isFalse);
    expect(calls.where((c) => c.method == 'start'), hasLength(1));
  });

  localTest('a late failed poll cannot stop or starve a newer session',
      () async {
    final pending = Completer<Map<String, Object?>>();
    final firstPoll = Completer<void>();
    final freshPoll = Completer<void>();
    int? previous;
    handler = (call) async {
      if (call.method == 'isAvailable' || call.method == 'start') return true;
      if (call.method != 'poll') return null;
      final session = (call.arguments as Map)['session'] as int;
      previous ??= session;
      if (previous == session) {
        if (!firstPoll.isCompleted) firstPoll.complete();
        return pending.future;
      }
      if (!freshPoll.isCompleted) freshPoll.complete();
      return {
        'session': session,
        'listening': true,
        'text': 'synthetic current phrase'
      };
    };
    expect(await input.startRecording(), isTrue);
    await firstPoll.future.timeout(const Duration(seconds: 3));
    await input.stopRecording();
    expect(await input.startRecording(), isTrue);
    await freshPoll.future.timeout(const Duration(seconds: 3));
    pending.completeError(PlatformException(code: 'synthetic-retired-session'));
    await Future<void>.delayed(Duration.zero);
    expect(input.isListening, isTrue);
    expect(calls.where((c) => c.method == 'stop'), hasLength(1));
  });

  localTest('permission denial never starts the native microphone', () async {
    granted = false;
    expect(await input.startRecording(), isFalse);
    expect(calls.map((c) => c.method), ['isAvailable']);
    expect(input.isListening, isFalse);
  });

  localTest('unavailable local engine never falls back to OS dictation',
      () async {
    handler = (call) async => false;
    expect(await input.startRecording(), isFalse);
    expect(calls.map((c) => c.method), ['isAvailable']);
  });

  localTest('reports a content-free reason when the mic cannot start',
      () async {
    granted = false;
    expect(await input.startRecording(), isFalse);
    expect(input.lastFailure, 'permission_denied');

    granted = true;
    handler = (call) async => call.method == 'isAvailable' ? false : null;
    expect(await input.startRecording(), isFalse);
    expect(input.lastFailure, 'no_local_engine');

    handler = (call) async {
      if (call.method == 'start') {
        throw PlatformException(
            code: 'local_speech_unavailable', details: 'not_foreground');
      }
      return call.method == 'isAvailable' ? true : null;
    };
    expect(await input.startRecording(), isFalse);
    expect(input.lastFailure, 'native_not_foreground');

    handler = (call) async {
      if (call.method == 'start') {
        throw PlatformException(
            code: 'local_speech_unavailable', details: 'C:/private/path');
      }
      return call.method == 'isAvailable' ? true : null;
    };
    expect(await input.startRecording(), isFalse);
    expect(input.lastFailure, 'native_error',
        reason: 'Unknown native details are never copied into the log.');

    handler = null;
    foreground = false;
    expect(await input.startRecording(), isFalse);
    expect(input.lastFailure, 'background');

    foreground = true;
    expect(await input.startRecording(), isTrue);
    expect(input.lastFailure, isNull);
  });

  test('an unreported lifecycle state does not block the microphone', () async {
    // Windows can leave the lifecycle unreported until focus first changes.
    // Only an explicit non-resumed state counts as background here; the
    // native host still enforces the real foreground window.
    final plain = NeuraLocalSpeechInput(requestPermission: () async => true);
    try {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await plain.startRecording(), isTrue);
      await plain.stopRecording();

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(await plain.startRecording(), isFalse);
      expect(plain.lastFailure, 'background');
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await plain.dispose();
    }
  });

  localTest('focus loss during availability check cancels before mic start',
      () async {
    final gate = Completer<bool>();
    handler = (call) async => gate.future;
    final starting = input.startRecording();
    await Future<void>.delayed(Duration.zero);
    foreground = false;
    gate.complete(true);
    expect(await starting, isFalse);
    expect(calls.map((c) => c.method), ['isAvailable']);
  });

  localTest('late native start after Safe Mode is stopped again', () async {
    final start = Completer<bool>();
    handler = (call) async => call.method == 'start' ? start.future : true;
    final starting = input.startRecording();
    await Future<void>.delayed(Duration.zero);
    expect(calls.map((c) => c.method), ['isAvailable', 'start']);
    SafeBoot.instance.safeMode.value = true;
    await Future<void>.delayed(Duration.zero);
    start.complete(true);
    expect(await starting, isFalse);
    expect(
        calls.where((c) => c.method == 'stop').length, greaterThanOrEqualTo(2));
    expect(input.isListening, isFalse);
  });

  localTest('stale poll after Stop cannot emit private speech', () async {
    final poll = Completer<Map<String, Object>>();
    handler = (call) async => call.method == 'poll' ? poll.future : true;
    final heard = <String>[];
    final sub = input.finalPhraseStream.listen(heard.add);
    expect(await input.startRecording(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final session = (calls.last.arguments as Map)['session'] as int;
    final stopping = input.stopRecording();
    await Future<void>.delayed(Duration.zero);
    poll.complete({
      'session': session,
      'listening': true,
      'text': 'Synthetic stale phrase',
      'final': true
    });
    await Future<void>.delayed(Duration.zero);
    await stopping;
    expect(heard, isEmpty);
    expect(input.isListening, isFalse);
    await sub.cancel();
  });

  localTest('only current local finals reach chat and Stop discards its buffer',
      () async {
    final heard = <String>[];
    final sub = input.finalPhraseStream.listen(heard.add);
    final received = input.finalPhraseStream.first;
    handler = (call) async {
      if (call.method != 'poll') return true;
      return {
        'session': (call.arguments as Map)['session'],
        'listening': true,
        'text': 'Synthetic local phrase',
        'final': true
      };
    };
    expect(await input.startRecording(), isTrue);
    // Wait for the final itself, then stop as chat does. Wall-clock sleeps can
    // admit several polls on a busy runner and repeat this synthetic packet.
    expect(await received.timeout(const Duration(seconds: 5)),
        'Synthetic local phrase');
    expect(heard, ['Synthetic local phrase']);
    expect(await input.stopRecording(), 'Synthetic local phrase');
    expect(await input.stopRecording(), isEmpty);
    await sub.cancel();
  });

  localTest('a phrase the recognizer doubts is shown but never sent', () async {
    final heard = <String>[];
    final shown = <String>[];
    final subs = [
      input.finalPhraseStream.listen(heard.add),
      input.transcriptStream.listen(shown.add),
    ];
    handler = (call) async {
      if (call.method != 'poll') return true;
      return {
        'session': (call.arguments as Map)['session'],
        'listening': true,
        'text': 'Synthetic misheard phrase',
        'final': true,
        'unsure': true,
      };
    };
    final status = input.statusStream.first;
    expect(await input.startRecording(), isTrue);
    expect(await status.timeout(const Duration(seconds: 5)),
        NeuraLocalSpeechInput.unsureHeard);
    expect(shown, ['Synthetic misheard phrase']);
    expect(heard, isEmpty);
    expect(input.isListening, isFalse);
    expect(calls.last.method, 'stop');
    for (final sub in subs) {
      await sub.cancel();
    }
  });

  localTest('background polling stops capture and discards pending words',
      () async {
    expect(await input.startRecording(), isTrue);
    foreground = false;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(input.isListening, isFalse);
    expect(await input.stopRecording(), isEmpty);
    expect(calls.any((c) => c.method == 'poll'), isFalse);
    expect(calls.any((c) => c.method == 'stop'), isTrue);
  });

  localTest('only a clean silence end emits the on-device renewal signal',
      () async {
    handler = (call) async => call.method == 'poll'
        ? {
            'session': (call.arguments as Map)['session'],
            'listening': false,
            'silenceEnded': true,
          }
        : true;
    final status = input.statusStream.first;
    expect(await input.startRecording(), isTrue);
    expect(await status.timeout(const Duration(seconds: 5)),
        NeuraLocalSpeechInput.silenceEnded);
    expect(input.isListening, isFalse);
    expect(calls.last.method, 'stop');
  });

  localTest('unconfirmed native stop withholds text and blocks another capture',
      () async {
    handler = (call) async {
      if (call.method == 'stop') {
        throw PlatformException(code: 'synthetic-stop-failure');
      }
      if (call.method == 'poll') {
        return {
          'session': (call.arguments as Map)['session'],
          'listening': true,
          'text': 'Synthetic private phrase',
          'final': true,
        };
      }
      return true;
    };
    expect(await input.startRecording(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(await input.stopRecording(), isEmpty);
    expect(await input.startRecording(), isFalse);
    await expectLater(
        input.shutdownForDataWipe(), throwsA(isA<PlatformException>()));
  });

  group('listening language', () {
    late String? language;
    late NeuraLocalSpeechInput spoken;

    setUp(() {
      language = 'es';
      spoken = NeuraLocalSpeechInput(
        foreground: () => foreground,
        requestPermission: () async => granted,
        language: () => language,
      );
    });

    tearDown(() async => spoken.dispose());

    test('asks the engine for the chosen language and reports it', () async {
      final received = spoken.finalPhraseStream.first;
      handler = (call) async {
        if (call.method != 'poll') return true;
        return {
          'session': (call.arguments as Map)['session'],
          'listening': true,
          'text': 'Hola, ¿cómo estás?',
          'final': true,
          'language': 'es',
        };
      };
      expect(await spoken.startRecording(), isTrue);
      expect(calls[0].arguments, {'language': 'es'});
      expect((calls[1].arguments as Map)['language'], 'es');
      expect(await received.timeout(const Duration(seconds: 5)),
          'Hola, ¿cómo estás?');
      expect(spoken.heardLanguage, 'es');
      await spoken.stopRecording();
    });

    test('automatic keeps the original argument-free calls', () async {
      language = null;
      expect(await spoken.startRecording(), isTrue);
      expect(calls[0].arguments, isNull);
      expect((calls[1].arguments as Map).containsKey('language'), isFalse);
      await spoken.stopRecording();
    });

    test('a missing language engine is named, never widened', () async {
      language = 'it';
      handler = (call) async => call.method == 'isAvailable' ? false : null;
      expect(await spoken.startRecording(), isFalse);
      expect(spoken.lastFailure, 'no_language_engine');
      expect(spoken.requestedLanguage, NeuraLanguage.it);
      expect(calls.map((c) => c.method), ['isAvailable']);
    });

    test('a missing on-device language pack says so', () async {
      handler = (call) async {
        if (call.method != 'poll') return true;
        return {
          'session': (call.arguments as Map)['session'],
          'listening': false,
          'text': '',
          'final': false,
          'languageUnavailable': true,
        };
      };
      final status = spoken.statusStream.first;
      expect(await spoken.startRecording(), isTrue);
      expect(
        await status.timeout(const Duration(seconds: 5)),
        NeuraLocalSpeechInput.languageUnavailable(NeuraLanguage.es),
      );
      expect(spoken.isListening, isFalse);
    });

    test('an unknown reported language is ignored', () async {
      final received = spoken.finalPhraseStream.first;
      handler = (call) async {
        if (call.method != 'poll') return true;
        return {
          'session': (call.arguments as Map)['session'],
          'listening': true,
          'text': 'Konnichiwa',
          'final': true,
          'language': 'ja',
        };
      };
      expect(await spoken.startRecording(), isTrue);
      await received.timeout(const Duration(seconds: 5));
      expect(spoken.heardLanguage, isNull);
      await spoken.stopRecording();
    });
  });
}
