import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_offline_budget.dart';
import 'package:neuro_companion/services/neura_offline_model_install.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/startup/neura_error_pipeline.dart';
import 'package:neuro_companion/widgets/neura_offline_controls.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neura/engine_synthetic_session');
  late List<MethodCall> calls;
  late int model;
  late List<Map<String, int>> installSteps;
  late bool cancelled;

  Map<String, int> step(int phase, int done, int total, [int failure = 0]) =>
      {'phase': phase, 'completed': done, 'total': total, 'failure': failure};

  setUp(() {
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    NeuraErrorPipeline.instance.clearFatalError();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    calls = [];
    model = 2;
    cancelled = false;
    installSteps = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'beginOllamaReadiness':
          return 1;
        case 'pollOllamaReadiness':
          return {
            'version': 1,
            'daemon': 1,
            'daemonVersion': 1,
            'model': model,
            'memory': 1,
            'totalMiB': 8192,
            'availableMiB': 4096,
          };
        case 'beginOllamaInstall':
          return 7;
        case 'cancelOllamaInstall':
          cancelled = true;
          return null;
        case 'pollOllamaInstall':
          if (cancelled) return step(5, 1, 10);
          if (installSteps.length > 1) return installSteps.removeAt(0);
          return installSteps.first;
      }
      return null;
    });
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    SafeBoot.instance.safeMode.value = false;
  });

  Future<void> open(WidgetTester tester) async {
    final adapter = NeuraOllamaChat(supported: true);
    addTearDown(adapter.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: NeuraOfflineControls(
          budget: NeuraOfflineBudget.compact,
          readiness: adapter,
          installer: NeuraOfflineModelInstaller(
            pollInterval: const Duration(milliseconds: 10),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Check offline readiness'));
    await tester.tap(find.text('Check offline readiness'));
    await tester.pumpAndSettle();
  }

  Future<void> pressInstall(WidgetTester tester,
      {required bool confirm}) async {
    await tester.ensureVisible(find.text('Install qwen3:4b-instruct'));
    await tester.tap(find.text('Install qwen3:4b-instruct'));
    await tester.pumpAndSettle();
    expect(find.text('Install the offline model?'), findsOneWidget);
    await tester.tap(
      find.text(confirm ? 'Download and install' : 'Cancel').last,
    );
    await tester.pump();
  }

  Future<void> run(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  testWidgets('install is offered only for a missing model, never on its own', (
    tester,
  ) async {
    model = 1;
    await open(tester);
    expect(find.text('Install qwen3:4b-instruct'), findsNothing);
    expect(calls.where((c) => c.method == 'beginOllamaInstall'), isEmpty);
    await tester.pumpWidget(const SizedBox());

    model = 2;
    await open(tester);
    expect(find.text('Install qwen3:4b-instruct'), findsOneWidget);
    expect(calls.where((c) => c.method == 'beginOllamaInstall'), isEmpty);

    await pressInstall(tester, confirm: false);
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'beginOllamaInstall'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a confirmed install shows progress then re-checks readiness', (
    tester,
  ) async {
    installSteps = [
      step(1, 1000000000, 2500000000),
      step(2, 10, 10),
      step(3, 10, 10),
    ];
    await open(tester);
    await pressInstall(tester, confirm: true);
    await tester.pump(const Duration(milliseconds: 5));
    expect(find.text('Downloading… 40% of 2.5 GB'), findsOneWidget);
    model = 1;
    await run(tester);
    await tester.pumpAndSettle();
    expect(
      calls.where((c) => c.method == 'beginOllamaInstall').single.arguments,
      0,
    );
    expect(
      calls.where((c) => c.method == 'beginOllamaReadiness'),
      hasLength(2),
    );
    expect(
      find.text('Offline prerequisites met at this moment.'),
      findsOneWidget,
    );
    expect(find.textContaining('Installed and verified'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a download that is not the reviewed model is reported', (
    tester,
  ) async {
    installSteps = [step(4, 10, 10, 4)];
    await open(tester);
    await pressInstall(tester, confirm: true);
    await run(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('not the reviewed model'), findsOneWidget);
    expect(
      calls.where((c) => c.method == 'beginOllamaReadiness'),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final reason in ['button', 'safe', 'close']) {
    testWidgets('$reason cancels a running download', (tester) async {
      installSteps = [step(1, 1, 10)];
      await open(tester);
      await pressInstall(tester, confirm: true);
      await run(tester);
      switch (reason) {
        case 'button':
          await tester.tap(find.text('Cancel download'));
        case 'safe':
          SafeBoot.instance.safeMode.value = true;
        case 'close':
          await tester.pumpWidget(const SizedBox());
      }
      await run(tester);
      expect(
        calls.where((c) => c.method == 'cancelOllamaInstall'),
        hasLength(1),
      );
      if (reason == 'button') {
        expect(find.textContaining('Download cancelled'), findsOneWidget);
      }
      if (reason == 'safe') {
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Install qwen3:4b-instruct'),
              )
              .onPressed,
          isNull,
        );
      }
      await tester.pumpWidget(const SizedBox());
      await run(tester);
    });
  }

  test('a malformed snapshot ends the install as failed', () async {
    installSteps = [
      {'phase': 9, 'completed': 0, 'total': 0, 'failure': 0},
    ];
    final result = await NeuraOfflineModelInstaller(
      pollInterval: Duration.zero,
    ).install(cancel: NeuraGenerationCancel('t'));
    expect(result.phase, NeuraModelInstallPhase.failed);
  });
}
