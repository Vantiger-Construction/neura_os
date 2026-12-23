/// One part of a personal safety plan, in the order a person works through
/// it during a hard moment. The parts follow the widely used safety
/// planning structure: notice, cope alone, connect, ask, reach
/// professionals, make the space safer, and remember what matters.
enum SafetyPlanSection {
  warningSigns(
    'My warning signs',
    'Thoughts, feelings or situations that tell me a hard time may be '
        'starting.',
  ),
  copingOnMyOwn(
    'Things I can do on my own',
    'Small things that take my mind off it or help me feel steadier.',
  ),
  peopleAndPlaces(
    'People and places that help me feel better',
    'Who I can be around, and where I can go, without having to talk about '
        'it.',
  ),
  peopleToAsk(
    'People I can ask for help',
    'Who I can tell that I’m struggling, and how to reach them.',
  ),
  professionals(
    'Professionals and services',
    'My doctor, therapist or a crisis service, with their numbers.',
  ),
  saferSpace(
    'Making my space safer',
    'Steps that make it harder to act on thoughts of hurting myself.',
  ),
  whatMatters(
    'What matters to me',
    'People, plans and reasons that keep me going.',
  ),
  ;

  const SafetyPlanSection(this.title, this.hint);

  final String title;
  final String hint;
}

/// A person's own safety plan, written by them and kept on this device.
/// Neura never fills it in and never shares it.
class PersonalSafetyPlan {
  PersonalSafetyPlan({
    Map<SafetyPlanSection, List<String>>? entries,
    this.updatedAt,
  }) : entries = <SafetyPlanSection, List<String>>{
          for (final section in SafetyPlanSection.values)
            section: List<String>.unmodifiable(
              (entries?[section] ?? const <String>[])
                  .map((item) => item.trim())
                  .where((item) => item.isNotEmpty)
                  .take(maxItemsPerSection),
            ),
        };

  /// Keeps each part short enough to read in a hard moment.
  static const maxItemsPerSection = 12;
  static const maxItemLength = 280;

  final Map<SafetyPlanSection, List<String>> entries;
  final DateTime? updatedAt;

  List<String> operator [](SafetyPlanSection section) => entries[section]!;

  bool get isEmpty => entries.values.every((items) => items.isEmpty);

  PersonalSafetyPlan withItems(
    SafetyPlanSection section,
    List<String> items,
  ) =>
      PersonalSafetyPlan(
        entries: <SafetyPlanSection, List<String>>{
          ...entries,
          section: items,
        },
        updatedAt: updatedAt,
      );

  Map<String, dynamic> toMap() => <String, dynamic>{
        'v': 1,
        if (updatedAt != null)
          'updatedAt': updatedAt!.toUtc().toIso8601String(),
        'entries': <String, List<String>>{
          for (final section in SafetyPlanSection.values)
            if (entries[section]!.isNotEmpty) section.name: entries[section]!,
        },
      };

  /// Reads a saved plan. Unknown parts and malformed items are skipped, so
  /// a plan saved by a later version still opens.
  factory PersonalSafetyPlan.fromMap(Map<String, dynamic> map) {
    final raw = map['entries'];
    final entries = <SafetyPlanSection, List<String>>{};
    if (raw is Map) {
      for (final section in SafetyPlanSection.values) {
        final items = raw[section.name];
        if (items is List) {
          entries[section] = <String>[
            for (final item in items)
              if (item is String) item,
          ];
        }
      }
    }
    final updated = map['updatedAt'];
    return PersonalSafetyPlan(
      entries: entries,
      updatedAt: updated is String ? DateTime.tryParse(updated) : null,
    );
  }
}
