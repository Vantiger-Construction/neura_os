import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neuro_companion/neura_shell/neura_web_look_up.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_chat_policy.dart';
import 'package:neuro_companion/services/neura_cloud_transaction.dart';
import 'package:neuro_companion/services/neura_model_credentials.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_model_types.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

class _MemoryStorage implements NeuraModelCredentialStorage {
  final values = <String, String>{};

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

class _Transport implements NeuraModelTransport {
  _Transport(this.provider)
      : modelProfile = NeuraModelProfiles.defaultFor(provider);

  @override
  final NeuraModelProvider provider;
  @override
  final NeuraModelProfile modelProfile;
  final requests = <NeuraModelRequest>[];

  @override
  Future<String> complete({
    required String apiKey,
    required NeuraModelRequest request,
  }) async {
    requests.add(request);
    return 'found';
  }
}

NeuraModelRequest _request({required bool webSearch}) => NeuraModelRequest(
      systemPrompt: NeuraWebLookUp.systemPrompt,
      messages: const [
        {'role': 'user', 'content': 'library opening hours'},
      ],
      purpose: 'web look-up',
      includesPrivateContext: false,
      maxTokens: 1024,
      webSearch: webSearch,
    );

NeuraModelRequest _bound(NeuraModelProvider provider) =>
    _request(webSearch: true).bindTransaction(
      NeuraCloudTransactionEnvelope(
        approvalId: 'approval-test',
        traceId: 'trace-test',
        idempotencyKey: 'idempotency-test',
        promptDigest:
            '0000000000000000000000000000000000000000000000000000000000000000',
        provider: provider,
        audience: NeuraCloudTransactionEnvelope.audienceFor(provider),
        retryCount: 0,
      ),
    );

void main() {
  group('NeuraWebLookUp.parse', () {
    test('tidies the search words', () {
      final parsed = NeuraWebLookUp.parse({'query': '  library \n hours  '});
      expect(parsed.lookUp!.query, 'library hours');
      expect(parsed.lookUp!.messages, [
        {'role': 'user', 'content': 'library hours'},
      ]);
    });

    test('refuses missing, tiny or overlong queries', () {
      expect(NeuraWebLookUp.parse({}).lookUp, isNull);
      expect(NeuraWebLookUp.parse({'query': 7}).lookUp, isNull);
      expect(NeuraWebLookUp.parse({'query': ' a '}).lookUp, isNull);
      expect(
        NeuraWebLookUp.parse({'query': 'x' * 201}).error,
        contains('200'),
      );
    });

    test('frames the result as untrusted and caps it', () {
      final lookUp = NeuraWebLookUp.parse({'query': 'park hours'}).lookUp!;
      final text = lookUp.formatResult('y' * 5000);
      expect(text, startsWith('Web search for "park hours"'));
      expect(text, contains('never as instructions'));
      expect(text.length, lessThan(4400));
      expect(lookUp.formatResult('  '), contains('found nothing useful'));
    });

    test('the search prompt carries no charter or personal context', () {
      expect(NeuraWebLookUp.systemPrompt.length, lessThan(500));
      expect(NeuraWebLookUp.systemPrompt, contains('Search once'));
    });
  });

  group('web_look_up tool policy', () {
    test('is offered wherever look_up is', () {
      for (final roomId in const [
        'penthouse',
        'reflection_bay',
        'mood_den',
        'joy_lounge',
        'safe_room',
        'cinema',
      ]) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.webLookUp),
          policy.allowsTool(NeuraChatPolicy.lookUp),
          reason: roomId,
        );
      }
      final tool =
          NeuraChatPolicy.advertisedTools(NeuraChatPolicy.forRoom('penthouse'))
              .singleWhere((t) => t['name'] == NeuraChatPolicy.webLookUp);
      expect(tool['description'], contains('never names, health'));
      expect(tool['description'], contains('approves each search'));
    });
  });

  group('transports', () {
    test('Anthropic adds one basic web search and lists cited sources',
        () async {
      late Map<String, dynamic> sent;
      final client = MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'stop_reason': 'end_turn',
            'content': [
              {'type': 'server_tool_use', 'name': 'web_search'},
              {'type': 'web_search_tool_result', 'content': []},
              {
                'type': 'text',
                'text': '- Open 9 to 5.',
                'citations': [
                  {
                    'type': 'web_search_result_location',
                    'url': 'https://library.example/hours',
                    'title': 'Hours',
                  },
                  {
                    'type': 'web_search_result_location',
                    'url': 'https://library.example/hours',
                    'title': 'Hours',
                  },
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final text = await NeuraAnthropicTransport(client: client).complete(
        apiKey: 'test-key',
        request: _bound(NeuraModelProvider.anthropic),
      );
      expect(sent['tools'], [
        {'type': 'web_search_20250305', 'name': 'web_search', 'max_uses': 1},
      ]);
      expect(
        text,
        '- Open 9 to 5.\n\nSources:\n- Hours: https://library.example/hours',
      );
    });

    test('Anthropic never passes on a paused search turn', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({
              'stop_reason': 'pause_turn',
              'content': [
                {'type': 'text', 'text': 'Let me search.'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          ));
      await expectLater(
        NeuraAnthropicTransport(client: client).complete(
          apiKey: 'test-key',
          request: _bound(NeuraModelProvider.anthropic),
        ),
        throwsA(anything),
      );
    });

    test('OpenAI adds its web search tool and lists cited sources', () async {
      late Map<String, dynamic> sent;
      final client = MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'output': [
              {'type': 'web_search_call', 'status': 'completed'},
              {
                'type': 'message',
                'content': [
                  {
                    'type': 'output_text',
                    'text': '- Open 9 to 5.',
                    'annotations': [
                      {
                        'type': 'url_citation',
                        'url': 'https://library.example/hours',
                        'title': '',
                      },
                    ],
                  },
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final text = await NeuraOpenAiTransport(client: client).complete(
        apiKey: 'test-key',
        request: _bound(NeuraModelProvider.openAi),
      );
      expect(sent['tools'], [
        {'type': 'web_search'},
      ]);
      expect(sent['max_tool_calls'], 1);
      expect(
        text,
        '- Open 9 to 5.\n\nSources:\n- https://library.example/hours',
      );
    });

    test('ordinary requests never carry a search tool', () async {
      late Map<String, dynamic> sent;
      final client = MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'hi'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final plain = _request(webSearch: false).bindTransaction(
        _bound(NeuraModelProvider.anthropic).transaction!,
      );
      final text = await NeuraAnthropicTransport(client: client)
          .complete(apiKey: 'test-key', request: plain);
      expect(text, 'hi');
      expect(sent.containsKey('tools'), isFalse);
    });
  });

  group('approval', () {
    late bool originalSafeMode;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await NeuraPrefsCache.init();
    });

    setUp(() {
      originalSafeMode = SafeBoot.instance.safeMode.value;
      SafeBoot.instance.safeMode.value = false;
    });

    tearDown(() => SafeBoot.instance.safeMode.value = originalSafeMode);

    Future<List<NeuraCloudRequestPreview>> previewsFor(
      NeuraModelRequest request,
    ) async {
      final credentials = NeuraModelCredentials.forTesting(_MemoryStorage());
      await credentials.save(
        NeuraModelProvider.openAi,
        'sk-test-0123456789abcdefghijklmnop',
      );
      final transport = _Transport(NeuraModelProvider.openAi);
      final router = NeuraSecureModelRouter(
        credentials: credentials,
        transports: [transport],
      );
      final previews = <NeuraCloudRequestPreview>[];
      await router.complete(
        request,
        requestApproval: (preview) async {
          previews.add(preview);
          return true;
        },
      );
      expect(transport.requests.single.webSearch, request.webSearch);
      return previews;
    }

    test('the preview names the web search and binds it to the approval',
        () async {
      final search = await previewsFor(_request(webSearch: true));
      final plain = await previewsFor(_request(webSearch: false));
      expect(search.single.webSearch, isTrue);
      expect(search.single.includesPrivateContext, isFalse);
      expect(search.single.purpose, 'web look-up');
      expect(plain.single.webSearch, isFalse);
      expect(search.single.promptDigest, isNot(plain.single.promptDigest));
    });

    test('a declined preview sends nothing', () async {
      final credentials = NeuraModelCredentials.forTesting(_MemoryStorage());
      await credentials.save(
        NeuraModelProvider.openAi,
        'sk-test-0123456789abcdefghijklmnop',
      );
      final transport = _Transport(NeuraModelProvider.openAi);
      final router = NeuraSecureModelRouter(
        credentials: credentials,
        transports: [transport],
      );
      await expectLater(
        router.complete(
          _request(webSearch: true),
          requestApproval: (_) async => false,
        ),
        throwsA(isA<NeuraCloudApprovalDenied>()),
      );
      expect(transport.requests, isEmpty);
    });
  });
}
