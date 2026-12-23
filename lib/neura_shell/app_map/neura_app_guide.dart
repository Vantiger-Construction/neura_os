// lib/neura_shell/app_map/neura_app_guide.dart
//
// Turns Neura's app map into text the AI model reads, so she can answer
// "what can you do?" and "where do I ...?" about her own app.
//
// The cloud prompt gets the whole guide. It never changes between turns, so
// it sits in the cacheable head of the system prompt. The on-device model's
// prompt is at its byte limit, so it gets at most two matching screens in
// the per-turn cue, and only when the message is about the app.
//
// The guide is fixed text from the map. It contains no user data and grants
// no permission: the open_screen tool and its checks decide what opens.

import 'dart:convert';

import 'neura_app_map.dart';

abstract final class NeuraAppGuide {
  static const String _rules =
      'You know your own app. When the person asks what you can do, or how '
      'or where to do something, answer from this list: name the screen and '
      'how to get there, in a sentence or two. Suggest a screen when it would '
      'truly help, gently and at most one at a time. When the open_screen '
      'tool is offered you may open one screen per reply yourself, and the '
      'person can undo it; otherwise give the steps. With start_activity '
      'you may instead open a mood check-in, journal prompt or day plan with '
      'a short draft filled in; the person reviews it and taps Save. '
      'You keep their planner like a secretary: when they ask you to add or '
      'change an appointment, a bill that is due, an event or a note, use '
      'keep_planner and it is saved, with an Undo. When they only mention '
      'one, offer to add it and save it after they say yes. You cannot '
      'remove planner entries or see the planner. With confirm_action you '
      'may offer to add a quest or log a kind act they did; it is saved only '
      'if they confirm. '
      'Screens marked "they open it" change settings, devices, money, '
      'consent or the microphone: '
      'never open them, only describe them. Apart from these, you '
      'cannot press buttons, save or change settings yourself. Opening a screen never shows you what is '
      'on it. Never invent screens or features that are not listed.';

  /// The whole guide for the cloud system prompt. Stable across turns.
  static final String full = _build();

  static String _build() {
    final lines = <String>[
      _rules,
      'Screens of your app (name, area: what it is for; how to get there):',
      for (final screen in NeuraAppMap.screens) '- ${_line(screen)}',
    ];
    return lines.join('\n');
  }

  static String _line(NeuraAppScreen screen) {
    final access =
        screen.access == NeuraScreenAccess.guideOnly ? ' They open it.' : '';
    return '${screen.title}, ${screen.area.label}: ${screen.purpose} '
        '${_howToReach(screen)}.$access';
  }

  static String _howToReach(NeuraAppScreen screen) {
    final ways = <String>[
      if (screen.tab != null) 'the ${screen.tab!.label} tab',
      if (screen.inPalette && screen.tab == null)
        'search "${screen.title}" in the command palette',
      if (screen.voicePhrase != null) 'say "${screen.voicePhrase}" in chat',
    ];
    if (ways.isEmpty) return 'Reached from other screens';
    final text = ways.join(', or ');
    return text[0].toUpperCase() + text.substring(1);
  }

  /// Words that mark a message as being about the app itself.
  static final RegExp _appWords = RegExp(
    r"\b(app|screens?|where (do|can|is|are)|how (do|can) i|"
    r"what can|open|find|settings?|features?|buttons?|tabs?)\b",
  );

  /// A short note for the on-device model's per-turn cue: up to [limit]
  /// screens that match [message], within [maxBytes]. Empty when the
  /// message is not about the app, nothing matches, or nothing fits.
  static String offlineHint(
    String message, {
    required int maxBytes,
    int limit = 2,
  }) {
    final text = message.toLowerCase();
    if (text.trim().isEmpty || maxBytes <= 0) return '';
    if (!_appWords.hasMatch(text)) return '';
    final matches = matching(text).take(limit);
    const head = 'App screens that may help:';
    var note = '';
    for (final screen in matches) {
      final next = '${note.isEmpty ? head : note} ${_line(screen)}';
      if (utf8.encode(next).length > maxBytes) break;
      note = next;
    }
    return note;
  }

  /// Words too common in any message to point at a screen.
  static const Set<String> _ignoredWords = <String>{'you', 'your'};

  /// The screens whose title or keywords appear in [message], best first.
  static List<NeuraAppScreen> matching(String message) {
    final text = message.toLowerCase();
    final words = RegExp(r"[a-z0-9']+")
        .allMatches(text)
        .map((m) => m.group(0)!)
        .where((w) => w.length > 2 && !_ignoredWords.contains(w))
        .toSet();
    final scored = <({NeuraAppScreen screen, int score, int order})>[];
    for (final (order, screen) in NeuraAppMap.screens.indexed) {
      var score = 0;
      final title =
          RegExp('\\b${RegExp.escape(screen.title.toLowerCase())}\\b');
      if (title.hasMatch(text)) score += 3;
      for (final keyword in screen.keywords) {
        final k = keyword.toLowerCase();
        if (k.contains(' ') ? text.contains(k) : words.contains(k)) score += 1;
      }
      // Someone looking for help in a hard moment sees support first.
      if (score > 0 &&
          screen.area == NeuraAppArea.safety &&
          screen.tab == null) {
        score += 2;
      }
      if (score > 0) scored.add((screen: screen, score: score, order: order));
    }
    scored.sort((a, b) => a.score != b.score
        ? b.score.compareTo(a.score)
        : a.order.compareTo(b.order));
    return [for (final entry in scored) entry.screen];
  }
}
