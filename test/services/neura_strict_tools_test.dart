import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_chat_policy.dart';
import 'package:neuro_companion/services/neura_model_stream.dart';
import 'package:neuro_companion/services/neura_model_types.dart';

void main() {
  final tools = NeuraChatPolicy.advertisedTools(
    NeuraChatPolicy.forRoom('penthouse'),
  );

  List<Map<String, dynamic>> sentTools(NeuraModelProvider provider) =>
      (NeuraModelStreamTransport(provider).buildBody(
              'Be kind.',
              const [
                {'role': 'user', 'content': 'Hello'},
              ],
              tools)['tools'] as List)
          .cast<Map<String, dynamic>>();

  void expectClosed(Object? schema) {
    if (schema is List) return schema.forEach(expectClosed);
    if (schema is! Map) return;
    if (schema['type'] == 'object') {
      expect(schema['additionalProperties'], isFalse, reason: '$schema');
    }
    schema.values.forEach(expectClosed);
  }

  test('Anthropic tools are strict with closed object schemas', () {
    final sent = sentTools(NeuraModelProvider.anthropic);
    expect(sent.map((t) => t['name']), tools.map((t) => t['name']));
    for (final tool in sent) {
      expect(tool['strict'], isTrue);
      expectClosed(tool['input_schema']);
    }
    // Required fields, enums and optional fields are unchanged.
    final room = sent.singleWhere(
        (t) => t['name'] == NeuraChatPolicy.dispatchIntent)['input_schema'];
    expect(room['required'], ['room']);
    expect(room['properties']['room']['enum'], isNotEmpty);
    final mood = sent.singleWhere(
        (t) => t['name'] == NeuraChatPolicy.logMoodEntry)['input_schema'];
    expect(mood['required'], ['mood0to10']);
    expect(mood['properties'], contains('note'));
  });

  test('nested objects and arrays are closed too', () {
    final tool = NeuraModelStreamTransport.anthropicStrictTool({
      'name': 'synthetic',
      'description': 'Synthetic nested schema.',
      'input_schema': {
        'type': 'object',
        'properties': {
          'inner': {
            'type': 'object',
            'properties': {
              'type': {'type': 'string'},
            },
          },
          'items': {
            'type': 'array',
            'items': {'type': 'object', 'properties': {}},
          },
        },
      },
    });
    expectClosed(tool['input_schema']);
    final props = (tool['input_schema'] as Map)['properties'] as Map;
    // A property named "type" is a field, not a schema keyword.
    expect((props['inner'] as Map)['additionalProperties'], isFalse);
    expect(((props['inner'] as Map)['properties'] as Map)['type'],
        {'type': 'string'});
  });

  test('shared definitions and other providers are unchanged', () {
    for (final tool in tools) {
      expect(tool, isNot(contains('strict')));
      expect(tool['input_schema'], isNot(contains('additionalProperties')));
    }
    for (final tool in sentTools(NeuraModelProvider.openAi)) {
      expect(tool['strict'], isFalse);
    }
  });
}
