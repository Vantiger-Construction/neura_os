// lib/neura_shell/neura_confirmed_action.dart
//
// Small saves Neura may offer to make for her person: a new quest, or a
// kind act logged in Pay It Forward. Unlike the planner, nothing here is
// saved until the person confirms in a dialog. Model output is untrusted,
// so every field is parsed and bounded here.

/// What Neura offers to save.
enum NeuraConfirmedKind {
  addQuest('add_quest'),
  logKindAct('log_kind_act');

  const NeuraConfirmedKind(this.id);
  final String id;

  static NeuraConfirmedKind? byId(Object? id) {
    for (final kind in values) {
      if (kind.id == id) return kind;
    }
    return null;
  }
}

class NeuraConfirmedAction {
  const NeuraConfirmedAction._({
    required this.kind,
    this.title = '',
    this.details = '',
    this.category = 'other',
    this.note = '',
  });

  static const int maxTitle = 80;
  static const int maxText = 280;

  /// The Pay It Forward categories, as its own dialog offers them.
  static const List<String> kindActCategories = <String>[
    'kind text',
    'helped someone',
    'donated',
    'volunteered',
    'other',
  ];

  final NeuraConfirmedKind kind;

  /// add_quest: the quest's title and optional details.
  final String title;
  final String details;

  /// log_kind_act: one of [kindActCategories], and an optional note.
  final String category;
  final String note;

  /// Parses a tool call. Returns the action, or a short reason for Neura.
  static ({NeuraConfirmedAction? action, String? error}) parse(
    Map<String, dynamic> input,
  ) {
    final kind = NeuraConfirmedKind.byId(input['action']);
    switch (kind) {
      case NeuraConfirmedKind.addQuest:
        final title = _line(input['title'], maxTitle);
        if (title.isEmpty) {
          return (action: null, error: 'add_quest needs a short title.');
        }
        return (
          action: NeuraConfirmedAction._(
            kind: kind!,
            title: title,
            details: _line(input['details'], maxText),
          ),
          error: null,
        );
      case NeuraConfirmedKind.logKindAct:
        final raw = input['category'];
        final category = raw == null ? 'other' : raw.toString().trim();
        if (!kindActCategories.contains(category)) {
          return (action: null, error: 'unknown category "$raw".');
        }
        return (
          action: NeuraConfirmedAction._(
            kind: kind!,
            category: category,
            note: _line(input['note'], maxText),
          ),
          error: null,
        );
      case null:
        return (
          action: null,
          error: 'action must be "add_quest" or "log_kind_act".',
        );
    }
  }

  Map<String, Object?> toArguments() => {
        'action': kind.id,
        if (kind == NeuraConfirmedKind.addQuest) 'title': title,
        if (details.isNotEmpty) 'details': details,
        if (kind == NeuraConfirmedKind.logKindAct) 'category': category,
        if (note.isNotEmpty) 'note': note,
      };

  /// What the confirm dialog says.
  ({String title, String message, String approve}) get prompt => switch (kind) {
        NeuraConfirmedKind.addQuest => (
            title: 'Add this quest?',
            message: details.isEmpty
                ? 'Add “$title” to your quests?'
                : 'Add “$title” to your quests? $details',
            approve: 'Add quest',
          ),
        NeuraConfirmedKind.logKindAct => (
            title: 'Log this kind act?',
            message: note.isEmpty
                ? 'Log a kind act (${_label(category)}) in Pay It Forward?'
                : 'Log a kind act (${_label(category)}) in Pay It Forward: '
                    '“$note”?',
            approve: 'Log it',
          ),
      };

  static String _label(String category) =>
      category[0].toUpperCase() + category.substring(1);

  static final RegExp _control = RegExp(r'[\u0000-\u001F\u007F]');

  static String _line(Object? raw, int max) {
    if (raw is! String) return '';
    final text =
        raw.replaceAll(_control, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.runes.length <= max) return text;
    return String.fromCharCodes(text.runes.take(max)).trimRight();
  }
}
