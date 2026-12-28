import '../modules/pay_it_forward/goodwill_models.dart';
import '../planner/neura_planner_entry.dart';
import '../relationships/models/neura_promise.dart';

/// What a notice offers to do. Nothing happens until the person taps it.
enum NeuraNoticeAction {
  /// Turn on the reminder for a planner entry.
  remindMe,
  openPlanner,
  openPromises,
  logKindAct,
}

/// One thing Neura noticed in the person's own planner, promises or kind
/// acts, with one offer.
class NeuraNotice {
  const NeuraNotice({
    required this.id,
    required this.text,
    required this.action,
    this.entryId,
  });

  /// Stable for the day, so "Not now" can hide it.
  final String id;
  final String text;
  final NeuraNoticeAction action;

  /// The planner entry for [NeuraNoticeAction.remindMe].
  final String? entryId;

  String get actionLabel => switch (action) {
        NeuraNoticeAction.remindMe => 'Remind me',
        NeuraNoticeAction.openPlanner => 'Open planner',
        NeuraNoticeAction.openPromises => 'See promises',
        NeuraNoticeAction.logKindAct => 'Log a kind act',
      };
}

/// Works out what Neura could gently offer right now, on this device only.
///
/// Plain rules over what the person recorded themselves: what is due today
/// or tomorrow, a promise due soon, and a kindness streak to keep. No model
/// sees any of it, and nothing is saved here.
abstract final class NeuraNotices {
  static const int maxNotices = 3;

  static List<NeuraNotice> from({
    required DateTime now,
    List<NeuraPlannerEntry> planner = const [],
    List<NeuraPromise> promises = const [],
    List<KindnessAct> kindActs = const [],
    int kindStreak = 0,
    String Function(DateTime time)? formatTime,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final time = formatTime ?? _time;
    final notices = <(int, NeuraNotice)>[];

    for (final entry in planner) {
      final isToday = entry.day == today;
      if (!isToday && entry.day != tomorrow) continue;
      // A timed entry that has already started today is behind them.
      if (isToday && !entry.allDay && !entry.start.isAfter(now)) continue;
      if (entry.kind == NeuraPlannerKind.note) continue;
      final title = '“${_clip(entry.title)}”';
      final when = isToday ? 'today' : 'tomorrow';
      final at = entry.allDay ? '' : ' at ${time(entry.start)}';
      final text = switch (entry.kind) {
        NeuraPlannerKind.bill => 'Your bill $title is due $when.',
        NeuraPlannerKind.appointment => 'You have $title $when$at.',
        _ => '$title is $when$at.',
      };
      final reminderAt = entry.copyWith(remind: true).reminderAt!;
      final canRemind = !entry.remind && reminderAt.isAfter(now);
      notices.add((
        switch (entry.kind) {
              NeuraPlannerKind.bill => 0,
              NeuraPlannerKind.appointment => 1,
              _ => 2,
            } +
            (isToday ? 0 : 10),
        NeuraNotice(
          id: 'planner:${entry.id}:${NeuraPlannerEntry.dayKey(today)}',
          text: canRemind ? '$text Want a reminder?' : text,
          action: canRemind
              ? NeuraNoticeAction.remindMe
              : NeuraNoticeAction.openPlanner,
          entryId: canRemind ? entry.id : null,
        ),
      ));
    }

    for (final promise in promises) {
      final due = promise.dueAt?.toLocal();
      if (promise.status != PromiseStatus.pending || due == null) continue;
      if (!due.isAfter(now) || due.difference(now) > const Duration(days: 1)) {
        continue;
      }
      final day = DateTime(due.year, due.month, due.day) == today
          ? 'today'
          : 'tomorrow';
      notices.add((
        5,
        NeuraNotice(
          id: 'promise:${promise.id}:${NeuraPlannerEntry.dayKey(today)}',
          text: 'Your promise “${_clip(promise.description)}” is due $day at '
              '${time(due)}.',
          action: NeuraNoticeAction.openPromises,
        ),
      ));
    }

    bool keptOn(DateTime day) => kindActs.any((act) {
          final t = act.timestamp.toLocal();
          return DateTime(t.year, t.month, t.day) == day;
        });
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    // Only a streak that is still alive: kept yesterday, not yet today.
    if (kindStreak > 0 && keptOn(yesterday) && !keptOn(today)) {
      notices.add((
        20,
        NeuraNotice(
          id: 'kindness:${NeuraPlannerEntry.dayKey(today)}',
          text: kindStreak == 1
              ? 'You logged a kind act yesterday. One small kindness today '
                  'keeps it going.'
              : 'You have been kind $kindStreak days in a row. One small '
                  'kindness today keeps it going.',
          action: NeuraNoticeAction.logKindAct,
        ),
      ));
    }

    notices.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final n in notices.take(maxNotices)) n.$2];
  }

  static String _clip(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.runes.length <= 60) return line;
    return '${String.fromCharCodes(line.runes.take(59))}…';
  }

  static String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
