import '../modules/mood/mood_models.dart';

/// What the Today card shows about the person's own check-ins.
///
/// Plain counts from what they chose to record. No inference, scoring or
/// advice is derived here.
class WellnessTodaySummary {
  const WellnessTodaySummary({
    required this.checkedInToday,
    required this.streakDays,
    required this.weekCount,
    required this.weekMoodAverage,
  });

  static const empty = WellnessTodaySummary(
    checkedInToday: false,
    streakDays: 0,
    weekCount: 0,
    weekMoodAverage: null,
  );

  /// At least one check-in on today's local date.
  final bool checkedInToday;

  /// Consecutive local days with a check-in, counting back from today. A
  /// streak that ended yesterday still counts until today is over, so the
  /// number does not drop to zero first thing in the morning.
  final int streakDays;

  /// Check-ins in the last seven days.
  final int weekCount;

  /// Average mood (0-10) over the last seven days, or null with none.
  final double? weekMoodAverage;

  factory WellnessTodaySummary.from(Iterable<MoodEntry> entries, DateTime now) {
    final days = <DateTime>{
      for (final entry in entries)
        if (!entry.timestamp.isAfter(now)) _day(entry.timestamp),
    };
    final today = _day(now);
    final checkedInToday = days.contains(today);

    var cursor = checkedInToday ? today : _previous(today);
    var streak = 0;
    while (days.contains(cursor)) {
      streak++;
      cursor = _previous(cursor);
    }

    final week = MoodSummary(entries, now);
    return WellnessTodaySummary(
      checkedInToday: checkedInToday,
      streakDays: streak,
      weekCount: week.count,
      weekMoodAverage: week.moodAverage,
    );
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  // Calendar arithmetic, not 24-hour subtraction, so daylight-saving days
  // do not skip or repeat a date.
  static DateTime _previous(DateTime day) =>
      DateTime(day.year, day.month, day.day - 1);
}
