import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_guide.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_map.dart';

void main() {
  group('full guide', () {
    final guide = NeuraAppGuide.full;
    final lines = guide.split('\n').where((l) => l.startsWith('- ')).toList();

    test('lists every screen once, in map order', () {
      expect(lines, hasLength(NeuraAppMap.screens.length));
      for (final (i, screen) in NeuraAppMap.screens.indexed) {
        expect(
            lines[i],
            startsWith('- ${screen.title}, ${screen.area.label}: '
                '${screen.purpose} '));
      }
    });

    test('marks exactly the guide-only screens', () {
      for (final (i, screen) in NeuraAppMap.screens.indexed) {
        expect(
          lines[i].endsWith(' They open it.'),
          screen.access == NeuraScreenAccess.guideOnly,
          reason: screen.id,
        );
      }
    });

    test('says how to reach each screen', () {
      expect(
          guide,
          contains('- Neura Care Loop, Care: '
              'Notice, steady, and choose one next step. Search '
              '"Neura Care Loop" in the command palette.'));
      expect(
          guide,
          contains('- Journal, Reflect: Journals, dreams and encrypted '
              'memories, kept local-first. The Journal tab.'));
      expect(
          guide,
          contains('Search "Mood History" in the command palette, '
              'or say "open mood history" in chat.'));
      expect(
          guide,
          contains('- Help, Settings: How Neura works and where to '
              'find things. Say "open help" in chat.'));
      for (final screen in NeuraAppMap.screens) {
        if (screen.voicePhrase != null) {
          expect(guide.toLowerCase(),
              contains('say "${screen.voicePhrase}" in chat'),
              reason: screen.id);
        }
      }
    });

    test('limits what Neura opens and does herself', () {
      expect(guide, contains('one screen per reply'));
      expect(guide, contains('the person reviews it and taps Save'));
      expect(guide, contains('never open them, only describe them'));
      expect(
          guide,
          contains('Apart from these, you cannot press buttons, save '
              'or change settings yourself'));
      expect(guide, contains('use keep_planner'));
      expect(guide, contains('offer to add it'));
      expect(guide, contains('cannot remove planner entries'));
      expect(guide, contains('saved only if they confirm'));
      expect(guide, contains('Never invent screens'));
    });

    test('stays small enough to cache cheaply', () {
      expect(utf8.encode(guide).length, lessThan(7000));
    });
  });

  group('offline hint', () {
    test('names the matching screen for a question about the app', () {
      final hint = NeuraAppGuide.offlineHint(
        'Where do I check in my mood?',
        maxBytes: 512,
      );
      expect(hint, startsWith('App screens that may help: Mood Check-In, '));
      expect(utf8.encode(hint).length, lessThanOrEqualTo(512));
    });

    test('stays empty for feelings that are not about the app', () {
      for (final message in <String>[
        'I feel happy and a bit stressed about the table I built.',
        'My mood is low today.',
        '',
      ]) {
        expect(NeuraAppGuide.offlineHint(message, maxBytes: 512), isEmpty,
            reason: message);
      }
    });

    test('stays empty when nothing matches or nothing fits', () {
      expect(NeuraAppGuide.offlineHint('Open the pod bay doors', maxBytes: 512),
          isEmpty);
      expect(NeuraAppGuide.offlineHint('Where is mood history?', maxBytes: 20),
          isEmpty);
      expect(NeuraAppGuide.offlineHint('Where is mood history?', maxBytes: 0),
          isEmpty);
    });

    test('keeps whole screen lines, at most two', () {
      const message = 'How do I find my journal, voice journal or dream '
          'journal?';
      final two = NeuraAppGuide.offlineHint(message, maxBytes: 512);
      expect(RegExp(r'\. ').allMatches(two).length, greaterThan(0));
      final one = NeuraAppGuide.offlineHint(message, maxBytes: 512, limit: 1);
      expect(two.length, greaterThan(one.length));
      expect(two, startsWith(one));
      expect(two, endsWith('.'));
    });

    test('finds the right screen for everyday questions', () {
      const cases = <String, String>{
        'Where do I write in my journal?': 'journal',
        'How do I get a journal prompt?': 'journal-prompt',
        'How do I log my mood?': 'mood-check-in',
        'Where can I see my mood history?': 'mood-history',
        'How do I plan my day?': 'daily-plan',
        'Where are my dreams?': 'dreams',
        'How do I track my budget?': 'money',
        'Where do I find crisis help?': 'urgent-human-support',
        'How can I record a kind act for my streak?': 'pay-it-forward',
        'Where do I find a quest?': 'quests',
        'How do I open my Memory Vault?': 'memory-vault',
        'Where is the setting to wipe my data?': 'controls',
        'Open a joke for me': 'jokes',
        'Where do I find CBT prompts?': 'therapy-journal',
        'How do I change the theme?': 'themes',
      };
      cases.forEach((question, id) {
        final hint = NeuraAppGuide.offlineHint(question, maxBytes: 512);
        expect(hint, contains(NeuraAppMap.byId(id).title), reason: question);
        expect(NeuraAppGuide.matching(question).first.id, id, reason: question);
      });
    });

    test('ranks a title match above a keyword match', () {
      final screens = NeuraAppGuide.matching('open mood history trend');
      expect(screens.first.id, 'mood-history');
    });
  });
}
