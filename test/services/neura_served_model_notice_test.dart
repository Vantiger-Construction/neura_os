import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/constitution/neura_personal_constitution.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_cloud_transaction.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_model_credentials.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_model_stream.dart';
import 'package:neuro_companion/services/neura_model_types.dart';

import '../helpers/companion_memory_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CompanionMemoryFixture f;
  setUp(() async => f = await CompanionMemoryFixture.create());

  Future<String> reply(String? servedModel) async {
    final credentials = NeuraModelCredentials.forTesting(_Credentials());
    await credentials.save(NeuraModelProvider.anthropic,
        'sk-ant-synthetic-fixture-key-1234567890abcdef');
    final ai = NeuraAiService.forTesting(
      modelRouter: NeuraSecureModelRouter(
        credentials: credentials,
        constitution: NeuraPersonalConstitution(),
        streamTransports: [_Transport(servedModel)],
        transports: const [],
      ),
      configuredReader: () => true,
    );
    return (await ai.streamReply(
      const [NeuraChatTurn(isUser: true, text: 'Synthetic question.')],
      requestCloudApproval: (_) async => true,
    ).toList())
        .join();
  }

  test('a reply from a fallback model is labelled in the chat', () {
    return f.disk.run(() async {
      final text = await reply('claude-sonnet-5-5');
      expect(text, startsWith('Synthetic answer.'));
      expect(text, contains('This reply came from Claude Sonnet 5.5'));
    });
  });

  test('a reply from the approved model carries no label', () {
    return f.disk.run(() async {
      final text = await reply(kNeuraAnthropicModel);
      expect(text, 'Synthetic answer.');
    });
  });
}

class _Transport extends NeuraModelStreamTransport {
  _Transport(this.servedModel) : super(NeuraModelProvider.anthropic);
  final String? servedModel;

  @override
  Stream<NeuraStreamEvent> stream(
      {required String apiKey,
      required String systemPrompt,
      required List<Map<String, dynamic>> messages,
      required List<Map<String, dynamic>> tools,
      required NeuraGenerationCancel cancel,
      required NeuraCloudTransactionEnvelope transaction,
      int maxTokens = kNeuraCloudChatMaxTokens,
      int cacheablePrefixChars = 0}) async* {
    yield const NeuraTextDelta(
        NeuraModelProvider.anthropic, 'Synthetic answer.');
    yield NeuraTurnComplete(provider, const [], model: servedModel);
  }
}

class _Credentials implements NeuraModelCredentialStorage {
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
