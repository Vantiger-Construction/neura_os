import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/avatar/avatar_controller.dart';
import 'package:neuro_companion/avatar/avatar_orchestrator.dart';
import 'package:neuro_companion/avatar/avatar_reactive_ring.dart';
import 'package:neuro_companion/core/neura_event_bus.dart';
import 'package:neuro_companion/core/neura_events.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_local_speech_input.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neura/local_speech_input');

  group('local recognizer level', () {
    late List<Object?> levels;
    late ValueNotifier<double> micLevel;
    late NeuraLocalSpeechInput input;
    late StreamController<void> polled;

    setUp(() {
      SafeBoot.instance.safeMode.value = false;
      SafeBoot.instance.restartRequired.value = false;
      levels = [];
      micLevel = ValueNotifier<double>(0);
      polled = StreamController<void>.broadcast();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        if (call.method != 'poll') return true;
        final session = (call.arguments as Map)['session'];
        final level = levels.isEmpty ? null : levels.removeAt(0);
        scheduleMicrotask(() => polled.add(null));
        return {
          'session': session,
          'listening': true,
          'text': '',
          if (level != null) 'level': level,
        };
      });
      input = NeuraLocalSpeechInput(
        foreground: () => true,
        requestPermission: () async => true,
        micLevel: micLevel,
      );
    });

    tearDown(() async {
      await input.dispose();
      await polled.close();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    Future<void> nextPoll() =>
        polled.stream.first.timeout(const Duration(seconds: 3));

    test('forwards the level while listening and clears it on stop', () async {
      levels.addAll([0.6, 1.7]);
      expect(await input.startRecording(), isTrue);
      await nextPoll();
      expect(micLevel.value, 0.6);
      await nextPoll();
      expect(micLevel.value, 1.0, reason: 'clamped');

      await input.stopRecording();
      expect(micLevel.value, 0);
    });

    test('ignores levels that are not finite numbers', () async {
      levels.addAll([0.3, double.nan, 'loud']);
      expect(await input.startRecording(), isTrue);
      await nextPoll();
      await nextPoll();
      await nextPoll();
      expect(micLevel.value, 0.3);
    });
  });

  group('avatar orchestrator', () {
    test('follows the level, and rests it when listening ends', () async {
      final controller = AvatarController();
      final level = ValueNotifier<double>(0);
      final orchestrator = AvatarOrchestrator(
        controller: controller,
        bus: NeuraEventBus.I,
        micLevel: level,
      )..start();
      addTearDown(orchestrator.dispose);

      level.value = 0.45;
      expect(controller.numberInput(AvatarReactiveRing.micLevelInput), 0.45);

      NeuraEventBus.I.emit(const NeuraListeningEvent(false));
      await Future<void>.delayed(Duration.zero);
      expect(controller.numberInput(AvatarReactiveRing.micLevelInput), 0);

      orchestrator.dispose();
      level.value = 0.9;
      expect(controller.numberInput(AvatarReactiveRing.micLevelInput), 0,
          reason: 'a disposed orchestrator stops following');
    });

    test('ring and orchestrator agree on the input name', () {
      expect(
          AvatarOrchestrator.micLevelInput, AvatarReactiveRing.micLevelInput);
    });
  });
}
