/// What kind of thing a planner entry is.
enum NeuraPlannerKind {
  appointment('appointment', 'Appointment'),
  bill('bill', 'Bill due'),
  event('event', 'Event'),
  note('note', 'Note');

  const NeuraPlannerKind(this.id, this.label);

  /// Stable id used in storage and by Neura's planner tool.
  final String id;
  final String label;

  static NeuraPlannerKind? byId(String? id) {
    for (final kind in values) {
      if (kind.id == id) return kind;
    }
    return null;
  }
}

/// One entry in Neura's private, on-device daily planner: an appointment, a
/// bill that is due, an event, or a note jotted on a day.
///
/// An entry is kept as a local calendar day plus an optional local time of
/// day, so "Tuesday at 3 pm" stays Tuesday at 3 pm across time zones and
/// daylight-saving changes. An entry with no time is for the whole day.
class NeuraPlannerEntry {
  NeuraPlannerEntry({
    required this.id,
    this.kind = NeuraPlannerKind.event,
    required String title,
    required DateTime day,
    int? minutes,
    String note = '',
    required this.createdAt,
    DateTime? updatedAt,
    this.remind = false,
    this.addedByNeura = false,
  })  : title = cleanTitle(title),
        day = DateTime(day.year, day.month, day.day),
        minutes = minutes?.clamp(0, 24 * 60 - 1),
        note = cleanNote(note),
        updatedAt = updatedAt ?? createdAt;

  static const int maxTitle = 120;
  static const int maxNote = 280;

  final String id;
  final NeuraPlannerKind kind;
  final String title;

  /// Local calendar day, at midnight.
  final DateTime day;

  /// Minutes after local midnight, or null for an all-day event.
  final int? minutes;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// True when the person wants a reminder: at the start time, or at
  /// [allDayReminderHour] on the day for an entry without a time.
  final bool remind;

  /// True when Neura saved or last changed this event for the person.
  final bool addedByNeura;

  static const int allDayReminderHour = 9;

  bool get allDay => minutes == null;

  /// When the reminder should fire, or null when none is wanted.
  DateTime? get reminderAt {
    if (!remind) return null;
    return minutes == null
        ? DateTime(day.year, day.month, day.day, allDayReminderHour)
        : start;
  }

  /// Local start time; midnight for an all-day event.
  DateTime get start => minutes == null
      ? day
      : DateTime(day.year, day.month, day.day, minutes! ~/ 60, minutes! % 60);

  NeuraPlannerEntry copyWith({
    NeuraPlannerKind? kind,
    String? title,
    DateTime? day,
    int? minutes,
    bool clearTime = false,
    String? note,
    bool? remind,
    DateTime? updatedAt,
    bool? addedByNeura,
  }) {
    return NeuraPlannerEntry(
      id: id,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      day: day ?? this.day,
      minutes: clearTime ? null : (minutes ?? this.minutes),
      note: note ?? this.note,
      createdAt: createdAt,
      remind: remind ?? this.remind,
      updatedAt: updatedAt ?? this.updatedAt,
      addedByNeura: addedByNeura ?? this.addedByNeura,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.id,
        'title': title,
        'day': dayKey(day),
        if (minutes != null) 'minutes': minutes,
        if (note.isNotEmpty) 'note': note,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (remind) 'remind': true,
        if (addedByNeura) 'addedByNeura': true,
      };

  factory NeuraPlannerEntry.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    return NeuraPlannerEntry(
      id: json['id'] as String,
      kind: NeuraPlannerKind.byId(json['kind'] as String?) ??
          NeuraPlannerKind.event,
      title: json['title'] as String? ?? '',
      day: parseDayKey(json['day'] as String),
      minutes: (json['minutes'] as num?)?.toInt(),
      note: json['note'] as String? ?? '',
      createdAt: createdAt,
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      remind: json['remind'] == true,
      addedByNeura: json['addedByNeura'] == true,
    );
  }

  static String dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// Parses `YYYY-MM-DD` into a local day; throws [FormatException].
  static DateTime parseDayKey(String key) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(key);
    if (match == null) throw FormatException('Not a calendar day: $key');
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final dayOfMonth = int.parse(match[3]!);
    final day = DateTime(year, month, dayOfMonth);
    if (day.year != year || day.month != month || day.day != dayOfMonth) {
      throw FormatException('Not a calendar day: $key');
    }
    return day;
  }

  static final RegExp _control = RegExp(r'[\u0000-\u001F\u007F]');

  /// One line, trimmed, without control characters, at most [maxTitle].
  static String cleanTitle(String raw) => _clip(
      raw.replaceAll(_control, ' ').replaceAll(RegExp(r'\s+'), ' '), maxTitle);

  /// Trimmed, without control characters except line breaks, at most
  /// [maxNote].
  static String cleanNote(String raw) => _clip(
      raw
          .replaceAll('\r\n', '\n')
          .replaceAll(RegExp(r'[\u0000-\u0009\u000B-\u001F\u007F]'), ' '),
      maxNote);

  static String _clip(String text, int max) {
    final trimmed = text.trim();
    if (trimmed.runes.length <= max) return trimmed;
    return String.fromCharCodes(trimmed.runes.take(max)).trimRight();
  }
}
