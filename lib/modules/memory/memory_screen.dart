import 'dart:async';
import '../../companion_tools/companion_locale.dart';
import 'package:flutter/material.dart';
import '../../companion_tools/companion_privacy.dart';

import '../../core/memory/memory_graph_service.dart';
import '../../encrypted_memory/companion_memory_service.dart';
import '../../encrypted_memory/encrypted_memory_session_adapter.dart';
import '../../startup/neura_prefs_cache.dart';
import '../../reliability/safe_boot.dart';

/// Explicitly authored, scoped companion notes. Opening this route does not
/// decrypt memory. Legacy histories remain deletable but are never imported.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.memoryService});

  final CompanionMemoryService? memoryService;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen>
    with WidgetsBindingObserver {
  final _search = TextEditingController();
  final _note = TextEditingController();
  CompanionMemoryService? _memory;
  CompanionMemoryPermission? _viewPermission;
  CompanionMemoryPermission? _activePermission;
  List<EncryptedMemorySessionRecord> _records = const [];
  bool _busy = false;
  String? _status;
  int _epoch = 0;
  TextEditingController? _edit;
  String? _detailsId;
  String? _compareFirst;

  void _localeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    CompanionLocale.changes.addListener(_localeChanged);
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_onSafety);
    CompanionPrivacy.active.addListener(_onSafety);
    SafeBoot.instance.restartRequired.addListener(_onSafety);
  }

  void _onSafety() {
    if (CompanionPrivacy.active.value ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      _clearPrivateView();
    }
  }

  void _clearPrivateView() {
    _epoch++;
    _detailsId = null;
    _compareFirst = null;
    _note.clear();
    _search.clear();
    _edit?.clear();
    _activePermission?.revoke();
    _viewPermission?.revoke();
    if (mounted) setState(() => _records = const []);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _clearPrivateView();
  }

  Future<CompanionMemoryService> _service() async {
    if (_memory != null) return _memory!;
    final memory = widget.memoryService ?? await CompanionMemoryService.local();
    if (!mounted) throw StateError('Memory screen closed.');
    _memory = memory;
    memory.addListener(_onRevoked);
    return memory;
  }

  void _onRevoked() {
    if (!mounted) return;
    try {
      if (_memory?.isAvailable != true) {
        _note.clear();
        _search.clear();
        throw StateError('Memory unavailable.');
      }
      _viewPermission?.requireCurrent();
    } catch (_) {
      if (_edit != null) {
        _epoch++;
        _edit!.clear();
      }
      setState(() {
        _records = const [];
        _status = 'Memory access ended. Review again to continue.';
      });
    }
  }

  Future<void> _review() async {
    if (_busy) return;
    final epoch = _epoch;
    setState(() => _busy = true);
    try {
      final memory = await _service();
      if (!mounted || epoch != _epoch) return;
      _viewPermission?.revoke();
      final permission = memory.authorize(
        CompanionMemoryUse.review,
        directUserGesture: true,
      );
      _activePermission = permission;
      final records = await memory.recall(
        permission,
        use: CompanionMemoryUse.review,
      );
      if (!mounted) return;
      permission.requireCurrent();
      _viewPermission = permission;
      setState(() {
        _records = records;
        _status = records.isEmpty ? 'No companion notes saved.' : null;
      });
    } catch (_) {
      _activePermission?.revoke();
      if (mounted) {
        setState(() {
          _records = const [];
          _status = 'Memory access was not authorized or is unavailable.';
        });
      }
    } finally {
      _activePermission = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remember() async {
    if (_busy || _note.text.trim().isEmpty) return;
    final note = _note.text.trim();
    final epoch = _epoch;
    setState(() => _busy = true);
    try {
      final memory = await _service();
      if (!mounted || epoch != _epoch) return;
      final permission = memory.authorize(
        CompanionMemoryUse.remember,
        directUserGesture: true,
      );
      _activePermission = permission;
      await memory.remember(permission, note);
      if (!mounted) return;
      setState(() {
        _note.clear();
        _status =
            'Note saved, encrypted on this device. Review to see saved notes.';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _status = 'Could not confirm the save. Your draft is still here.',
        );
      }
    } finally {
      _activePermission?.revoke();
      _activePermission = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compare(EncryptedMemorySessionRecord next) async {
    if (_busy) return;
    if (_compareFirst == null) {
      setState(() {
        _compareFirst = next.id;
        _status = ct('Choose another reviewed note to compare.');
      });
      return;
    }
    if (_compareFirst == next.id) {
      setState(() => _compareFirst = null);
      return;
    }
    final first = _records.where((r) => r.id == _compareFirst).firstOrNull;
    _compareFirst = null;
    if (first == null) return;
    final epoch = _epoch;
    final permission = _viewPermission;
    bool current() {
      try {
        permission?.requireCurrent();
        return mounted &&
            epoch == _epoch &&
            permission != null &&
            !CompanionPrivacy.active.value &&
            !SafeBoot.instance.safeMode.value &&
            !SafeBoot.instance.restartRequired.value;
      } catch (_) {
        return false;
      }
    }

    final pulse = ValueNotifier<int>(0);
    final timer =
        Timer.periodic(const Duration(seconds: 1), (_) => pulse.value++);
    String? result;
    try {
      result = await showDialog<String>(
          context: context,
          builder: (dialogContext) => ListenableBuilder(
              listenable: Listenable.merge([
                pulse,
                SafeBoot.instance.safeMode,
                SafeBoot.instance.restartRequired,
                CompanionPrivacy.active,
                if (_memory != null) _memory!
              ]),
              builder: (_, __) => AlertDialog(
                      title: Text(ct('Resolve conflicting memories')),
                      content: SingleChildScrollView(
                          child: current()
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                      Text(ct(
                                          'These are your saved statements. Neura cannot decide which is true. Both may describe different circumstances.')),
                                      const SizedBox(height: 12),
                                      Text(ct('First note')),
                                      SelectableText(first.value),
                                      Text(CompanionLocale.date(
                                          first.createdAtUtc)),
                                      const SizedBox(height: 12),
                                      Text(ct('Second note')),
                                      SelectableText(next.value),
                                      Text(CompanionLocale.date(
                                          next.createdAtUtc)),
                                    ])
                              : Text(ct(
                                  'Memory access ended. Review again to continue.'))),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: Text(ct('Keep both'))),
                        if (current()) ...[
                          TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, 'first'),
                              child: Text(ct('Review first as outdated'))),
                          TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, 'second'),
                              child: Text(ct('Review second as outdated'))),
                          TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, 'correct'),
                              child: Text(ct('Correct second note'))),
                        ],
                      ])));
    } finally {
      timer.cancel();
      pulse.dispose();
    }
    if (!current() || result == null) return;
    if (result == 'correct') {
      await _change(next, forget: false);
    } else {
      await _change(result == 'first' ? first : next,
          forget: false, outdated: true);
    }
  }

  Future<void> _change(EncryptedMemorySessionRecord record,
      {required bool forget, bool outdated = false}) async {
    if (_busy) return;
    final epoch = _epoch;
    final edit = TextEditingController(text: forget ? '' : record.value);
    _edit = edit;
    final route = DialogRoute<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(forget
                    ? ct("Forget this note?")
                    : outdated
                        ? ct("Mark this note outdated?")
                        : ct("Correct this note")),
                content: forget
                    ? Text(ct(
                        "Delete this note from this device. Existing memory permissions will end."))
                    : outdated
                        ? Text(ct(
                            "Keep this note for your review, but exclude it from future companion-memory prompts. You can correct it later to make it current again."))
                        : TextField(
                            controller: edit,
                            maxLength: 1000,
                            decoration: InputDecoration(
                                labelText: ct("Replacement note"))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(ct("Cancel"))),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(forget
                          ? ct("Forget note")
                          : outdated
                              ? ct("Mark outdated")
                              : ct("Save correction")))
                ]));
    final confirmed = await Navigator.of(context).push(route);
    await route.completed;
    final replacement = outdated ? record.value : edit.text;
    _edit = null;
    edit.dispose();
    if (confirmed != true || !mounted || epoch != _epoch) return;
    setState(() => _busy = true);
    try {
      final memory = await _service();
      if (!mounted || epoch != _epoch) return;
      final permission = memory.authorize(
          forget ? CompanionMemoryUse.forget : CompanionMemoryUse.correct,
          directUserGesture: true);
      _activePermission = permission;
      final changed = await memory.changeNote(permission,
          recordId: record.id,
          replacement: forget ? null : replacement,
          outdated: outdated);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _records = const [];
        _status = changed
            ? (forget
                ? 'Note forgotten. Review to see current notes.'
                : outdated
                    ? 'Note marked outdated. Review to see current notes.'
                    : 'Note corrected. Review to see current notes.')
            : 'That note is no longer available. Review again.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _status =
            'The change could not be confirmed. Review before retrying.');
      }
    } finally {
      _activePermission?.revoke();
      _activePermission = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(ct("Clear all companion memory?")),
        content: Text(
          ct("Permanently delete saved companion notes, legacy conversation memory and its old profile summary on this device. Your local journals and saved therapy reflections stay in their own stores."),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(ct("Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(ct("Clear everything")),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final memory = await _service();
      final permission = memory.authorize(
        CompanionMemoryUse.wipe,
        directUserGesture: true,
      );
      _activePermission = permission;
      await memory.wipeNotes(permission);
      await MemoryGraphService.I.resetAll();
      final prefs = NeuraPrefsCache.prefs;
      if (!await prefs.remove('neura.memory_profile.v1')) {
        throw StateError('Profile deletion failed.');
      }
      await prefs.reload();
      if (prefs.containsKey('neura.memory_profile.v1')) {
        throw StateError('Profile remains.');
      }
      if (mounted) {
        setState(() {
          _records = const [];
          _status = 'Companion memory cleared.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = 'Memory deletion could not be fully confirmed.',
        );
      }
    } finally {
      _activePermission?.revoke();
      _activePermission = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_onSafety);
    CompanionPrivacy.active.removeListener(_onSafety);
    SafeBoot.instance.restartRequired.removeListener(_onSafety);
    _memory?.removeListener(_onRevoked);
    _activePermission?.revoke();
    _viewPermission?.revoke();
    _search.dispose();
    _note.dispose();
    CompanionLocale.changes.removeListener(_localeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final filtered =
        _records.where((r) => r.value.toLowerCase().contains(query)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(ct("What Neura Remembers")),
        actions: [
          const CompanionLanguagePicker(),
          IconButton(
            tooltip: ct("Clear all companion memory"),
            onPressed: _busy ? null : _confirmClear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Text(
              ct("Only notes you explicitly save are used as companion memory. Chats, journals and therapy reflections are not copied here. Chat recall and any cloud request need separate approval."),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLength: 1000,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: ct("Write a companion note"),
                border: OutlineInputBorder(),
              ),
            ),
            FilledButton(
              onPressed: _busy ? null : _remember,
              child: Text(ct("Remember this note on this device")),
            ),
            TextButton(
              onPressed: _busy ? null : _review,
              child: Text(ct("Review saved notes on this device")),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_status != null)
              Text(ct(_status!), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: ct("Search reviewed notes…"),
                prefixIcon: Icon(Icons.search),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, i) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        leading: const Icon(Icons.note_outlined),
                        title: Text(filtered[i].value),
                        subtitle: Text(
                            '${CompanionMemoryService.isOutdated(filtered[i]) ? ct('Outdated — excluded from prompts.') : ''} ${ct('You saved this note on this device.')}\n${CompanionLocale.date(filtered[i].provenance.reviewedAtUtc ?? filtered[i].createdAtUtc)}'),
                        trailing: PopupMenuButton<String>(
                          tooltip: ct("Edit or forget note"),
                          enabled: !_busy,
                          onSelected: (action) {
                            if (action == 'compare') {
                              _compare(filtered[i]);
                            } else if (action == 'why') {
                              setState(() => _detailsId =
                                  _detailsId == filtered[i].id
                                      ? null
                                      : filtered[i].id);
                            } else {
                              _change(filtered[i],
                                  forget: action == 'forget',
                                  outdated: action == 'outdated');
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                                value: 'compare',
                                child: Text(ct('Compare a possible conflict'))),
                            PopupMenuItem(
                                value: 'why',
                                child: Text(ct("Why do you remember that?"))),
                            PopupMenuItem(
                                value: 'outdated',
                                child: Text(ct("Mark outdated"))),
                            PopupMenuItem(
                                value: 'correct',
                                child: Text(ct("Correct note"))),
                            PopupMenuItem(
                                value: 'forget',
                                child: Text(ct("Forget note"))),
                          ],
                        ),
                      ),
                      if (_detailsId == filtered[i].id)
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text([
                              ct('Source: a companion note you explicitly authored and saved.'),
                              ct('First saved: {date}', {
                                'date': CompanionLocale.date(
                                    filtered[i].createdAtUtc)
                              }),
                              ct('Last reviewed: {date}', {
                                'date': filtered[i].provenance.reviewedAtUtc ==
                                        null
                                    ? ct('Unknown')
                                    : CompanionLocale.date(
                                        filtered[i].provenance.reviewedAtUtc!)
                              }),
                              ct('Confirmation: user reviewed. This is a saved statement, not independent verification.'),
                              ct(CompanionMemoryService.isOutdated(filtered[i])
                                  ? 'Status: outdated; excluded from prompts'
                                  : 'Status: current; separate approval still required for recall'),
                            ].join('\n'))),
                    ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
