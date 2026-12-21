import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/startup/neura_error_pipeline.dart';

void main() {
  test('offline editor rejects oversized ASCII and multibyte pastes', () {
    const formatter = NeuraOllamaTextInputFormatter();
    const old = TextEditingValue(text: 'short draft');
    for (final text in ['x' * 1501, '🧠' * 376, 'x${'\u0301' * 750}']) {
      expect(
        formatter.formatEditUpdate(old, TextEditingValue(text: text)),
        old,
      );
    }
    final accepted = TextEditingValue(text: 'x' * 1500);
    expect(formatter.formatEditUpdate(old, accepted), accepted);
  });

  test(
    'visible offline transcript evicts old text by count and UTF-8 bytes',
    () {
      final messages = List.generate(20, (index) => 'turn $index');
      expect(NeuraOllamaChat.firstRetainedVisibleMessage(messages), 4);
      final multibyte = [
        '🧠' * 2000,
        '🧠' * 2000,
        'latest question',
        'latest reply',
      ];
      final first = NeuraOllamaChat.firstRetainedVisibleMessage(multibyte);
      expect(first, 0);
      multibyte.insert(0, 'older text' * 100);
      expect(NeuraOllamaChat.firstRetainedVisibleMessage(multibyte), 1);
      expect(NeuraOllamaChat.firstRetainedVisibleMessage([]), 0);
    },
  );

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('neura/engine_synthetic_session');
  late ValueNotifier<bool> safe;
  late ValueNotifier<bool> restart;
  late ValueNotifier<NeuraFatalError?> recovery;
  late List<MethodCall> calls;
  late NeuraOllamaChat chat;
  var elapsed = Duration.zero;

  Future<String> reply(NeuraGenerationCancel cancel) => chat.reply(
        system: 'Neura charter',
        messages: [
          {'role': 'user', 'content': 'Hello'},
        ],
        cancel: cancel,
      );

  setUp(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    safe = ValueNotifier(false);
    restart = ValueNotifier(false);
    recovery = ValueNotifier(null);
    calls = [];
    elapsed = Duration.zero;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return switch (call.method) {
        'beginOllama' => 1,
        'pollOllama' => "Hi, I'm Neura.",
        _ => null,
      };
    });
    chat = NeuraOllamaChat(
      safeMode: safe,
      restartRequired: restart,
      recovery: recovery,
      supported: true,
      monotonicNow: () => elapsed,
    );
  });
  tearDown(() {
    chat.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    safe.dispose();
    restart.dispose();
    recovery.dispose();
  });

  testWidgets('explicit local chat forwards only charter and visible text', (
    tester,
  ) async {
    expect(calls, isEmpty);
    expect(await reply(NeuraGenerationCancel('one')), "Hi, I'm Neura.");
    final request =
        jsonDecode(calls.first.arguments as String) as Map<String, dynamic>;
    expect(request.keys.toSet(), {'system', 'messages'});
    expect(request['system'], 'Neura charter');
    expect(calls.map((c) => c.method), [
      'beginOllama',
      'pollOllama',
      'cancelOllama',
    ]);
  });

  testWidgets('streamed partials are reported as growing prefixes', (
    tester,
  ) async {
    final snapshots = ['', 'Hi', 'Hi', "Hi, I'm"];
    var polls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'beginOllama':
          return 3;
        case 'pollOllama':
          return polls++ < snapshots.length ? null : "Hi, I'm Neura.";
        case 'peekOllama':
          expect(call.arguments, 3);
          final text = snapshots[polls - 1];
          return text.isEmpty ? null : text;
      }
      return null;
    });
    final seen = <String>[];
    final text = await tester.runAsync(
      () => chat.reply(
        system: 'Neura charter',
        messages: [
          {'role': 'user', 'content': 'Hello'},
        ],
        cancel: NeuraGenerationCancel('stream'),
        onPartial: seen.add,
      ),
    );
    expect(text, "Hi, I'm Neura.");
    // Unchanged snapshots are not re-reported.
    expect(seen, ['Hi', "Hi, I'm"]);
    expect(calls.last.method, 'cancelOllama');
  });

  testWidgets('older runner without peek still returns the full reply', (
    tester,
  ) async {
    var polls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'beginOllama') return 4;
      if (call.method == 'pollOllama') return polls++ < 2 ? null : 'Done.';
      if (call.method == 'peekOllama') throw MissingPluginException();
      return null;
    });
    final seen = <String>[];
    final text = await tester.runAsync(
      () => chat.reply(
        system: 'Neura charter',
        messages: [
          {'role': 'user', 'content': 'Hello'},
        ],
        cancel: NeuraGenerationCancel('legacy'),
        onPartial: seen.add,
      ),
    );
    expect(text, 'Done.');
    expect(seen, isEmpty);
    expect(calls.where((c) => c.method == 'peekOllama'), hasLength(1));
  });

  Map<String, dynamic> nativeTiming({int outcome = 1}) => {
        'version': 1,
        'outcome': outcome,
        'preflightUs': 20000,
        'inferenceUs': 100000,
        'deliveryUs': outcome == 1 ? 25000 : null,
        'cancellationUs': outcome == 3 ? 15000 : null,
        'totalUs': 145000,
      };

  testWidgets('synthetic timings separate phases and include final delivery', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'beginOllama':
          elapsed = const Duration(milliseconds: 5);
          return 7;
        case 'pollOllama':
          elapsed = const Duration(milliseconds: 150);
          return 'Synthetic answer';
        case 'cancelOllama':
          elapsed = const Duration(milliseconds: 165);
          return null;
        case 'readOllamaTiming':
          return nativeTiming();
      }
      return null;
    });
    expect(await chat.readLatency(), isNull);
    await reply(NeuraGenerationCancel('synthetic'));
    // Reading is explicit; response completion adds no monitoring calls.
    expect(calls.map((c) => c.method), [
      'beginOllama',
      'pollOllama',
      'cancelOllama',
    ]);
    final timing = (await chat.readLatency())!;
    expect(timing.outcome, NeuraOllamaLatencyOutcome.delivered);
    expect(timing.preflight, const Duration(milliseconds: 20));
    expect(timing.inference, const Duration(milliseconds: 100));
    expect(timing.delivery, const Duration(milliseconds: 25));
    expect(timing.total, const Duration(milliseconds: 165));
    expect(timing.nativeTotal, const Duration(milliseconds: 145));
    expect(timing.cancellation, isNull);
    chat.clearLatency();
    expect(await chat.readLatency(), isNull);
  });

  testWidgets(
    'synthetic cancellation includes delayed native start and cleanup',
    (tester) async {
      final start = Completer<int>();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'beginOllama') return start.future;
        if (call.method == 'cancelOllama') {
          elapsed = const Duration(milliseconds: 85);
        }
        if (call.method == 'readOllamaTiming') return nativeTiming(outcome: 3);
        return null;
      });
      final cancel = NeuraGenerationCancel('cancel-timing');
      final expected = expectLater(
        reply(cancel),
        throwsA(isA<NeuraGenerationCancelled>()),
      );
      await tester.pump();
      elapsed = const Duration(milliseconds: 50);
      cancel.cancel();
      await tester.pump();
      elapsed = const Duration(milliseconds: 80);
      start.complete(8);
      await tester.pump();
      await expected;
      final timing = (await chat.readLatency())!;
      expect(timing.outcome, NeuraOllamaLatencyOutcome.cancelled);
      expect(timing.total, const Duration(milliseconds: 85));
      expect(timing.cancellation, const Duration(milliseconds: 35));
      expect(timing.nativeCancellation, const Duration(milliseconds: 15));
      expect(timing.delivery, isNull);
      expect(calls.where((call) => call.method == 'pollOllama'), isEmpty);
    },
  );

  for (final reason in ['background', 'safe', 'recovery', 'dispose', 'clear']) {
    testWidgets('$reason clears timing and suppresses a pending timing read', (
      tester,
    ) async {
      final pending = Completer<Map<String, dynamic>>();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'beginOllama') return 9;
        if (call.method == 'pollOllama') return 'Synthetic answer';
        if (call.method == 'readOllamaTiming') return pending.future;
        return null;
      });
      await reply(NeuraGenerationCancel('before-clear'));
      final read = chat.readLatency();
      await tester.pump();
      switch (reason) {
        case 'background':
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          break;
        case 'safe':
          safe.value = true;
          break;
        case 'recovery':
          recovery.value = const NeuraFatalError(
            source: 'synthetic',
            phase: 'runtime',
          );
          break;
        case 'dispose':
          chat.dispose();
          break;
        case 'clear':
          chat.clearLatency();
          break;
      }
      pending.complete(nativeTiming());
      await tester.pump();
      expect(await read, isNull);
      expect(await chat.readLatency(), isNull);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(await chat.readLatency(), isNull);
    });
  }

  testWidgets('timing rejects unexpected fields and daemon text', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'beginOllama') return 10;
      if (call.method == 'pollOllama') return 'Synthetic answer';
      if (call.method == 'readOllamaTiming') {
        return {...nativeTiming(), 'prompt': 'must never reach a receipt'};
      }
      return null;
    });
    await reply(NeuraGenerationCancel('schema'));
    expect(await chat.readLatency(), isNull);
  });

  testWidgets('cancellation during final delivery suppresses the reply', (
    tester,
  ) async {
    final cleanup = Completer<void>();
    final cancel = NeuraGenerationCancel('delivery-race');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'beginOllama') return 11;
      if (call.method == 'pollOllama') return 'Must be discarded';
      if (call.method == 'cancelOllama') await cleanup.future;
      return null;
    });
    final expected = expectLater(
      reply(cancel),
      throwsA(isA<NeuraGenerationCancelled>()),
    );
    await tester.pump();
    cancel.cancel();
    cleanup.complete();
    await tester.pump();
    await expected;
  });

  testWidgets('a marked reply survives losing focus but not hiding the window',
      (tester) async {
    for (final hide in [false, true]) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final poll = Completer<String?>();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'beginOllama') return 9;
        if (call.method == 'pollOllama') return poll.future;
        return null;
      });
      final result = reply(
          NeuraGenerationCancel('focus-$hide', finishWhenUnfocused: true));
      final expected = expectLater(
          result,
          hide
              ? throwsA(isA<NeuraGenerationCancelled>())
              : completion('Synthetic answer'));
      await tester.pump();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      if (hide) {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      }
      poll.complete('Synthetic answer');
      await tester.pump();
      await expected;
    }
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  // PR #322 supplemental cases. All native calls use the mocked channel.
  for (final terminal in ['hidden', 'paused', 'detached', 'safe', 'revoke']) {
    testWidgets('322 marked reply rejects late start after $terminal',
        (tester) async {
      final lateStart322 = Completer<int>();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        calls.add(call);
        if (call.method == 'beginOllama') return lateStart322.future;
        return null;
      });
      final token =
          NeuraGenerationCancel('322-$terminal', finishWhenUnfocused: true);
      final expected =
          expectLater(reply(token), throwsA(isA<NeuraGenerationCancelled>()));
      await tester.pump();
      expect(calls.where((c) => c.method == 'beginOllama'), hasLength(1));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      switch (terminal) {
        case 'hidden':
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          break;
        case 'paused':
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          break;
        case 'detached':
          binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
          break;
        case 'safe':
          safe.value = true;
          break;
        case 'revoke':
          // Token-level stand-in; not an actual permission-service test.
          token.cancel();
          break;
      }
      lateStart322.complete(42);
      await tester.pump();
      await expected;
      expect(calls.where((c) => c.method == 'pollOllama'), isEmpty);
      expect(
          calls.where((c) => c.method == 'cancelOllama' && c.arguments == 42),
          isNotEmpty);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  }

  testWidgets('322 opted-in late start survives inactive and returns once',
      (tester) async {
    final lateStart322 = Completer<int>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      if (call.method == 'beginOllama') return lateStart322.future;
      if (call.method == 'pollOllama') return 'Synthetic focus answer.';
      return null;
    });
    final token =
        NeuraGenerationCancel('322-allowed', finishWhenUnfocused: true);
    final expected =
        expectLater(reply(token), completion('Synthetic focus answer.'));
    await tester.pump();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    lateStart322.complete(42);
    await tester.pump();
    await expected;
    expect(calls.where((c) => c.method == 'beginOllama'), hasLength(1));
    expect(calls.where((c) => c.method == 'pollOllama'), hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  for (final reason in ['cancel', 'background', 'safe', 'dispose']) {
    testWidgets('$reason discards a late native start and cancels its id', (
      tester,
    ) async {
      final lateStart = Completer<int>();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'beginOllama') return lateStart.future;
        return null;
      });
      final cancel = NeuraGenerationCancel(reason);
      final result = reply(cancel);
      final expected = expectLater(
        result,
        throwsA(isA<NeuraGenerationCancelled>()),
      );
      await tester.pump();
      switch (reason) {
        case 'cancel':
          cancel.cancel();
          break;
        case 'background':
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          break;
        case 'safe':
          safe.value = true;
          break;
        case 'dispose':
          chat.dispose();
          break;
      }
      lateStart.complete(42);
      await tester.pump();
      await expected;
      expect(calls.where((c) => c.method == 'pollOllama'), isEmpty);
      expect(
        calls
            .where((c) => c.method == 'cancelOllama')
            .every((c) => c.arguments == 42),
        isTrue,
      );
      expect(calls.where((c) => c.method == 'cancelOllama'), isNotEmpty);
    });
  }

  testWidgets('Safe Mode remains blocked after it clears', (tester) async {
    safe.value = true;
    await tester.pump();
    safe.value = false;
    await expectLater(reply(NeuraGenerationCancel('two')), throwsStateError);
    expect(calls.where((c) => c.method == 'beginOllama'), isEmpty);
    expect(calls.where((c) => c.method == 'blockOllama'), hasLength(1));
  });

  testWidgets('cancellation suppresses an already pending native reply', (
    tester,
  ) async {
    final lateReply = Completer<String>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'beginOllama') return 9;
      if (call.method == 'pollOllama') return lateReply.future;
      return null;
    });
    final cancel = NeuraGenerationCancel('late-poll');
    final result = reply(cancel);
    final expected = expectLater(
      result,
      throwsA(isA<NeuraGenerationCancelled>()),
    );
    await tester.pump();
    expect(calls.where((c) => c.method == 'pollOllama'), hasLength(1));
    cancel.cancel();
    lateReply.complete('Stale answer');
    await tester.pump();
    await expected;
    expect(calls.where((c) => c.method == 'cancelOllama'), isNotEmpty);
  });

  testWidgets(
    'failed local inference reports a fixed error with no cloud call',
    (tester) async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        throw PlatformException(
          code: 'failed',
          message: 'private daemon error',
        );
      });
      await expectLater(
        reply(NeuraGenerationCancel('three')),
        throwsA(
          predicate(
            (e) =>
                e is StateError &&
                e.toString().contains('No cloud request') &&
                !e.toString().contains('private daemon error'),
          ),
        ),
      );
      expect(calls.map((c) => c.method), ['beginOllama']);
    },
  );

  Map<String, int> readiness({
    int daemon = 1,
    int version = 1,
    int model = 1,
    int memory = 1,
    int total = 8192,
    int available = 4096,
  }) =>
      {
        'version': 1,
        'daemon': daemon,
        'daemonVersion': version,
        'model': model,
        'memory': memory,
        'totalMiB': total,
        'availableMiB': available,
      };

  testWidgets('readiness is explicit metadata only with no prompt or audio', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'beginOllamaReadiness') {
        expect(call.arguments, isNull);
        return 20;
      }
      if (call.method == 'pollOllamaReadiness') return readiness();
      return null;
    });
    expect(calls, isEmpty);
    final report = await chat.checkReadiness(
      cancel: NeuraGenerationCancel('check'),
    );
    expect(report.ready, isTrue);
    expect(report.memory!.availableMiB, 4096);
    expect(report.model, NeuraOllamaModelReadiness.verified);
    expect(calls.map((c) => c.method), [
      'beginOllamaReadiness',
      'pollOllamaReadiness',
      'cancelOllama',
    ]);
  });

  test(
      'readiness reports independent failures and rejects inconsistent native data',
      () {
    for (final values in [
      readiness(daemon: 2, version: 0, model: 0),
      readiness(version: 2, model: 0),
      for (var model = 2; model <= 6; model++) readiness(model: model),
      readiness(memory: 2, available: 3583),
      readiness(memory: 2, total: 7167),
      readiness(memory: 0, total: 0, available: 0),
    ]) {
      expect(NeuraOllamaReadiness.fromNative(values)!.ready, isFalse);
    }
    for (final values in <Map<String, dynamic>>[
      {...readiness(), 'daemonText': 'synthetic untrusted metadata'},
      readiness()..remove('model'),
      {...readiness(), 'model': '1'},
      {...readiness(), 'model': 7},
      readiness(daemon: 2),
      readiness(version: 0),
      readiness(model: 0),
      readiness(memory: 1, available: 3583),
      readiness(memory: 2),
      readiness(memory: 0),
      readiness(available: 9000),
    ]) {
      expect(NeuraOllamaReadiness.fromNative(values), isNull);
    }
  });

  testWidgets(
    'readiness failure stays content-free and never starts inference',
    (tester) async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'beginOllamaReadiness') return 21;
        if (call.method == 'pollOllamaReadiness') {
          throw PlatformException(
            code: 'timeout',
            message: 'synthetic private daemon text',
          );
        }
        return null;
      });
      await expectLater(
        chat.checkReadiness(cancel: NeuraGenerationCancel('failure')),
        throwsA(
          predicate(
            (e) =>
                e is StateError &&
                e.message.toString().contains('timed out') &&
                !e.message.toString().contains('synthetic private'),
          ),
        ),
      );
      expect(calls.map((c) => c.method), [
        'beginOllamaReadiness',
        'pollOllamaReadiness',
        'cancelOllama',
      ]);
    },
  );

  for (final reason in [
    'cancel',
    'background',
    'safe',
    'recovery',
    'restart',
    'dispose',
  ]) {
    testWidgets(
      '$reason revokes a late readiness start without polling or restarting',
      (tester) async {
        final pending = Completer<int>();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'beginOllamaReadiness') return pending.future;
          return null;
        });
        final cancel = NeuraGenerationCancel('readiness-$reason');
        final expected = expectLater(
          chat.checkReadiness(cancel: cancel),
          throwsA(isA<NeuraGenerationCancelled>()),
        );
        await tester.pump();
        switch (reason) {
          case 'cancel':
            cancel.cancel();
            break;
          case 'background':
            binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
            break;
          case 'safe':
            safe.value = true;
            break;
          case 'recovery':
            recovery.value = const NeuraFatalError(
              source: 'synthetic',
              phase: 'runtime',
            );
            break;
          case 'restart':
            restart.value = true;
            break;
          case 'dispose':
            chat.dispose();
            break;
        }
        pending.complete(22);
        await tester.pump();
        await expected;
        expect(calls.where((c) => c.method == 'pollOllamaReadiness'), isEmpty);
        expect(
          calls.where((c) => c.method == 'cancelOllama' && c.arguments == 22),
          isNotEmpty,
        );
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(
          calls.where((c) => c.method == 'beginOllamaReadiness'),
          hasLength(1),
        );
      },
    );
  }

  testWidgets('Safe Mode readiness block is latched until restart', (
    tester,
  ) async {
    safe.value = true;
    safe.value = false;
    await expectLater(
      chat.checkReadiness(cancel: NeuraGenerationCancel('blocked')),
      throwsStateError,
    );
    expect(calls.where((c) => c.method == 'beginOllamaReadiness'), isEmpty);
  });

  testWidgets('readiness rejects unsupported platforms without native calls', (
    tester,
  ) async {
    final unsupported = NeuraOllamaChat(
      supported: false,
      safeMode: safe,
      recovery: recovery,
    );
    await expectLater(
      unsupported.checkReadiness(cancel: NeuraGenerationCancel('platform')),
      throwsStateError,
    );
    expect(calls, isEmpty);
    unsupported.dispose();
  });

  for (final duringCleanup in [false, true]) {
    testWidgets(
      'cancel suppresses readiness during ${duringCleanup ? 'cleanup' : 'poll'}',
      (tester) async {
        final poll = Completer<Map<String, int>>();
        final cleanup = Completer<void>();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'beginOllamaReadiness') return 23;
          if (call.method == 'pollOllamaReadiness') return poll.future;
          if (call.method == 'cancelOllama' && duringCleanup) {
            await cleanup.future;
          }
          return null;
        });
        final cancel = NeuraGenerationCancel('delivery');
        final expected = expectLater(
          chat.checkReadiness(cancel: cancel),
          throwsA(isA<NeuraGenerationCancelled>()),
        );
        await tester.pump();
        if (duringCleanup) {
          poll.complete(readiness());
          await tester.pump();
          expect(calls.last.method, 'cancelOllama');
        }
        cancel.cancel();
        if (!duringCleanup) poll.complete(readiness());
        cleanup.complete();
        await tester.pump();
        await expected;
        expect(calls.where((c) => c.method == 'beginOllama'), isEmpty);
      },
    );
  }

  testWidgets('a warm-up sends only the charter and tools, never turns', (
    tester,
  ) async {
    await tester.runAsync(() => chat.warm(
          system: 'Neura charter',
          tools: [
            {'name': 'log_mood_entry', 'description': 'd', 'parameters': {}},
          ],
        ));
    final request =
        jsonDecode(calls.first.arguments as String) as Map<String, dynamic>;
    expect(request.keys.toSet(), {'system', 'warm', 'tools'});
    expect(request['warm'], true);
    expect(request['system'], 'Neura charter');
    // The latency readout keeps describing conversational replies only.
    expect(await chat.readLatency(), isNull);
  });

  testWidgets('a readiness check stops a running warm-up instead of failing',
      (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return switch (call.method) {
        'beginOllama' => 1,
        'beginOllamaReadiness' => 2,
        // The warm-up never finishes by itself.
        _ => null,
      };
    });
    await tester.runAsync(() async {
      final warming = chat.warm(system: 'Neura charter');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final cancel = NeuraGenerationCancel('check');
      // Offline controls use their own instance.
      final controls = NeuraOllamaChat(
        supported: true,
        safeMode: safe,
        restartRequired: restart,
        recovery: recovery,
      );
      addTearDown(controls.dispose);
      final check = controls
          .checkReadiness(cancel: cancel)
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(await warming.timeout(const Duration(seconds: 2)), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      cancel.cancel();
      await check.timeout(const Duration(seconds: 2));
    });
    final methods = calls.map((c) => c.method).toList();
    expect(methods, contains('beginOllamaReadiness'));
    expect(methods.indexOf('cancelOllama'),
        lessThan(methods.indexOf('beginOllamaReadiness')));
  });

  testWidgets('a warm-up for another room replaces the running one',
      (tester) async {
    var id = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'beginOllama') return ++id;
      // Only the second warm-up ever finishes.
      if (call.method == 'pollOllama' && call.arguments == 2) return 'Hi';
      return null;
    });
    await tester.runAsync(() async {
      final first = chat.warm(system: 'First room');
      final same = chat.warm(system: 'First room');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(id, 1);
      final second = chat.warm(system: 'Second room');
      expect(await first.timeout(const Duration(seconds: 2)), isFalse);
      expect(await same.timeout(const Duration(seconds: 2)), isFalse);
      expect(await second.timeout(const Duration(seconds: 2)), isTrue);
    });
    expect(id, 2);
  });

  testWidgets('a failing warm-up is silent', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      throw PlatformException(code: 'local_unavailable');
    });
    await tester.runAsync(() => chat.warm(system: 'Neura charter'));
    expect(calls.map((c) => c.method), contains('beginOllama'));
  });

  testWidgets('a warm-up is skipped in Safe Mode', (tester) async {
    safe.value = true;
    await tester.runAsync(() => chat.warm(system: 'Neura charter'));
    expect(calls.where((c) => c.method == 'beginOllama'), isEmpty);
  });

  testWidgets('a spoken reply forwards its shorter token cap', (tester) async {
    await chat.reply(
      system: 'Neura charter',
      messages: [
        {'role': 'user', 'content': 'Hello'},
      ],
      cancel: NeuraGenerationCancel('spoken'),
      maxTokens: NeuraOllamaChat.spokenMaxTokens,
    );
    final request =
        jsonDecode(calls.first.arguments as String) as Map<String, dynamic>;
    expect(request['max_tokens'], NeuraOllamaChat.spokenMaxTokens);
    expect(request.containsKey('warm'), isFalse);
  });

  testWidgets('a reply sent during a warm-up waits instead of cancelling it', (
    tester,
  ) async {
    var nextId = 0;
    var warmDone = false;
    final begins = <Map<String, dynamic>>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'beginOllama':
          begins.add(
            jsonDecode(call.arguments as String) as Map<String, dynamic>,
          );
          return ++nextId;
        case 'pollOllama':
          if (call.arguments == 1) return warmDone ? 'Hi' : null;
          return 'Real reply.';
      }
      return null;
    });
    await tester.runAsync(() async {
      final warming = chat.warm(system: 'Neura charter');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final answer = reply(NeuraGenerationCancel('real'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      // The reply has not started a second native request or cancelled the
      // warm-up while it is still loading.
      expect(begins, hasLength(1));
      expect(
        calls.where((c) => c.method == 'cancelOllama' && c.arguments == 1),
        isEmpty,
      );
      warmDone = true;
      await warming;
      expect(await answer, 'Real reply.');
    });
    expect(begins, hasLength(2));
    expect(begins.first['warm'], true);
    expect(begins.last['messages'], isNotEmpty);
  });

  testWidgets('cancelling a reply that waits on a warm-up stops waiting', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return call.method == 'beginOllama' ? 1 : null;
    });
    await tester.runAsync(() async {
      unawaited(chat.warm(system: 'Neura charter'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final cancel = NeuraGenerationCancel('stopped');
      final answer = reply(cancel);
      cancel.cancel();
      await expectLater(answer, throwsA(isA<NeuraGenerationCancelled>()));
      chat.dispose();
    });
  });
}
