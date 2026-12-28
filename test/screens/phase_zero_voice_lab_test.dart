import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_voice_pack.dart';
import 'package:neuro_companion/src/modules/voice/voice_lab_screen.dart';
import 'package:record/record.dart';

import '../helpers/controlled_recorder.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledRecorder fake;
  late NeuraVoicePack voice;
  late RecordPlatform original;
  setUp(() {
    fake = ControlledRecorder();
    original = RecordPlatform.instance;
    RecordPlatform.instance = fake;
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
  });
  tearDown(() {
    RecordPlatform.instance = original;
  });

  Future<void> open(WidgetTester tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    voice = NeuraVoicePack.forTesting();
    await tester
        .pumpWidget(MaterialApp(home: VoiceLabScreen.forTesting(voice)));
    await tester.pump();
  }

  // The recorder package bridges real stream cancellations and fake frame
  // callbacks. Drain both queues without advancing the shutdown deadline.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(drainRecorderEvents);
      await tester.pump();
    }
    expect(fake.live, isEmpty);
    final disposed = voice.dispose();
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(drainRecorderEvents);
      await tester.pump();
    }
    await disposed;
  }

  testWidgets(
      'Voice Lab shows active capture only after an accepted start and releases on exit',
      (tester) async {
    fake.granted = false;
    await open(tester);
    await tester.tap(find.byTooltip('Start mic'));
    await tester.pumpAndSettle();
    expect(fake.live, isEmpty);
    expect(find.byTooltip('Start mic'), findsOneWidget);
    fake.granted = true;
    await tester.tap(find.byTooltip('Start mic'));
    await tester.pumpAndSettle();
    expect(fake.live, hasLength(1));
    expect(find.byTooltip('Stop mic'), findsOneWidget);
    await close(tester);
    expect(voice.microphoneActive, isFalse);
    expect(fake.live, isEmpty, reason: 'Stop calls ${fake.stopCalls.length}');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Stop audio invalidates a pending permission even if approval arrives later',
      (tester) async {
    await open(tester);
    final before = fake.starts;
    final permissions = fake.permissions;
    fake.permissionGate = Completer<bool>();
    await tester.tap(find.byTooltip('Start mic'));
    await tester.pump();
    expect(fake.permissions, permissions + 1);
    await tester.tap(find.byTooltip('Stop audio'));
    await tester.pump();
    fake.permissionGate!.complete(true);
    fake.permissionGate = null;
    await tester.pumpAndSettle();
    expect(fake.starts, before);
    expect(fake.live, isEmpty);
    expect(find.byTooltip('Start mic'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
      'Safe Mode blocks Voice Lab capture and clearing it never auto-starts',
      (tester) async {
    await open(tester);
    final before = fake.starts;
    SafeBoot.instance.safeMode.value = true;
    await tester.tap(find.byTooltip('Start mic'));
    await tester.pumpAndSettle();
    SafeBoot.instance.safeMode.value = false;
    await tester.pump();
    expect(fake.starts, before);
    expect(fake.live, isEmpty);
    expect(find.byTooltip('Start mic'), findsOneWidget);
    await close(tester);
  });
}
