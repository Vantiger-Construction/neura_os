import '../care/models/trusted_contact.dart';
import '../mood/services/neura_mood_weather.dart';
import '../profiles/local_profile_service.dart';
import '../startup/neura_prefs_cache.dart';

/// Reach-out nudges: after a heavy week (overcast or rain mood weather),
/// Neura may gently suggest messaging someone from the user's own trusted
/// contacts, with starter lines to copy. She never contacts anyone herself,
/// and professionals are left to the care tools.
class NeuraReachOut {
  const NeuraReachOut._();

  static const lastKey = 'neura.reach_out.last';
  static const cooldown = Duration(days: 5);

  /// A friend or family contact to suggest, rotating by day; null when it
  /// is not the moment.
  static TrustedContact? suggest({
    required List<TrustedContact> contacts,
    required NeuraMoodWeather weather,
    required DateTime now,
    DateTime? lastNudge,
  }) {
    if (LocalProfileService.instance.enabled) return null;
    if (weather != NeuraMoodWeather.rain &&
        weather != NeuraMoodWeather.overcast) {
      return null;
    }
    if (lastNudge != null && now.difference(lastNudge) < cooldown) return null;
    final people = contacts
        .where((c) => !c.isProfessional && c.name.trim().isNotEmpty)
        .toList();
    if (people.isEmpty) return null;
    return people[now.difference(DateTime(2000)).inDays % people.length];
  }

  static DateTime? get lastNudge => DateTime.tryParse(
        NeuraPrefsCache.prefsOrNull?.getString(lastKey) ?? '',
      );

  static Future<void> markNudged(DateTime now) =>
      NeuraPrefsCache.prefs.setString(lastKey, now.toIso8601String());

  /// Short, low-pressure openers the user can copy and adapt.
  static List<String> starters(String name) {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return [
      'Hey $first, I was just thinking about you. How are you doing?',
      'Hi $first, it has been a bit of a rough week here. Up for a chat or '
          'a call sometime soon?',
      "Hey $first, no news, I just wanted to say hi. Coffee or a walk "
          'this week?',
    ];
  }
}
