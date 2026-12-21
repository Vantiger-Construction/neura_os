import '../profiles/local_profile_service.dart';
import '../startup/neura_prefs_cache.dart';
import 'local_journal_store.dart';

/// One thoughtful question a day. An answer becomes a local journal entry;
/// skipping is always fine. Off until turned on.
class NeuraDailyQuestion {
  NeuraDailyQuestion({LocalJournalStore? journal, DateTime Function()? now})
      : _journal = journal ?? LocalJournalStore(),
        _now = now ?? DateTime.now;

  static final NeuraDailyQuestion instance = NeuraDailyQuestion();

  static const enabledKey = 'neura.daily_question.enabled';
  static const offeredKey = 'neura.daily_question.offered';
  static const maxAnswer = 1000;

  static const questions = [
    "What's something small you're looking forward to?",
    'What made you smile recently, even a little?',
    'What is one thing you did well this week?',
    'Who has been kind to you lately?',
    'What would make tomorrow feel a bit easier?',
    'What is a sound, smell or taste you love?',
    'What are you curious about right now?',
    'What is something you have let go of that you are glad about?',
    'Where do you feel most like yourself?',
    'What is a small comfort that never lets you down?',
    'What did you learn about yourself recently?',
    'What would you tell a friend who had your week?',
    'What is something you are quietly proud of?',
    'What does a good evening look like for you?',
    'What is one thing you could say no to this week?',
    'Which song fits your mood today, and why?',
    'What is a memory that still makes you laugh?',
    'What helps you reset after a hard day?',
    'What is something you have been putting off, and what is one tiny first step?',
    'Who would you like to see more of?',
    'What is a place you would love to visit, and what draws you there?',
    'What part of your routine do you actually enjoy?',
    'What is something you appreciate about your body today?',
    'What would you do with a free afternoon tomorrow?',
    'What advice would your future self give you right now?',
    'What is a recent win, however small?',
    'What are you grateful for that is easy to overlook?',
    'What drains your energy, and what restores it?',
    'What is something kind you could do for yourself today?',
    'What is a question you wish someone would ask you?',
  ];

  final LocalJournalStore _journal;
  final DateTime Function() _now;

  bool get enabled => NeuraPrefsCache.prefsOrNull?.getBool(enabledKey) ?? false;

  Future<void> setEnabled(bool value) =>
      NeuraPrefsCache.prefs.setBool(enabledKey, value);

  static String _date(DateTime time) => time.toIso8601String().substring(0, 10);

  /// The same question all day, a different one tomorrow.
  static String questionFor(DateTime day) {
    final start = DateTime(day.year);
    final dayOfYear =
        DateTime(day.year, day.month, day.day).difference(start).inDays;
    return questions[(dayOfYear + day.year) % questions.length];
  }

  String get today => questionFor(_now());

  /// Today's question to offer once, when turned on; otherwise null.
  Future<String?> offer() async {
    if (!enabled || LocalProfileService.instance.enabled) return null;
    final date = _date(_now());
    final prefs = NeuraPrefsCache.prefs;
    if (prefs.getString(offeredKey) == date) return null;
    await prefs.setString(offeredKey, date);
    return today;
  }

  /// Saves the answer as today's journal entry (replacing an earlier one).
  Future<void> answer(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final bounded =
        clean.length > maxAnswer ? clean.substring(0, maxAnswer) : clean;
    final date = _date(_now());
    await _journal.upsertEntry(
      id: 'daily_question_$date',
      content: '$today\n\n$bounded',
      timestamp: _now(),
      moodTag: 'daily_question:$date',
    );
  }
}
