import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'neura_cloud_transaction.dart';
import 'neura_generation_cancel.dart';
import 'neura_model_types.dart';

sealed class NeuraStreamEvent {
  const NeuraStreamEvent(this.provider);
  final NeuraModelProvider provider;
}

class NeuraTextDelta extends NeuraStreamEvent {
  const NeuraTextDelta(super.provider, this.text);
  final String text;
}

class NeuraTurnComplete extends NeuraStreamEvent {
  const NeuraTurnComplete(
    super.provider,
    this.blocks, {
    this.openAiOutput = const [],
    this.usage = NeuraTokenUsage.zero,
    this.stop = NeuraReplyStop.complete,
    this.model,
  });
  final List<Map<String, dynamic>> blocks;
  // Kept only within this turn, for stateless tool continuation.
  final List<Map<String, dynamic>> openAiOutput;

  /// Token counts the provider reported for this call (zero if none).
  final NeuraTokenUsage usage;

  /// Why the reply ended. Anything but [NeuraReplyStop.complete] never
  /// carries an executable tool call.
  final NeuraReplyStop stop;

  /// The model that actually served the reply, when the provider said so
  /// (a server-side fallback can differ from the requested model).
  final String? model;
}

enum NeuraModelFailureKind {
  timeout,
  rateLimited,
  providerUnavailable,
  authentication,
  quota,
  invalidRequest,
  invalidResponse,
  connection,
  unknown,
}

extension NeuraModelFailureKindPolicy on NeuraModelFailureKind {
  bool get retryable {
    switch (this) {
      case NeuraModelFailureKind.timeout:
      case NeuraModelFailureKind.rateLimited:
      case NeuraModelFailureKind.providerUnavailable:
      case NeuraModelFailureKind.connection:
        return true;
      default:
        return false;
    }
  }
}

NeuraModelFailureKind neuraFailureKindForStatus(int statusCode) {
  if (statusCode == 401 || statusCode == 403) {
    return NeuraModelFailureKind.authentication;
  }
  if (statusCode == 402) return NeuraModelFailureKind.quota;
  if (statusCode == 408) return NeuraModelFailureKind.timeout;
  if (statusCode == 429) return NeuraModelFailureKind.rateLimited;
  if (statusCode >= 500) return NeuraModelFailureKind.providerUnavailable;
  if (statusCode >= 400) return NeuraModelFailureKind.invalidRequest;
  return NeuraModelFailureKind.invalidResponse;
}

Duration? neuraRetryAfter(String? value, {DateTime? now}) {
  if (value == null || value.trim().isEmpty) return null;
  final seconds = int.tryParse(value.trim());
  if (seconds != null) {
    return Duration(seconds: seconds.clamp(0, 30).toInt());
  }
  try {
    final retryAt = HttpDate.parse(value).toUtc();
    final delay = retryAt.difference((now ?? DateTime.now()).toUtc());
    if (delay <= Duration.zero) return Duration.zero;
    return delay > const Duration(seconds: 30)
        ? const Duration(seconds: 30)
        : delay;
  } on FormatException {
    return null;
  }
}

/// Maps an Anthropic/OpenAI error `type` (from an in-stream `error` event) to
/// a failure kind. Only the stable type string is used, never provider text.
NeuraModelFailureKind neuraFailureKindForErrorType(String? type) {
  switch (type) {
    case 'overloaded_error':
    case 'api_error':
    case 'server_error':
      return NeuraModelFailureKind.providerUnavailable;
    case 'rate_limit_error':
    case 'rate_limit_exceeded':
      return NeuraModelFailureKind.rateLimited;
    case 'timeout_error':
      return NeuraModelFailureKind.timeout;
    case 'authentication_error':
    case 'permission_error':
      return NeuraModelFailureKind.authentication;
    case 'billing_error':
    case 'insufficient_quota':
      return NeuraModelFailureKind.quota;
    case 'invalid_request_error':
    case 'not_found_error':
    case 'request_too_large':
      return NeuraModelFailureKind.invalidRequest;
    default:
      return NeuraModelFailureKind.unknown;
  }
}

/// A short, user-safe sentence for a failure kind. Never includes provider
/// response text, keys or prompt content.
String neuraFailureSummary(
    NeuraModelProvider provider, NeuraModelFailureKind kind) {
  final name = provider.label;
  return switch (kind) {
    NeuraModelFailureKind.timeout => '$name took too long to answer.',
    NeuraModelFailureKind.rateLimited =>
      '$name is rate limiting requests right now.',
    NeuraModelFailureKind.providerUnavailable =>
      '$name is overloaded or temporarily unavailable.',
    NeuraModelFailureKind.authentication =>
      '$name rejected the configured API key.',
    NeuraModelFailureKind.quota =>
      '$name reports the account is out of credit.',
    NeuraModelFailureKind.invalidRequest =>
      '$name could not accept this request.',
    NeuraModelFailureKind.invalidResponse =>
      '$name returned a reply Neura could not read.',
    NeuraModelFailureKind.connection => 'Could not reach $name.',
    NeuraModelFailureKind.unknown => '$name could not complete this reply.',
  };
}

class NeuraStreamFailure implements Exception {
  const NeuraStreamFailure(
    this.message, {
    this.statusCode,
    this.kind = NeuraModelFailureKind.unknown,
    this.retryAfter,
    this.errorType,
  });
  final String message;
  final int? statusCode;
  final NeuraModelFailureKind kind;
  final Duration? retryAfter;

  /// The provider's stable error type (e.g. `overloaded_error`), if given.
  final String? errorType;
  bool get retryable => kind.retryable;

  @override
  String toString() => message;
}

/// One HTTP request per invocation. Routing/approval lives above this layer.
/// Never retries or executes a tool, and never logs a response body or key.
class NeuraModelStreamTransport {
  NeuraModelStreamTransport(
    this.provider, {
    http.Client Function()? clientFactory,
    NeuraModelProfile? profile,
    this.connectTimeout = NeuraModelTimeouts.connect,
    this.firstEventTimeout = NeuraModelTimeouts.firstEvent,
    this.idleTimeout = NeuraModelTimeouts.idleBetweenEvents,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        profile = profile ?? NeuraModelProfiles.defaultFor(provider) {
    if (this.profile.provider != provider) {
      throw ArgumentError('Stream transport profile/provider mismatch.');
    }
  }

  final NeuraModelProvider provider;
  final NeuraModelProfile profile;
  final http.Client Function() _clientFactory;
  final Duration connectTimeout;
  final Duration firstEventTimeout;
  final Duration idleTimeout;
  static const maxStreamBytes = 2 * 1024 * 1024;

  /// Anthropic `system` field. When [cacheablePrefixChars] marks a stable
  /// leading section (Neura's charter/personality), that section becomes its
  /// own block with a prompt-cache breakpoint; everything after it (mood,
  /// style, room, memory) is a second, never-cached block. Tools render before
  /// `system`, so the breakpoint covers the tool definitions too.
  static Object anthropicSystem(String systemPrompt, int cacheablePrefixChars) {
    if (cacheablePrefixChars <= 0 || systemPrompt.isEmpty) return systemPrompt;
    final cut = cacheablePrefixChars.clamp(0, systemPrompt.length).toInt();
    final stable = systemPrompt.substring(0, cut);
    final rest = systemPrompt.substring(cut);
    if (stable.trim().isEmpty) return systemPrompt;
    return [
      {
        'type': 'text',
        'text': stable,
        'cache_control': {'type': 'ephemeral'},
      },
      if (rest.trim().isNotEmpty) {'type': 'text', 'text': rest},
    ];
  }

  Map<String, dynamic> buildBody(
    String systemPrompt,
    List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>> tools, {
    int maxTokens = kNeuraCloudChatMaxTokens,
    int cacheablePrefixChars = 0,
  }) {
    if (provider == NeuraModelProvider.openAi) {
      return {
        'model': profile.model,
        'instructions': systemPrompt,
        'input': openAiInput(messages),
        'stream': true,
        'store': false,
        'max_output_tokens': maxTokens,
        'reasoning': {'effort': profile.reasoningEffort},
        'include': ['reasoning.encrypted_content'],
        'parallel_tool_calls': false,
        if (tools.isNotEmpty)
          'tools': tools
              .map(
                (tool) => {
                  'type': 'function',
                  'name': tool['name'],
                  'description': tool['description'],
                  'parameters': tool['input_schema'],
                  'strict': false,
                },
              )
              .toList(),
      };
    }
    return {
      'model': profile.model,
      'output_config': {'effort': profile.reasoningEffort},
      'system': anthropicSystem(systemPrompt, cacheablePrefixChars),
      'messages': messages
          .map((m) => {'role': m['role'], 'content': m['content']})
          .toList(),
      'max_tokens': maxTokens,
      'stream': true,
      'fallbacks': kNeuraAnthropicFallbacks,
      if (tools.isNotEmpty) 'tools': tools.map(anthropicStrictTool).toList(),
    };
  }

  /// Strict tool use: Anthropic constrains the model's tool input to the
  /// schema, so an unknown room, a mistyped score or an extra field cannot
  /// reach Neura's tool handlers. Strict mode requires every object schema
  /// to close with `additionalProperties: false`. The shared definitions stay
  /// unchanged for the offline and OpenAI paths.
  static Map<String, dynamic> anthropicStrictTool(Map<String, dynamic> tool) {
    final schema = tool['input_schema'];
    if (schema is! Map) return tool;
    return {...tool, 'input_schema': _closedSchema(schema), 'strict': true};
  }

  static Object? _closedSchema(Object? node) {
    if (node is List) return node.map(_closedSchema).toList();
    if (node is! Map) return node;
    final closed = <String, dynamic>{
      for (final entry in node.entries)
        entry.key as String: _closedSchema(entry.value),
    };
    if (closed['type'] == 'object') closed['additionalProperties'] = false;
    return closed;
  }

  /// After a mid-reply fallback, thinking and tool-call blocks produced
  /// before the final `fallback` block must not be echoed back on the next
  /// tool round. Text, the `fallback` block itself (kept in place) and
  /// everything after it are echoed normally.
  static List<Map<String, dynamic>> echoableAnthropicBlocks(
    List<Map<String, dynamic>> blocks,
  ) {
    final boundary = blocks.lastIndexWhere((b) => b['type'] == 'fallback');
    if (boundary < 0) return blocks;
    const dropped = {
      'thinking',
      'redacted_thinking',
      'tool_use',
      'server_tool_use',
    };
    return [
      for (var i = 0; i < blocks.length; i++)
        if (i >= boundary || !dropped.contains(blocks[i]['type'])) blocks[i],
    ];
  }

  static List<Map<String, dynamic>> openAiInput(
    List<Map<String, dynamic>> messages,
  ) {
    final result = <Map<String, dynamic>>[];
    for (final message in messages) {
      final replay = message['openai_output'];
      if (replay is List && replay.isNotEmpty) {
        result.addAll(
          replay.map((item) => Map<String, dynamic>.from(item as Map)),
        );
        continue;
      }
      final content = message['content'];
      if (content is String) {
        result.add({'role': message['role'], 'content': content});
        continue;
      }
      if (content is! List) {
        throw const FormatException('Invalid message content.');
      }
      final parts = <Map<String, dynamic>>[];
      for (final raw in content) {
        final block = Map<String, dynamic>.from(raw as Map);
        switch (block['type']) {
          case 'text':
            parts.add({
              'type':
                  message['role'] == 'assistant' ? 'output_text' : 'input_text',
              'text': block['text'],
            });
            break;
          case 'image':
            final source = block['source'] as Map;
            if (source['type'] != 'base64') {
              throw const FormatException('Unsupported image source.');
            }
            parts.add({
              'type': 'input_image',
              'image_url':
                  'data:${source['media_type']};base64,${source['data']}',
            });
            break;
          case 'tool_result':
            result.add({
              'type': 'function_call_output',
              'call_id': block['tool_use_id'],
              'output': block['content'],
            });
            break;
          default:
            throw const FormatException('Unsupported message block.');
        }
      }
      if (parts.isNotEmpty) {
        result.add({'role': message['role'], 'content': parts});
      }
    }
    return result;
  }

  Stream<NeuraStreamEvent> stream({
    required String apiKey,
    required String systemPrompt,
    required List<Map<String, dynamic>> messages,
    required List<Map<String, dynamic>> tools,
    required NeuraGenerationCancel cancel,
    required NeuraCloudTransactionEnvelope transaction,
    int maxTokens = kNeuraCloudChatMaxTokens,
    int cacheablePrefixChars = 0,
  }) async* {
    cancel.throwIfCancelled();
    final endpoint = NeuraCloudTransactionEnvelope.audienceFor(provider);
    transaction.validateFor(
      requestedProvider: provider,
      requestedAudience: endpoint,
    );
    final body = buildBody(
      systemPrompt,
      messages,
      tools,
      maxTokens: maxTokens,
      cacheablePrefixChars: cacheablePrefixChars,
    );
    final client = _clientFactory();
    final finished = Completer<void>();
    // A completed request releases its cancellation listener too.
    unawaited(
      Future.any([cancel.whenCancelled, finished.future]).then((_) {
        if (!finished.isCompleted) client.close();
      }),
    );
    try {
      final openAi = provider == NeuraModelProvider.openAi;
      final request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..headers.addAll({
          'content-type': 'application/json',
          'accept': 'text/event-stream',
          if (openAi) 'authorization': 'Bearer $apiKey',
          if (!openAi) 'x-api-key': apiKey,
          if (!openAi) 'anthropic-version': kNeuraAnthropicApiVersion,
          if (!openAi) 'anthropic-beta': kNeuraAnthropicFallbackBeta,
          ...transaction.requestHeaders(),
        })
        ..body = jsonEncode(body);
      final response = await Future.any<http.StreamedResponse>([
        client.send(request).timeout(connectTimeout),
        cancel.whenCancelled.then(
          (_) => throw NeuraGenerationCancelled(cancel.generationId),
        ),
      ]);
      cancel.throwIfCancelled();
      if (response.statusCode != 200) {
        final kind = neuraFailureKindForStatus(response.statusCode);
        throw NeuraStreamFailure(
          '${neuraFailureSummary(provider, kind)} (${response.statusCode})',
          statusCode: response.statusCode,
          kind: kind,
          retryAfter: neuraRetryAfter(response.headers['retry-after']),
        );
      }
      var bytes = 0;
      final bounded = response.stream.map((chunk) {
        cancel.throwIfCancelled();
        bytes += chunk.length;
        if (bytes > maxStreamBytes) {
          throw const NeuraStreamFailure('Reply exceeded the stream limit.');
        }
        return chunk;
      });
      final blocks = <int, Map<String, dynamic>>{};
      final inputs = <int, StringBuffer>{};
      final textBlocks = <int, StringBuffer>{};
      final unreadableInputs = <int>{};
      // Before the first visible content the model may be thinking quietly;
      // after it, a long silence means the connection has stalled.
      var sawContent = false;
      var stopReason = '';
      var sawDelta = false;
      var usage = NeuraTokenUsage.zero;
      String? servedModel;
      final watched = silenceWatchdog(
        bounded,
        () => sawContent ? idleTimeout : firstEventTimeout,
      );
      await for (final event in _cancellableEvents(
        decodeEvents(watched),
        cancel,
      )) {
        cancel.throwIfCancelled();
        switch (event['type']) {
          case 'response.output_text.delta':
            sawContent = true;
            final text = event['delta'] as String;
            sawDelta = sawDelta || text.isNotEmpty;
            yield NeuraTextDelta(provider, text);
            break;
          case 'response.completed':
            final response = event['response'] as Map;
            if (response['status'] != 'completed') {
              throw NeuraStreamFailure(
                neuraFailureSummary(provider, NeuraModelFailureKind.unknown),
              );
            }
            final rawUsage = response['usage'];
            final output = (response['output'] as List)
                .map((v) => Map<String, dynamic>.from(v as Map))
                .toList();
            final complete = <Map<String, dynamic>>[];
            var refused = false;
            for (final item in output) {
              if (item['type'] == 'function_call') {
                final input = jsonDecode(item['arguments'] as String);
                if (input is! Map<String, dynamic>) {
                  throw const FormatException('Invalid action arguments.');
                }
                complete.add({
                  'type': 'tool_use',
                  'id': item['call_id'],
                  'name': item['name'],
                  'input': input,
                });
              } else if (item['type'] == 'message') {
                for (final part in (item['content'] as List).whereType<Map>()) {
                  if (part['type'] == 'output_text' ||
                      part['type'] == 'refusal') {
                    refused = refused || part['type'] == 'refusal';
                    final text = (part['text'] ?? part['refusal']) as String;
                    complete.add({'type': 'text', 'text': text});
                    if (!sawDelta) yield NeuraTextDelta(provider, text);
                  }
                }
              }
            }
            yield NeuraTurnComplete(
              provider,
              refused
                  ? complete.where((b) => b['type'] != 'tool_use').toList()
                  : complete,
              openAiOutput: output,
              usage: rawUsage is Map
                  ? NeuraTokenUsage.fromOpenAi(rawUsage)
                  : NeuraTokenUsage.zero,
              stop: refused ? NeuraReplyStop.refused : NeuraReplyStop.complete,
              model: response['model']?.toString(),
            );
            return;
          case 'message_start':
            final message = event['message'];
            if (message is Map) {
              servedModel = message['model']?.toString();
              final raw = message['usage'];
              if (raw is Map) {
                usage = NeuraTokenUsage.fromAnthropic(raw, fallback: usage);
              }
            }
            break;
          case 'content_block_start':
            final index = event['index'] as int;
            blocks[index] = Map<String, dynamic>.from(
              event['content_block'] as Map,
            );
            if (blocks[index]!['type'] == 'tool_use') {
              inputs[index] = StringBuffer();
            } else if (blocks[index]!['type'] == 'text') {
              textBlocks[index] = StringBuffer(
                blocks[index]!['text'] as String? ?? '',
              );
            }
            break;
          case 'content_block_delta':
            final index = event['index'] as int;
            final delta = event['delta'] as Map;
            if (delta['type'] == 'text_delta' ||
                delta['type'] == 'input_json_delta') {
              sawContent = true;
            }
            if (delta['type'] == 'text_delta') {
              final text = delta['text'] as String;
              textBlocks[index]?.write(text);
              yield NeuraTextDelta(provider, text);
            } else if (delta['type'] == 'input_json_delta') {
              inputs[index]?.write(delta['partial_json'] as String);
            } else if (delta['type'] == 'thinking_delta') {
              // Thinking is never shown, but the block must be replayed
              // unchanged (text + signature) when a tool round continues.
              final block = blocks[index];
              if (block != null) {
                block['thinking'] =
                    '${block['thinking'] ?? ''}${delta['thinking'] ?? ''}';
              }
            } else if (delta['type'] == 'signature_delta') {
              blocks[index]?['signature'] = delta['signature'] as String;
            }
            break;
          case 'content_block_stop':
            final index = event['index'] as int;
            final raw = inputs[index]?.toString();
            if (raw != null && raw.isNotEmpty) {
              Object? value;
              try {
                value = jsonDecode(raw);
              } on FormatException {
                // Possibly cut off by the token ceiling; decided at stop.
                unreadableInputs.add(index);
                break;
              }
              if (value is! Map<String, dynamic>) {
                throw const FormatException('Invalid action arguments.');
              }
              blocks[index]?['input'] = value;
            }
            break;
          case 'message_delta':
            final delta = event['delta'];
            if (delta is Map) {
              stopReason = delta['stop_reason']?.toString() ?? '';
            }
            final raw = event['usage'];
            if (raw is Map) {
              usage = NeuraTokenUsage.fromAnthropic(raw, fallback: usage);
            }
            break;
          case 'message_stop':
            final stop = switch (stopReason) {
              'end_turn' ||
              'tool_use' ||
              'stop_sequence' =>
                NeuraReplyStop.complete,
              'max_tokens' => NeuraReplyStop.truncated,
              'refusal' => NeuraReplyStop.refused,
              'pause_turn' => NeuraReplyStop.paused,
              'model_context_window_exceeded' => NeuraReplyStop.contextFull,
              _ => null,
            };
            if (stop == null) {
              throw NeuraStreamFailure(
                neuraFailureSummary(provider, NeuraModelFailureKind.unknown),
              );
            }
            if (stop == NeuraReplyStop.complete &&
                unreadableInputs.isNotEmpty) {
              throw const FormatException('Invalid action arguments.');
            }
            for (final entry in textBlocks.entries) {
              blocks[entry.key]!['text'] = entry.value.toString();
            }
            final indices = blocks.keys.toList()..sort();
            var finalBlocks = echoableAnthropicBlocks(
              indices.map((i) => blocks[i]!).toList(),
            );
            if (stop != NeuraReplyStop.complete) {
              // A reply that did not finish never grants a tool call.
              finalBlocks = finalBlocks
                  .where(
                    (b) =>
                        b['type'] != 'tool_use' &&
                        b['type'] != 'server_tool_use',
                  )
                  .toList();
            }
            yield NeuraTurnComplete(
              provider,
              finalBlocks,
              usage: usage,
              stop: stop,
              model: servedModel,
            );
            return;
          case 'error':
          case 'response.failed':
          case 'response.incomplete':
            final error = event['error'] ??
                (event['response'] is Map
                    ? (event['response'] as Map)['error']
                    : null);
            final type = error is Map ? error['type']?.toString() : null;
            final code = error is Map ? error['code']?.toString() : null;
            final kind = neuraFailureKindForErrorType(type ?? code);
            throw NeuraStreamFailure(
              neuraFailureSummary(provider, kind),
              kind: kind,
              errorType: type ?? code,
            );
        }
      }
      throw const NeuraStreamFailure(
        'Connection ended before the reply completed.',
        kind: NeuraModelFailureKind.connection,
      );
    } on TimeoutException {
      cancel.throwIfCancelled();
      throw NeuraStreamFailure(
        neuraFailureSummary(provider, NeuraModelFailureKind.timeout),
        kind: NeuraModelFailureKind.timeout,
      );
    } on http.ClientException {
      cancel.throwIfCancelled();
      throw NeuraStreamFailure(
        neuraFailureSummary(provider, NeuraModelFailureKind.connection),
        kind: NeuraModelFailureKind.connection,
      );
    } on FormatException {
      cancel.throwIfCancelled();
      throw NeuraStreamFailure(
        neuraFailureSummary(provider, NeuraModelFailureKind.invalidResponse),
        kind: NeuraModelFailureKind.invalidResponse,
      );
    } catch (_) {
      cancel.throwIfCancelled();
      rethrow;
    } finally {
      finished.complete();
      client.close();
    }
  }

  /// Fails [source] with a [TimeoutException] when no bytes arrive for
  /// [limit] (re-read after every chunk, so the window can change once the
  /// reply starts). Erroring the byte source lets every layer above unwind
  /// normally instead of waiting on a suspended decoder.
  static Stream<List<int>> silenceWatchdog(
    Stream<List<int>> source,
    Duration Function() limit,
  ) {
    late final StreamController<List<int>> out;
    StreamSubscription<List<int>>? subscription;
    Timer? timer;
    final silence = Stopwatch();
    // Checks at most every [checkEvery] so a window that shrinks after the
    // reply starts (decided by the decoder, a moment after the chunk
    // arrives) takes effect promptly.
    const checkEvery = Duration(milliseconds: 50);
    void schedule() {
      final remaining = limit() - silence.elapsed;
      if (remaining <= Duration.zero) {
        if (out.isClosed) return;
        out.addError(TimeoutException('Model stream went silent.'));
        unawaited(subscription?.cancel());
        unawaited(out.close());
        return;
      }
      timer = Timer(remaining < checkEvery ? remaining : checkEvery, schedule);
    }

    void arm() {
      timer?.cancel();
      silence
        ..reset()
        ..start();
      schedule();
    }

    out = StreamController<List<int>>(
      onListen: () {
        arm();
        subscription = source.listen(
          (chunk) {
            if (out.isClosed) return;
            arm();
            out.add(chunk);
          },
          onError: (Object error, StackTrace stack) {
            if (!out.isClosed) out.addError(error, stack);
          },
          onDone: () {
            timer?.cancel();
            if (!out.isClosed) unawaited(out.close());
          },
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        timer?.cancel();
        return subscription?.cancel();
      },
    );
    return out.stream;
  }

  /// Yields decoded events until the stream ends or [cancel] fires.
  static Stream<Map<String, dynamic>> _cancellableEvents(
    Stream<Map<String, dynamic>> events,
    NeuraGenerationCancel cancel,
  ) async* {
    final iterator = StreamIterator(events);
    try {
      while (await Future.any<bool>([
        iterator.moveNext(),
        cancel.whenCancelled.then((_) => false),
      ])) {
        cancel.throwIfCancelled();
        yield iterator.current;
      }
      cancel.throwIfCancelled();
    } finally {
      await iterator.cancel();
    }
  }

  /// SSE framing supports fragmented UTF-8, CRLF and multiline data fields.
  static Stream<Map<String, dynamic>> decodeEvents(
    Stream<List<int>> bytes,
  ) async* {
    final data = <String>[];
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          final raw = data.join('\n');
          data.clear();
          if (raw != '[DONE]') yield jsonDecode(raw) as Map<String, dynamic>;
        }
      } else if (line.startsWith('data:')) {
        final value = line.substring(5);
        data.add(value.startsWith(' ') ? value.substring(1) : value);
      }
    }
    // An unframed final event is incomplete, never authority to run a tool.
  }
}
