import '../modules/support/crisis_support_prompt.dart';

/// The fixed parts of the guided daily check-in: the follow-up question, the
/// prompt for Neura's reflection, the wording used when no model can answer,
/// and which practice to offer.
///
/// Everything here is deterministic, so the check-in works with no model at
/// all. Only [reflectionPrompt] goes to the on-device model, and only the
/// person's own answer for this check-in is in it.
abstract final class GuidedCheckIn {
  /// The longest answer kept, in characters.
  static const maxAnswerLength = 500;

  static const firstQuestion = 'How are you feeling right now?';

  static const reflectionSystem =
      'You are Neura, a warm companion. The person just did a short daily '
      'check-in. In one or two short, gentle sentences, reflect back what you '
      'heard in your own words so they feel understood. Do not give advice, '
      'do not diagnose, do not mention medication, and do not ask a question. '
      'Do not invent anything they did not say.';

  /// Mood bands, from the 0 to 10 score.
  static GuidedCheckInBand bandOf(int mood) => mood <= 3
      ? GuidedCheckInBand.low
      : mood <= 6
          ? GuidedCheckInBand.middle
          : GuidedCheckInBand.good;

  static String followUpQuestion(int mood) => switch (bandOf(mood)) {
        GuidedCheckInBand.low => 'What feels heaviest right now?',
        GuidedCheckInBand.middle =>
          'What is taking up most of your energy today?',
        GuidedCheckInBand.good => 'What is helping today?',
      };

  /// The text the on-device model sees. Nothing else is shared with it.
  static String reflectionPrompt(int mood, String answer) {
    final words = answer.trim();
    return 'Mood: $mood out of 10.\n'
        'Question: ${followUpQuestion(mood)}\n'
        '${words.isEmpty ? 'They chose not to add words.' : 'They said: "$words"'}';
  }

  /// Shown when the model is off, busy, blocked or not installed.
  static String fallbackReflection(int mood, String answer) {
    final added = answer.trim().isNotEmpty;
    return switch (bandOf(mood)) {
      GuidedCheckInBand.low => added
          ? 'Thank you for telling me. That sounds really hard, and it makes '
              'sense that today feels heavy.'
          : 'Thank you for checking in. It sounds like today is a hard one.',
      GuidedCheckInBand.middle => added
          ? 'Thanks for sharing that. It sounds like a lot is pulling at your '
              'energy today.'
          : 'Thanks for checking in. Somewhere in the middle is a real answer '
              'too.',
      GuidedCheckInBand.good => added
          ? 'That’s good to hear. It sounds like that is really helping.'
          : 'That’s good to hear. I’m glad today feels a bit lighter.',
    };
  }

  /// Fixed wording when the answer has crisis language. The model is never
  /// asked to write this.
  static const crisisReflection =
      'Thank you for telling me. That sounds really painful, and you do not '
      'have to face it alone. Please reach out to someone now.';

  /// Whether the answer needs crisis support instead of a model reflection.
  static bool needsCrisisSupport(String answer) =>
      CrisisSupportPrompt.levelOf(answer) == CrisisSupportLevel.crisis;

  /// The id of one practice from the Practices screen to offer.
  static String practiceFor(int mood, String answer) {
    final text = answer.toLowerCase();
    bool has(List<String> words) => words.any(text.contains);
    if (needsCrisisSupport(answer) ||
        has(const ['alone', 'lonely', 'no one', 'nobody', 'isolated'])) {
      return 'reach-someone';
    }
    if (has(const [
      'anxious',
      'anxiety',
      'worried',
      'worry',
      'stress',
      'panic',
      'tense',
      'overwhelm',
    ])) {
      return 'gentle-breathing';
    }
    if (has(const ['tired', 'exhausted', 'sleep', 'drained', 'burnt out'])) {
      return 'two-minute-rescue';
    }
    return switch (bandOf(mood)) {
      GuidedCheckInBand.low => 'grounding',
      GuidedCheckInBand.middle => 'small-plan',
      GuidedCheckInBand.good => 'kindness',
    };
  }
}

enum GuidedCheckInBand { low, middle, good }
