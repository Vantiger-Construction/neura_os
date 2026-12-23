import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_map.dart';
import 'package:neuro_companion/services/neura_chat_policy.dart';

void main() {
  group('NeuraChatPolicy', () {
    test('private reflection room is working-memory only', () {
      final policy = NeuraChatPolicy.forRoom('reflection_bay');
      expect(policy.persistMemory, isFalse);
      expect(policy.allowsTool(NeuraChatPolicy.getMoodHistory), isTrue);
      expect(policy.allowsTool(NeuraChatPolicy.dispatchIntent), isTrue);
    });

    test('Neura can choose to move from every room', () {
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.dispatchIntent),
          isTrue,
          reason: roomId,
        );
      }
    });

    test('Neura can open screens from every room, but only open ones', () {
      final expected = [for (final s in NeuraAppMap.openable) s.id];
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(policy.allowsTool(NeuraChatPolicy.openScreen), isTrue,
            reason: roomId);
        final tool = NeuraChatPolicy.advertisedTools(policy)
            .singleWhere((t) => t['name'] == NeuraChatPolicy.openScreen);
        final schema = tool['input_schema'] as Map<String, dynamic>;
        final screen = (schema['properties'] as Map)['screen'] as Map;
        expect(screen['enum'], expected, reason: roomId);
      }
      expect(expected, isNot(contains('controls')));
      expect(expected, isNot(contains('money')));
      expect(expected, isNot(contains('talk-voice')));
      expect(expected, isNot(contains('talk')));
      expect(expected, contains('mood-history'));
      expect(expected, contains('urgent-human-support'));
    });

    test('activities with drafts are offered only where moods are logged', () {
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.startActivity),
          policy.allowsTool(NeuraChatPolicy.logMoodEntry),
          reason: roomId,
        );
      }
      expect(
        NeuraChatPolicy.forRoom('her_suite')
            .allowsTool(NeuraChatPolicy.startActivity),
        isFalse,
      );
      expect(
        NeuraChatPolicy.forRoom('dream_atrium')
            .allowsTool(NeuraChatPolicy.startActivity),
        isFalse,
      );
    });

    test('the planner is kept from the rooms that save, with today in it', () {
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.keepPlanner),
          policy.allowsTool(NeuraChatPolicy.logMoodEntry),
          reason: roomId,
        );
      }
      final tool =
          NeuraChatPolicy.advertisedTools(NeuraChatPolicy.forRoom('penthouse'))
              .singleWhere((t) => t['name'] == NeuraChatPolicy.keepPlanner);
      final now = DateTime.now();
      final today = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      expect(tool['description'], contains('Today is'));
      expect(tool['description'], contains(today));
      expect(tool['description'], contains('cannot remove entries'));
      final schema = tool['input_schema'] as Map<String, dynamic>;
      final action = (schema['properties'] as Map)['action'] as Map;
      expect(action['enum'], ['add', 'change']);
    });

    test('confirmed small saves are offered where moods are logged', () {
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.confirmAction),
          policy.allowsTool(NeuraChatPolicy.logMoodEntry),
          reason: roomId,
        );
      }
      final tool =
          NeuraChatPolicy.advertisedTools(NeuraChatPolicy.forRoom('penthouse'))
              .singleWhere((t) => t['name'] == NeuraChatPolicy.confirmAction);
      expect(tool['description'], contains('unless they confirm'));
    });

    test('look-ups are offered where mood history is', () {
      for (final roomId in NeuraChatPolicy.knownRoomIds) {
        final policy = NeuraChatPolicy.forRoom(roomId);
        expect(
          policy.allowsTool(NeuraChatPolicy.lookUp),
          policy.allowsTool(NeuraChatPolicy.getMoodHistory),
          reason: roomId,
        );
      }
      final tool =
          NeuraChatPolicy.advertisedTools(NeuraChatPolicy.forRoom('penthouse'))
              .singleWhere((t) => t['name'] == NeuraChatPolicy.lookUp);
      expect(tool['description'], contains('share it once'));
      final schema = tool['input_schema'] as Map<String, dynamic>;
      final source = (schema['properties'] as Map)['source'] as Map;
      expect(source['enum'], ['planner', 'quests', 'kind_acts', 'promises']);
    });

    test('legacy vault remains persistent', () {
      final policy = NeuraChatPolicy.forRoom('legacy_vault');
      expect(policy.persistMemory, isTrue);
      expect(policy.allowsTool(NeuraChatPolicy.dispatchIntent), isTrue);
    });

    test("a visit to Neura's own room is not saved to long-term memory", () {
      final policy = NeuraChatPolicy.forRoom('her_suite');
      expect(policy.roomId, 'her_suite');
      expect(policy.persistMemory, isFalse);
      expect(policy.allowsTool(NeuraChatPolicy.getMoodHistory), isFalse);
      expect(NeuraChatPolicy.knownRoomIds, contains('her_suite'));
    });

    test('advertised tools exactly match allow list', () {
      final policy = NeuraChatPolicy.forRoom('mood_den');
      final names = NeuraChatPolicy.advertisedTools(policy)
          .map((tool) => tool['name'])
          .toSet();
      expect(names, policy.allowedTools);
    });

    test('unknown rooms fall back to penthouse policy', () {
      final policy = NeuraChatPolicy.forRoom('does_not_exist');
      expect(policy.roomId, 'penthouse');
      expect(policy.persistMemory, isTrue);
    });
  });
}
