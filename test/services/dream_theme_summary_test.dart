import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/dreams/models/dream_entry.dart';
import 'package:neuro_companion/dreams/services/dream_theme_service.dart';

void main() {
  DreamEntry dream(int day, List<String> tags, String mood) => DreamEntry(
        id: 'd$day',
        date: DateTime(2026, 11, day),
        description: 'synthetic dream text',
        tags: tags,
        mood: mood,
      );

  test('an empty window has no dreams', () {
    final summary = DreamThemeService.summarise(const []);
    expect(summary.dreamCount, 0);
    expect(summary.topTags, isEmpty);
    expect(summary.topMood, 'unknown');
  });

  test('ranks recurring tags and the most common mood', () {
    final summary = DreamThemeService.summarise([
      dream(1, ['water', 'flying'], 'calm'),
      dream(2, ['water'], 'calm'),
      dream(3, ['chase'], 'scary'),
    ]);
    expect(summary.dreamCount, 3);
    expect(summary.topTags.first, 'water');
    expect(summary.topMood, 'calm');
  });
}
