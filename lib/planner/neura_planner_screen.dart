import 'package:flutter/material.dart';

import '../notifications/neura_notifications_prefs.dart';
import '../notifications/neura_notifications_service.dart';
import 'neura_planner_entry.dart';
import 'neura_planner_store.dart';

IconData plannerKindIcon(NeuraPlannerKind kind) => switch (kind) {
      NeuraPlannerKind.appointment => Icons.event_available_outlined,
      NeuraPlannerKind.bill => Icons.receipt_long_outlined,
      NeuraPlannerKind.event => Icons.celebration_outlined,
      NeuraPlannerKind.note => Icons.sticky_note_2_outlined,
    };

/// The person's daily planner: appointments, bills that are due, events and
/// notes, earliest first. Everything stays on this device.
class NeuraPlannerScreen extends StatefulWidget {
  const NeuraPlannerScreen({super.key, this.store, this.highlightId});

  /// Defaults to [NeuraPlannerStore.instance].
  final NeuraPlannerStore? store;

  /// An entry to point out, such as one Neura just saved.
  final String? highlightId;

  @override
  State<NeuraPlannerScreen> createState() => _NeuraPlannerScreenState();
}

class _NeuraPlannerScreenState extends State<NeuraPlannerScreen> {
  NeuraPlannerStore get _store => widget.store ?? NeuraPlannerStore.instance;

  List<NeuraPlannerEntry> _entries = const [];
  bool _loading = true;
  bool _unavailable = false;
  bool _showEarlier = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _store.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final entries = await _store.all();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
        _unavailable = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _loading = false;
        _unavailable = true;
      });
    }
  }

  void _say(String text, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _edit([NeuraPlannerEntry? entry]) async {
    final result = await showDialog<_EditorResult>(
      context: context,
      builder: (_) => NeuraPlannerEditor(entry: entry),
    );
    if (result == null || !mounted) return;
    try {
      if (result.delete) {
        final removed = await _store.delete(entry!.id);
        if (!mounted || removed == null) return;
        _say(
          'Removed "${removed.title}".',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _store.restore(removed),
          ),
        );
        return;
      }
      final draft = result.entry!;
      if (entry == null) {
        await _store.create(
          kind: draft.kind,
          title: draft.title,
          day: draft.day,
          minutes: draft.minutes,
          note: draft.note,
          remind: draft.remind,
        );
      } else {
        await _store.update(draft.copyWith(addedByNeura: false));
      }
    } catch (_) {
      if (mounted) _say('The planner could not be saved on this device.');
    }
  }

  Future<void> _turnOnReminders() async {
    final controller = NeuraNotificationsPrefsController.instance;
    await controller
        .update(controller.prefs.value.copyWith(plannerReminderEnabled: true));
    try {
      await _store.syncAllReminders();
    } catch (_) {}
  }

  String _dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final difference = DateTime(day.year, day.month, day.day)
        .difference(today)
        .inHours
        .round();
    if (difference.abs() < 12) return 'Today';
    if ((difference - 24).abs() < 12) return 'Tomorrow';
    if ((difference + 24).abs() < 12) return 'Yesterday';
    return MaterialLocalizations.of(context).formatFullDate(day);
  }

  String _subtitle(NeuraPlannerEntry entry) {
    final parts = <String>[
      entry.kind.label,
      if (entry.minutes != null)
        MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay(hour: entry.minutes! ~/ 60, minute: entry.minutes! % 60))
      else
        'All day',
      if (entry.addedByNeura) 'Added by Neura',
    ];
    final first = parts.join(' · ');
    return entry.note.isEmpty ? first : '$first\n${entry.note}';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final earlier = _entries.where((e) => e.day.isBefore(today)).toList();
    final visible = _showEarlier
        ? _entries
        : _entries.where((e) => !e.day.isBefore(today)).toList();
    final wantsReminders = _entries.any(
        (e) => e.reminderAt != null && e.reminderAt!.isAfter(DateTime.now()));

    final children = <Widget>[];
    if (wantsReminders &&
        NeuraNotificationsService.instance.platformSupported) {
      children.add(ValueListenableBuilder<NeuraNotificationsPrefs>(
        valueListenable: NeuraNotificationsPrefsController.instance.prefs,
        builder: (context, prefs, _) => prefs.plannerReminderEnabled
            ? const SizedBox.shrink()
            : Card(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: ListTile(
                  leading: const Icon(Icons.notifications_off_outlined),
                  title: const Text('Planner reminders are off'),
                  subtitle: const Text(
                      'Turn them on to get a notice when something is due.'),
                  trailing: TextButton(
                    onPressed: _turnOnReminders,
                    child: const Text('Turn on'),
                  ),
                ),
              ),
      ));
    }
    if (earlier.isNotEmpty) {
      children.add(Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _showEarlier = !_showEarlier),
          icon: Icon(_showEarlier ? Icons.expand_less : Icons.history),
          label: Text(_showEarlier
              ? 'Hide earlier'
              : 'Show earlier (${earlier.length})'),
        ),
      ));
    }
    DateTime? lastDay;
    for (final entry in visible) {
      if (lastDay == null || entry.day != lastDay) {
        lastDay = entry.day;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            _dayLabel(entry.day),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ));
      }
      children.add(ListTile(
        key: ValueKey<String>('planner-${entry.id}'),
        selected: entry.id == widget.highlightId,
        leading: Icon(plannerKindIcon(entry.kind)),
        title: Text(entry.title),
        subtitle: Text(_subtitle(entry)),
        isThreeLine: entry.note.isNotEmpty,
        trailing: entry.remind
            ? const Tooltip(
                message: 'Reminder set',
                child: Icon(Icons.notifications_active_outlined),
              )
            : null,
        onTap: () => _edit(entry),
      ));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('My planner')),
      floatingActionButton: _unavailable
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _unavailable
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'The planner is not available right now.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : visible.isEmpty && children.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Nothing planned yet.\nAdd an appointment, a bill '
                          'that is due, or a note. You can also ask Neura.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 88),
                      children: children,
                    ),
    );
  }
}

class _EditorResult {
  const _EditorResult.save(NeuraPlannerEntry this.entry) : delete = false;
  const _EditorResult.delete()
      : entry = null,
        delete = true;

  final NeuraPlannerEntry? entry;
  final bool delete;
}

/// Adds or changes one planner entry. Returns null when cancelled.
@visibleForTesting
class NeuraPlannerEditor extends StatefulWidget {
  const NeuraPlannerEditor({super.key, this.entry});

  final NeuraPlannerEntry? entry;

  @override
  State<NeuraPlannerEditor> createState() => _NeuraPlannerEditorState();
}

class _NeuraPlannerEditorState extends State<NeuraPlannerEditor> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  late NeuraPlannerKind _kind;
  late DateTime _day;
  TimeOfDay? _time;
  late bool _remind;
  String? _error;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    final now = DateTime.now();
    _title = TextEditingController(text: entry?.title ?? '');
    _note = TextEditingController(text: entry?.note ?? '');
    _kind = entry?.kind ?? NeuraPlannerKind.appointment;
    _day = entry?.day ?? DateTime(now.year, now.month, now.day);
    _time = entry?.minutes == null
        ? null
        : TimeOfDay(hour: entry!.minutes! ~/ 60, minute: entry.minutes! % 60);
    _remind = entry?.remind ?? false;
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(_day.year - 5),
      lastDate: DateTime(DateTime.now().year + 10),
    );
    if (picked != null && mounted) setState(() => _day = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _confirmDelete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this from your planner?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      Navigator.pop(context, const _EditorResult.delete());
    }
  }

  void _save() {
    final title = NeuraPlannerEntry.cleanTitle(_title.text);
    if (title.isEmpty) {
      setState(() => _error = 'Give it a short title.');
      return;
    }
    final minutes = _time == null ? null : _time!.hour * 60 + _time!.minute;
    final base = widget.entry ??
        NeuraPlannerEntry(
          id: '',
          title: title,
          day: _day,
          createdAt: DateTime.now(),
        );
    Navigator.pop(
      context,
      _EditorResult.save(base.copyWith(
        kind: _kind,
        title: title,
        day: _day,
        minutes: minutes,
        clearTime: minutes == null,
        note: _note.text,
        remind: _remind,
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final material = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.entry == null ? 'Add to planner' : 'Edit entry'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final kind in NeuraPlannerKind.values)
                  ChoiceChip(
                    avatar: Icon(plannerKindIcon(kind), size: 18),
                    label: Text(kind.label),
                    selected: _kind == kind,
                    onSelected: (_) => setState(() => _kind = kind),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              autofocus: widget.entry == null,
              maxLength: NeuraPlannerEntry.maxTitle,
              decoration: InputDecoration(
                labelText: 'What is it?',
                errorText: _error,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(material.formatFullDate(_day)),
              onTap: _pickDay,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text(
                  _time == null ? 'All day' : material.formatTimeOfDay(_time!)),
              onTap: _pickTime,
              trailing: _time == null
                  ? null
                  : IconButton(
                      tooltip: 'Make it all day',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _time = null),
                    ),
            ),
            TextField(
              controller: _note,
              maxLength: NeuraPlannerEntry.maxNote,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _remind,
              onChanged: (v) => setState(() => _remind = v),
              title: const Text('Remind me'),
              subtitle: Text(_time == null
                  ? 'At ${NeuraPlannerEntry.allDayReminderHour} am that day'
                  : 'At the time it starts'),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.entry != null)
          TextButton(
            onPressed: _confirmDelete,
            child: const Text('Remove'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
