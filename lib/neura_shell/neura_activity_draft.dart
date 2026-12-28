// lib/neura_shell/neura_activity_draft.dart
//
// A draft Neura fills in when she starts an activity for the person: a mood
// check-in at a score, a first line for today's journal prompt, or a day
// plan with a few steps. The draft is only placed in the screen's fields.
// Nothing is saved until the person taps Save there, and the screens clear
// the draft as they clear any other unsaved writing.
//
// Drafts come from model output, so they are parsed strictly: a known
// activity, the fields that activity uses, and bounded lengths.

/// The activities Neura may start with a draft, and the app-map screen each
/// one opens.
enum NeuraActivity {
  moodCheckIn('mood_check_in', 'mood-check-in'),
  journal('journal', 'journal-prompt'),
  dailyPlan('daily_plan', 'daily-plan');

  const NeuraActivity(this.id, this.screenId);

  /// The id the model uses.
  final String id;

  /// The [NeuraAppMap] screen the activity opens.
  final String screenId;

  static NeuraActivity? byId(String id) {
    for (final activity in values) {
      if (activity.id == id) return activity;
    }
    return null;
  }
}

class NeuraActivityDraft {
  const NeuraActivityDraft._({
    required this.activity,
    this.mood,
    this.note = '',
    this.text = '',
    this.goal = '',
    this.steps = const <String>[],
  });

  static const int maxNote = 280;
  static const int maxText = 1000;
  static const int maxLine = 160;
  static const int maxSteps = 8;

  final NeuraActivity activity;

  /// Mood check-in: the suggested 0–10 score.
  final int? mood;

  /// Mood check-in: a short suggested note.
  final String note;

  /// Journal: suggested opening words for today's response.
  final String text;

  /// Day plan: the suggested goal and steps.
  final String goal;
  final List<String> steps;

  /// Parses tool arguments. Returns null for an unknown activity or a draft
  /// with nothing for its activity to show.
  static NeuraActivityDraft? parse(Map<String, dynamic> arguments) {
    final activity = NeuraActivity.byId(
      arguments['activity']?.toString() ?? '',
    );
    if (activity == null) return null;
    switch (activity) {
      case NeuraActivity.moodCheckIn:
        final raw = arguments['mood0to10'];
        final mood = raw is num ? raw.round().clamp(0, 10).toInt() : null;
        if (mood == null) return null;
        return NeuraActivityDraft._(
          activity: activity,
          mood: mood,
          note: _bound(arguments['note'], maxNote),
        );
      case NeuraActivity.journal:
        final text = _bound(arguments['text'], maxText, keepBreaks: true);
        if (text.isEmpty) return null;
        return NeuraActivityDraft._(activity: activity, text: text);
      case NeuraActivity.dailyPlan:
        final goal = _bound(arguments['goal'], maxLine);
        final rawSteps = arguments['steps'];
        final steps = <String>[
          if (rawSteps is List)
            for (final step in rawSteps)
              if (_bound(step, maxLine).isNotEmpty) _bound(step, maxLine),
        ].take(maxSteps).toList(growable: false);
        if (goal.isEmpty || steps.isEmpty) return null;
        return NeuraActivityDraft._(
          activity: activity,
          goal: goal,
          steps: steps,
        );
    }
  }

  /// The arguments that [parse] reads back to this draft.
  Map<String, dynamic> toArguments() => <String, dynamic>{
        'activity': activity.id,
        if (mood != null) 'mood0to10': mood,
        if (note.isNotEmpty) 'note': note,
        if (text.isNotEmpty) 'text': text,
        if (goal.isNotEmpty) 'goal': goal,
        if (steps.isNotEmpty) 'steps': steps,
      };

  /// Trimmed, cut to [max] characters, with control characters removed.
  /// Only [keepBreaks] text keeps its line breaks.
  static String _bound(Object? value, int max, {bool keepBreaks = false}) {
    if (value is! String) return '';
    final cleaned = value
        .replaceAll(
          keepBreaks
              ? RegExp(r'[\x00-\x09\x0B-\x1F\x7F]')
              : RegExp(r'[\x00-\x1F\x7F]'),
          keepBreaks ? '' : ' ',
        )
        .trim();
    return cleaned.length <= max ? cleaned : cleaned.substring(0, max).trim();
  }
}
