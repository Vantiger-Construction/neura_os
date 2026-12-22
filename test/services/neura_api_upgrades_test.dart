import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:neuro_companion/neura_shell/app_map/neura_app_guide.dart';
import 'package:neuro_companion/persona/models/neura_character_charter.dart';
import 'package:neuro_companion/persona/services/neura_prompt_builder.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_cloud_transaction.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_llm_diagnostics.dart';
import 'package:neuro_companion/services/neura_model_stream.dart';
import 'package:neuro_companion/services/neura_model_types.dart';

class _Client extends http.BaseClient {
  _Client(this.events);
  final Stream<List<int>> events;
  http.Request? sent;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sent = request as http.Request;
    return http.StreamedResponse(events, 200);
  }
}

List<int> _frame(Map<String, dynamic> event) =>
    utf8.encode('data: ${jsonEncode(event)}\n\n');

NeuraCloudTransactionEnvelope _transaction() => NeuraCloudTransactionEnvelope(
      approvalId: 'approval-1',
      traceId: 'trace-1',
      idempotencyKey: 'idempotency-1',
      promptDigest:
          '0000000000000000000000000000000000000000000000000000000000000000',
      provider: NeuraModelProvider.anthropic,
      audience: NeuraCloudTransactionEnvelope.audienceFor(
        NeuraModelProvider.anthropic,
      ),
      retryCount: 0,
    );

Future<List<NeuraStreamEvent>> _run(
  _Client client, {
  String system = 'Be kind.',
  int cacheablePrefixChars = 0,
}) =>
    NeuraModelStreamTransport(
      NeuraModelProvider.anthropic,
      clientFactory: () => client,
    )
        .stream(
          apiKey: 'test-key',
          systemPrompt: system,
          messages: const [
            {'role': 'user', 'content': 'Hello'},
          ],
          tools: const [],
          cancel: NeuraGenerationCancel('test'),
          transaction: _transaction(),
          cacheablePrefixChars: cacheablePrefixChars,
        )
        .toList();

List<List<int>> _anthropicReply({
  required String stopReason,
  List<Map<String, dynamic>> extraBlocks = const [],
}) =>
    [
      _frame({
        'type': 'message_start',
        'message': {
          'model': 'claude-opus-5-5',
          'usage': {
            'input_tokens': 40,
            'cache_creation_input_tokens': 0,
            'cache_read_input_tokens': 1200,
            'output_tokens': 1,
          },
        },
      }),
      _frame({
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      }),
      _frame({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'Hi there'},
      }),
      _frame({'type': 'content_block_stop', 'index': 0}),
      for (final event in extraBlocks) _frame(event),
      _frame({
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': 85},
      }),
      _frame({'type': 'message_stop'}),
    ];

void main() {
  group('upgrade 1: token usage and cost meter', () {
    test('streamed usage merges message_start and message_delta', () async {
      final events = await _run(_Client(Stream.fromIterable(_anthropicReply(
        stopReason: 'end_turn',
      ))));
      final done = events.whereType<NeuraTurnComplete>().single;
      expect(done.usage.inputTokens, 40);
      expect(done.usage.cacheReadTokens, 1200);
      expect(done.usage.outputTokens, 85);
      expect(done.model, 'claude-opus-5-5');
      expect(done.stop, NeuraReplyStop.complete);
    });

    test('diagnostics accumulate tokens, cost and cache ratio', () {
      final diagnostics = NeuraLlmDiagnostics.instance..resetForTesting();
      diagnostics.recordUsage(
        NeuraModelProvider.anthropic,
        const NeuraTokenUsage(
          inputTokens: 1000000,
          outputTokens: 100000,
          cacheReadTokens: 1000000,
        ),
        model: 'claude-opus-5-5',
      );
      // $4 input + $2 output + $0.20 cache read.
      expect(diagnostics.estimatedCostUsd, closeTo(6.20, 1e-9));
      expect(diagnostics.cacheHitRatio, closeTo(0.5, 1e-9));
      final snapshot = diagnostics.snapshot();
      expect(snapshot['usage'], {
        'anthropic': {
          'input_tokens': 1000000,
          'output_tokens': 100000,
          'cache_write_tokens': 0,
          'cache_read_tokens': 1000000,
        },
      });
      expect(diagnostics.usageSummary(), contains('2.10M tokens'));
      expect(diagnostics.usageSummary(), contains('50% from cache'));
      diagnostics.resetAfterDataWipe();
      expect(diagnostics.totalUsage.isEmpty, isTrue);
      expect(diagnostics.estimatedCostUsd, 0);
    });

    test('OpenAI cached tokens are split out of input tokens', () {
      final usage = NeuraTokenUsage.fromOpenAi({
        'input_tokens': 500,
        'output_tokens': 20,
        'input_tokens_details': {'cached_tokens': 300},
      });
      expect(usage.inputTokens, 200);
      expect(usage.cacheReadTokens, 300);
      expect(usage.outputTokens, 20);
    });
  });

  group('upgrade 2: prompt caching of the stable prefix only', () {
    test('system becomes a cached stable block plus an uncached tail',
        () async {
      final client =
          _Client(Stream.fromIterable(_anthropicReply(stopReason: 'end_turn')));
      await _run(
        client,
        system: 'Charter text.\n\nMood: tired.',
        cacheablePrefixChars: 'Charter text.\n\n'.length,
      );
      final body = jsonDecode(client.sent!.body) as Map<String, dynamic>;
      expect(body['system'], [
        {
          'type': 'text',
          'text': 'Charter text.\n\n',
          'cache_control': {'type': 'ephemeral'},
        },
        {'type': 'text', 'text': 'Mood: tired.'},
      ]);
      expect(body['max_tokens'], kNeuraCloudChatMaxTokens);
      expect(
          client.sent!.headers['anthropic-version'], kNeuraAnthropicApiVersion);
      // The HTTP no-store guarantee is unchanged.
      expect(client.sent!.headers['cache-control'], 'no-store');
    });

    test('no prefix keeps the plain string system prompt', () {
      expect(
          NeuraModelStreamTransport.anthropicSystem('Be kind.', 0), 'Be kind.');
    });

    test('prompt builder prefix covers charter, personality and app guide only',
        () {
      const charter = NeuraCharacterCharter.systemPrompt;
      const personality = NeuraCharacterCharter.personality;
      final cloud = '$charter\n\n$personality\n\nMood: calm.\n\nMemory: x';
      expect(
        NeuraPromptBuilder.cacheablePrefixLength(cloud),
        '$charter\n\n$personality\n\n'.length,
      );
      final offline = '$charter\n\nMood: calm.';
      expect(
        NeuraPromptBuilder.cacheablePrefixLength(offline),
        '$charter\n\n'.length,
      );
      final guided = '$charter\n\n$personality\n\n${NeuraAppGuide.full}'
          '\n\nMood: calm.';
      expect(
        NeuraPromptBuilder.cacheablePrefixLength(guided),
        '$charter\n\n$personality\n\n${NeuraAppGuide.full}\n\n'.length,
      );
      expect(NeuraPromptBuilder.cacheablePrefixLength('Mood first.'), 0);
    });
  });

  group('upgrade 3: retryable in-stream errors', () {
    test('overloaded_error is typed and retryable, without provider text',
        () async {
      final client = _Client(Stream.value(_frame({
        'type': 'error',
        'error': {
          'type': 'overloaded_error',
          'message': 'secret provider detail',
        },
      })));
      final failure = await _run(client)
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(failure, isA<NeuraStreamFailure>());
      final stream = failure! as NeuraStreamFailure;
      expect(stream.kind, NeuraModelFailureKind.providerUnavailable);
      expect(stream.retryable, isTrue);
      expect(stream.errorType, 'overloaded_error');
      expect(stream.message, isNot(contains('secret')));
      expect(stream.message, contains('overloaded'));
    });

    test('envelope allows retries up to the attempt limit only', () {
      NeuraCloudTransactionEnvelope envelope(int retry) =>
          NeuraCloudTransactionEnvelope(
            approvalId: 'a',
            traceId: 't',
            idempotencyKey: 'i',
            promptDigest: '0' * 64,
            provider: NeuraModelProvider.anthropic,
            audience: NeuraCloudTransactionEnvelope.audienceFor(
              NeuraModelProvider.anthropic,
            ),
            retryCount: retry,
          );
      expect(envelope(kNeuraMaxModelAttempts - 1).isRetry, isTrue);
      expect(() => envelope(kNeuraMaxModelAttempts), throwsFormatException);
    });
  });

  group('upgrade 4: graceful stop reasons', () {
    test('max_tokens keeps text and drops an unfinished tool call', () async {
      final events = await _run(_Client(Stream.fromIterable(_anthropicReply(
        stopReason: 'max_tokens',
        extraBlocks: [
          {
            'type': 'content_block_start',
            'index': 1,
            'content_block': {
              'type': 'tool_use',
              'id': 'c1',
              'name': 'set_tone',
              'input': {},
            },
          },
          {
            'type': 'content_block_delta',
            'index': 1,
            'delta': {'type': 'input_json_delta', 'partial_json': '{"to'},
          },
          {'type': 'content_block_stop', 'index': 1},
        ],
      ))));
      expect(events.whereType<NeuraTextDelta>().single.text, 'Hi there');
      final done = events.whereType<NeuraTurnComplete>().single;
      expect(done.stop, NeuraReplyStop.truncated);
      expect(done.blocks.where((b) => b['type'] == 'tool_use'), isEmpty);
    });

    test('unknown stop reasons still fail closed', () async {
      await expectLater(
        _run(_Client(Stream.fromIterable(
          _anthropicReply(stopReason: 'something_new'),
        ))),
        throwsA(isA<NeuraStreamFailure>()),
      );
    });

    for (final entry in {
      'refusal': NeuraReplyStop.refused,
      'pause_turn': NeuraReplyStop.paused,
      'model_context_window_exceeded': NeuraReplyStop.contextFull,
    }.entries) {
      test('${entry.key} maps to ${entry.value.name}', () async {
        final events = await _run(_Client(Stream.fromIterable(
          _anthropicReply(stopReason: entry.key),
        )));
        expect(events.whereType<NeuraTurnComplete>().single.stop, entry.value);
      });
    }

    test('every early stop has a notice; a normal finish has none', () {
      expect(
        NeuraAiService.cloudStopNotice(NeuraReplyStop.complete, hadText: true),
        isNull,
      );
      for (final stop in NeuraReplyStop.values.skip(1)) {
        expect(NeuraAiService.cloudStopNotice(stop, hadText: true), isNotEmpty);
        expect(
            NeuraAiService.cloudStopNotice(stop, hadText: false), isNotEmpty);
      }
      expect(
        NeuraAiService.cloudStopNotice(NeuraReplyStop.truncated, hadText: true),
        contains('continue'),
      );
    });

    test('a reply from a fallback model says which model answered', () {
      const approved = kNeuraAnthropicModel;
      for (final same in [approved, '$approved-20261101', null, '']) {
        expect(
          NeuraAiService.servedModelNotice(same,
              approved: approved, hadText: true),
          isNull,
          reason: '$same is the approved model or unknown',
        );
      }
      final notice = NeuraAiService.servedModelNotice('claude-sonnet-5-5',
          approved: approved, hadText: true)!;
      expect(notice, startsWith('\n\n_'));
      expect(notice, contains('Claude Sonnet 5.5'));
      expect(
        NeuraAiService.servedModelNotice('claude-sonnet-5-5',
            approved: approved, hadText: false),
        startsWith('_This reply'),
      );
    });

    test('model ids read as names', () {
      expect(NeuraAiService.modelDisplayName('claude-sonnet-5-5'),
          'Claude Sonnet 5.5');
      expect(NeuraAiService.modelDisplayName('claude-opus-5'), 'Claude Opus 5');
      expect(NeuraAiService.modelDisplayName('claude-haiku-5-5-20261001'),
          'Claude Haiku 5.5');
      expect(NeuraAiService.modelDisplayName('other-model'), 'other-model');
    });
  });

  group('upgrade 5: split timeouts and typed diagnostics', () {
    test('defaults give thinking a longer first-event window', () {
      final transport = NeuraModelStreamTransport(NeuraModelProvider.anthropic);
      expect(transport.firstEventTimeout, NeuraModelTimeouts.firstEvent);
      expect(transport.idleTimeout, NeuraModelTimeouts.idleBetweenEvents);
      expect(
        NeuraModelTimeouts.firstEvent,
        greaterThan(NeuraModelTimeouts.idleBetweenEvents),
      );
    });

    Stream<NeuraStreamEvent> timed(Stream<List<int>> body) =>
        NeuraModelStreamTransport(
          NeuraModelProvider.anthropic,
          clientFactory: () => _Client(body),
          firstEventTimeout: const Duration(milliseconds: 400),
          idleTimeout: const Duration(milliseconds: 60),
        ).stream(
          apiKey: 'k',
          systemPrompt: 's',
          messages: const [
            {'role': 'user', 'content': 'Hi'},
          ],
          tools: const [],
          cancel: NeuraGenerationCancel('timed'),
          transaction: _transaction(),
        );

    test('a slow first event within its window is accepted', () async {
      // 150 ms of "thinking" is longer than the idle limit but allowed first.
      final body = Stream<List<int>>.fromFuture(
        Future.delayed(const Duration(milliseconds: 150), () => <int>[]),
      ).asyncExpand(
        (_) => Stream.fromIterable(_anthropicReply(stopReason: 'end_turn')),
      );
      final events = await timed(body).toList();
      expect(events.whereType<NeuraTurnComplete>(), hasLength(1));
    });

    test('a stall after the first event hits the idle limit', () async {
      final controller = StreamController<List<int>>();
      // message_start, text block start, then visible text; then silence.
      for (final frame in _anthropicReply(stopReason: 'end_turn').take(3)) {
        controller.add(frame);
      }
      final clock = Stopwatch()..start();
      await expectLater(
        timed(controller.stream).toList(),
        throwsA(
          isA<NeuraStreamFailure>().having(
            (f) => f.kind,
            'kind',
            NeuraModelFailureKind.timeout,
          ),
        ),
      );
      // Once text has started, the short idle window applies, not the
      // longer first-event (thinking) window.
      expect(clock.elapsedMilliseconds, lessThan(350));
      await controller.close();
    });

    test('diagnostics keep only the failure kind and error type', () {
      final diagnostics = NeuraLlmDiagnostics.instance..resetForTesting();
      diagnostics.recordFailure(const NeuraStreamFailure(
        'Anthropic is overloaded or temporarily unavailable.',
        kind: NeuraModelFailureKind.providerUnavailable,
        errorType: 'overloaded_error',
      ));
      expect(
        diagnostics.lastError,
        'NeuraStreamFailure providerUnavailable (overloaded_error).',
      );
      diagnostics.recordFailure(const NeuraStreamFailure(
        'x',
        errorType: 'Weird Provider <text>',
      ));
      expect(diagnostics.lastError, 'NeuraStreamFailure unknown.');
      diagnostics.resetForTesting();
    });
  });
}
