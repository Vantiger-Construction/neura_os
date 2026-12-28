import 'neura_planner_entry.dart';

/// What Neura asked to do in the planner: add an entry, or change one.
enum NeuraPlannerAction {
  add('add'),
  change('change');

  const NeuraPlannerAction(this.id);
  final String id;

  static NeuraPlannerAction? byId(Object? id) {
    for (final action in values) {
      if (action.id == id) return action;
    }
    return null;
  }
}

/// A planner change Neura proposed with her `keep_planner` tool, checked
/// and cleaned. Model output is untrusted: every field is parsed here and
/// anything unexpected is refused or dropped. She can add and change
/// entries, never remove them.
class NeuraPlannerRequest {
  const NeuraPlannerRequest._({
    required this.action,
    this.kind,
    this.title,
    this.day,
    this.minutes,
    this.clearTime = false,
    this.note,
    this.remind,
    this.matchTitle,
    this.matchDay,
    this.entryId,
  });

  final NeuraPlannerAction action;
  final NeuraPlannerKind? kind;
  final String? title;
  final DateTime? day;
  final int? minutes;

  /// Change only: make the entry all-day.
  final bool clearTime;
  final String? note;
  final bool? remind;

  /// Change only: words from the title of the entry to change.
  final String? matchTitle;

  /// Change only: the day the entry to change is on now.
  final DateTime? matchDay;

  /// Change only: the entry the app matched, once resolved on the device.
  final String? entryId;

  /// How far ahead Neura may plan.
  static const int maxYearsAhead = 10;

  /// Parses a tool call. Returns the request, or a short reason for Neura
  /// when the call cannot be used.
  static ({NeuraPlannerRequest? request, String? error}) parse(
    Map<String, dynamic> input, {
    DateTime? now,
  }) {
    final today = _dayOf(now ?? DateTime.now());
    final action = NeuraPlannerAction.byId(input['action']);
    if (action == null) {
      return (request: null, error: 'action must be "add" or "change".');
    }
    final kindRaw = input['kind'];
    final kind = NeuraPlannerKind.byId(kindRaw?.toString());
    if (kindRaw != null && kind == null) {
      return (request: null, error: 'unknown kind "$kindRaw".');
    }
    final titleRaw = input['title'];
    final title =
        titleRaw is String ? NeuraPlannerEntry.cleanTitle(titleRaw) : null;
    final noteRaw = input['note'];
    final note =
        noteRaw is String ? NeuraPlannerEntry.cleanNote(noteRaw) : null;
    final remindRaw = input['remind'];
    final remind = remindRaw is bool ? remindRaw : null;

    final day = _parseDay(input['date'], today);
    if (day.error != null) return (request: null, error: day.error);
    final time = _parseTime(input['time']);
    if (time.error != null) return (request: null, error: time.error);

    if (action == NeuraPlannerAction.add) {
      if (title == null || title.isEmpty) {
        return (request: null, error: 'add needs a short title.');
      }
      if (day.value == null) {
        return (request: null, error: 'add needs a date (YYYY-MM-DD).');
      }
      if (day.value!.isBefore(today)) {
        return (request: null, error: 'that date has already passed.');
      }
      return (
        request: NeuraPlannerRequest._(
          action: action,
          kind: kind ?? NeuraPlannerKind.event,
          title: title,
          day: day.value,
          minutes: time.minutes,
          note: note ?? '',
          remind: remind ?? false,
        ),
        error: null,
      );
    }

    final matchRaw = input['match_title'];
    final matchTitle =
        matchRaw is String ? NeuraPlannerEntry.cleanTitle(matchRaw) : '';
    final matchDay = _parseDay(input['match_date'], today);
    if (matchDay.error != null) return (request: null, error: matchDay.error);
    if (_words(matchTitle).isEmpty && matchDay.value == null) {
      return (
        request: null,
        error: 'change needs match_title or match_date to find the entry.',
      );
    }
    if (title != null && title.isEmpty) {
      return (request: null, error: 'the new title is empty.');
    }
    final changes = kind != null ||
        title != null ||
        day.value != null ||
        time.minutes != null ||
        time.allDay ||
        note != null ||
        remind != null;
    if (!changes) {
      return (request: null, error: 'change needs at least one new value.');
    }
    if (day.value != null && day.value!.isBefore(today)) {
      return (request: null, error: 'that date has already passed.');
    }
    return (
      request: NeuraPlannerRequest._(
        action: action,
        kind: kind,
        title: title,
        day: day.value,
        minutes: time.minutes,
        clearTime: time.allDay,
        note: note,
        remind: remind,
        matchTitle: matchTitle,
        matchDay: matchDay.value,
      ),
      error: null,
    );
  }

  /// Entries a change could mean: on [matchDay] when given (otherwise from
  /// [now]'s day on), and containing every word of [matchTitle].
  List<NeuraPlannerEntry> matches(
    List<NeuraPlannerEntry> entries, {
    DateTime? now,
  }) {
    final today = _dayOf(now ?? DateTime.now());
    final words = _words(matchTitle ?? '');
    return [
      for (final entry in entries)
        if ((matchDay == null
                ? !entry.day.isBefore(today)
                : entry.day == matchDay) &&
            words.every(_words(entry.title).contains))
          entry,
    ];
  }

  /// This change, pointed at the entry with [id].
  NeuraPlannerRequest withEntry(String id) => NeuraPlannerRequest._(
        action: action,
        kind: kind,
        title: title,
        day: day,
        minutes: minutes,
        clearTime: clearTime,
        note: note,
        remind: remind,
        matchTitle: matchTitle,
        matchDay: matchDay,
        entryId: id,
      );

  /// [entry] with this change applied.
  NeuraPlannerEntry applyTo(NeuraPlannerEntry entry) => entry.copyWith(
        kind: kind,
        title: title,
        day: day,
        minutes: minutes,
        clearTime: clearTime,
        note: note,
        remind: remind,
        addedByNeura: true,
      );

  /// Plain values for the chat screen's tool command.
  Map<String, Object?> toArguments() => {
        'action': action.id,
        if (kind != null) 'kind': kind!.id,
        if (title != null) 'title': title,
        if (day != null) 'date': NeuraPlannerEntry.dayKey(day!),
        if (minutes != null) 'time': _timeKey(minutes!),
        if (clearTime) 'time': 'all_day',
        if (note != null) 'note': note,
        if (remind != null) 'remind': remind,
        if (matchTitle != null && matchTitle!.isNotEmpty)
          'match_title': matchTitle,
        if (matchDay != null) 'match_date': NeuraPlannerEntry.dayKey(matchDay!),
        if (entryId != null) 'entry_id': entryId,
      };

  /// Reads [toArguments] back. Returns null when anything is off. A date
  /// that has passed since the reply began is refused here too.
  static NeuraPlannerRequest? fromArguments(
    Map<String, dynamic> arguments, {
    DateTime? now,
  }) {
    final parsed = parse(arguments, now: now).request;
    if (parsed == null) return null;
    final id = arguments['entry_id'];
    if (parsed.action == NeuraPlannerAction.change) {
      return id is String && id.isNotEmpty ? parsed.withEntry(id) : null;
    }
    return id == null ? parsed : null;
  }

  static DateTime _dayOf(DateTime time) =>
      DateTime(time.year, time.month, time.day);

  static ({DateTime? value, String? error}) _parseDay(
      Object? raw, DateTime today) {
    if (raw == null) return (value: null, error: null);
    if (raw is! String) return (value: null, error: 'dates are YYYY-MM-DD.');
    final text = raw.trim();
    if (text.isEmpty) return (value: null, error: null);
    try {
      final day = NeuraPlannerEntry.parseDayKey(text);
      if (day.isAfter(DateTime(today.year + maxYearsAhead, 12, 31))) {
        return (value: null, error: 'that date is too far ahead.');
      }
      return (value: day, error: null);
    } on FormatException {
      return (value: null, error: '"$text" is not a date (YYYY-MM-DD).');
    }
  }

  static ({int? minutes, bool allDay, String? error}) _parseTime(Object? raw) {
    if (raw == null) return (minutes: null, allDay: false, error: null);
    if (raw is! String) {
      return (minutes: null, allDay: false, error: 'times are HH:MM.');
    }
    final text = raw.trim().toLowerCase();
    if (text.isEmpty) return (minutes: null, allDay: false, error: null);
    if (text == 'all_day' || text == 'all day') {
      return (minutes: null, allDay: true, error: null);
    }
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text);
    final hour = match == null ? null : int.parse(match[1]!);
    final minute = match == null ? null : int.parse(match[2]!);
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      return (
        minutes: null,
        allDay: false,
        error: '"$raw" is not a 24-hour time (HH:MM).',
      );
    }
    return (minutes: hour * 60 + minute, allDay: false, error: null);
  }

  static String _timeKey(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  static Set<String> _words(String text) => {
        for (final word in text
            .toLowerCase()
            .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
          if (word.isNotEmpty) word,
      };
}
