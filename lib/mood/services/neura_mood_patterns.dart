import 'dart:math' as math;

import '../../modules/mood/mood_models.dart';
import '../../relationships/services/crisis_text_scan.dart';

/// One plain-language pattern in someone's own check-ins.
class NeuraMoodPattern {
  final String text;

  /// How strong the pattern is, for ordering (larger first).
  final double weight;

  const NeuraMoodPattern(this.text, this.weight);
}

/// What lifts you: simple, honest statistics over the last [window] of mood
/// check-ins. Each finding needs enough data on both sides of a comparison,
/// and is phrased as a pattern, never a rule or a diagnosis.
class NeuraMoodPatterns {
  const NeuraMoodPatterns._();

  static const window = Duration(days: 90);
  static const minimumEntries = 14;
  static const minimumGroup = 5;

  static const _weekdays = [
    'Mondays',
    'Tuesdays',
    'Wednesdays',
    'Thursdays',
    'Fridays',
    'Saturdays',
    'Sundays',
  ];

  static const _stopWords = {
    'the',
    'and',
    'but',
    'was',
    'were',
    'with',
    'that',
    'this',
    'have',
    'had',
    'for',
    'just',
    'very',
    'really',
    'today',
    'feel',
    'felt',
    'feeling',
    'day',
    'got',
    'get',
    'did',
    'not',
    'too',
    'also',
    'from',
    'about',
    'some',
    'then',
    'went',
    'bit',
    'lot',
    'still',
    'again',
    'they',
    'them',
    'there',
    'what',
  };

  static double _mean(Iterable<num> values) {
    // fold, not reduce: a List<int> passed as Iterable<num> cannot take a
    // (num, num) => num combiner at runtime.
    var sum = 0.0;
    var count = 0;
    for (final value in values) {
      sum += value;
      count++;
    }
    return count == 0 ? 0 : sum / count;
  }

  static String _points(double diff) {
    final rounded = (diff * 2).round() / 2; // nearest half point
    final text = rounded == rounded.roundToDouble()
        ? rounded.toStringAsFixed(0)
        : rounded.toStringAsFixed(1);
    return rounded == 1 ? '1 point' : '$text points';
  }

  /// Patterns in [entries] as of [now], strongest first. Empty with too
  /// little data.
  static List<NeuraMoodPattern> find(List<MoodEntry> entries, DateTime now) {
    final recent = entries
        .where((e) =>
            !e.timestamp.isAfter(now) && now.difference(e.timestamp) <= window)
        .toList();
    if (recent.length < minimumEntries) return const [];
    final found = <NeuraMoodPattern>[
      ...?_sleep(recent),
      ...?_energy(recent),
      ...?_weekday(recent),
      ...?_timeOfDay(recent),
      ..._words(recent),
    ]..sort((a, b) => b.weight.compareTo(a.weight));
    return found.take(5).toList();
  }

  static List<NeuraMoodPattern>? _sleep(List<MoodEntry> entries) {
    final rested = entries.where((e) => (e.sleepHours ?? -1) >= 7).toList();
    final short = entries
        .where((e) => e.sleepHours != null && e.sleepHours! < 7)
        .toList();
    if (rested.length < minimumGroup || short.length < minimumGroup) {
      return null;
    }
    final diff = _mean(rested.map((e) => e.mood0to10)) -
        _mean(short.map((e) => e.mood0to10));
    if (diff.abs() < 1) return null;
    return [
      NeuraMoodPattern(
        diff > 0
            ? 'Your mood averages ${_points(diff)} higher after 7 or more '
                'hours of sleep.'
            : 'Interestingly, your mood averages ${_points(-diff)} higher '
                'after shorter nights.',
        diff.abs(),
      ),
    ];
  }

  static List<NeuraMoodPattern>? _energy(List<MoodEntry> entries) {
    final pairs = entries.where((e) => e.energy0to10 != null).toList();
    if (pairs.length < minimumEntries) return null;
    final xs = pairs.map((e) => e.energy0to10!.toDouble()).toList();
    final ys = pairs.map((e) => e.mood0to10.toDouble()).toList();
    final mx = _mean(xs);
    final my = _mean(ys);
    var cov = 0.0, vx = 0.0, vy = 0.0;
    for (var i = 0; i < xs.length; i++) {
      cov += (xs[i] - mx) * (ys[i] - my);
      vx += (xs[i] - mx) * (xs[i] - mx);
      vy += (ys[i] - my) * (ys[i] - my);
    }
    if (vx == 0 || vy == 0) return null;
    final r = cov / math.sqrt(vx * vy);
    if (r < 0.45) return null;
    return [
      NeuraMoodPattern(
        'Your mood and energy tend to rise and fall together, so rest '
        'may help your mood as much as anything.',
        r * 2,
      ),
    ];
  }

  static List<NeuraMoodPattern>? _weekday(List<MoodEntry> entries) {
    final byDay = <int, List<int>>{};
    for (final e in entries) {
      byDay.putIfAbsent(e.timestamp.weekday, () => []).add(e.mood0to10);
    }
    final days = byDay.entries.where((d) => d.value.length >= 3).toList();
    if (days.length < 3) return null;
    days.sort((a, b) => _mean(a.value).compareTo(_mean(b.value)));
    final low = days.first;
    final high = days.last;
    final diff = _mean(high.value) - _mean(low.value);
    if (diff < 1.2) return null;
    return [
      NeuraMoodPattern(
        '${_weekdays[high.key - 1]} tend to be your brighter days, and '
        '${_weekdays[low.key - 1].toLowerCase()} a little heavier.',
        diff * 0.8,
      ),
    ];
  }

  static List<NeuraMoodPattern>? _timeOfDay(List<MoodEntry> entries) {
    final morning = entries.where((e) => e.timestamp.hour < 12).toList();
    final evening = entries.where((e) => e.timestamp.hour >= 17).toList();
    if (morning.length < minimumGroup || evening.length < minimumGroup) {
      return null;
    }
    final diff = _mean(morning.map((e) => e.mood0to10)) -
        _mean(evening.map((e) => e.mood0to10));
    if (diff.abs() < 1) return null;
    return [
      NeuraMoodPattern(
        diff > 0
            ? 'Mornings tend to feel better for you than evenings.'
            : 'You tend to feel better as the day goes on.',
        diff.abs() * 0.7,
      ),
    ];
  }

  /// Words from check-in notes that show up on noticeably better days.
  static List<NeuraMoodPattern> _words(List<MoodEntry> entries) {
    final overall = _mean(entries.map((e) => e.mood0to10));
    final moods = <String, List<int>>{};
    for (final e in entries) {
      final note = e.note.toLowerCase();
      if (note.isEmpty || CrisisTextScan.of(note).crisis) continue;
      final words = RegExp(r"[a-z']{3,}")
          .allMatches(note)
          .map((m) => m.group(0)!)
          .where((w) => !_stopWords.contains(w))
          .toSet();
      for (final word in words) {
        moods.putIfAbsent(word, () => []).add(e.mood0to10);
      }
    }
    final lifts = <NeuraMoodPattern>[];
    for (final MapEntry(key: word, value: values) in moods.entries) {
      if (values.length < 3) continue;
      final diff = _mean(values) - overall;
      if (diff < 1.2) continue;
      lifts.add(NeuraMoodPattern(
        'Days you mention "$word" average ${_points(diff)} above your usual.',
        diff,
      ));
    }
    lifts.sort((a, b) => b.weight.compareTo(a.weight));
    return lifts.take(2).toList();
  }
}
