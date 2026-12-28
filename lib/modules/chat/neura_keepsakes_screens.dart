import 'package:flutter/material.dart';

import '../../services/neura_future_notes.dart';
import '../../services/neura_time_capsules.dart';

/// The compliment jar: kind things people said, kept on this device and
/// offered back on a self-critical day.
class NeuraComplimentJarScreen extends StatefulWidget {
  const NeuraComplimentJarScreen({super.key, this.notes});

  final NeuraFutureNotes? notes;

  @override
  State<NeuraComplimentJarScreen> createState() =>
      _NeuraComplimentJarScreenState();
}

class _NeuraComplimentJarScreenState extends State<NeuraComplimentJarScreen> {
  final _words = TextEditingController();
  List<FutureNote>? _items;

  NeuraFutureNotes get _notes => widget.notes ?? NeuraFutureNotes.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await _notes.ofKind(FutureNoteKind.compliment);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) setState(() => _items = const []);
    }
  }

  Future<void> _add() async {
    final text = _words.text.trim();
    if (text.isEmpty) return;
    try {
      await _notes.add(text, kind: FutureNoteKind.compliment);
      _words.clear();
      await _load();
    } on ArgumentError catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${error.message}')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('That could not be saved on this device.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Compliment jar')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Keep kind things people said to you. On a day you are hard on '
              'yourself, I will offer one back. In chat you can also type '
              '"kind words: ...".',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('compliment-words'),
              controller: _words,
              minLines: 2,
              maxLines: 5,
              maxLength: NeuraFutureNotes.maxNoteLength,
              decoration: const InputDecoration(
                labelText: 'What did they say? (and who, if you like)',
                border: OutlineInputBorder(),
              ),
            ),
            FilledButton.icon(
              key: const Key('compliment-add'),
              onPressed: _add,
              icon: const Icon(Icons.favorite_border),
              label: const Text('Into the jar'),
            ),
            const SizedBox(height: 16),
            if (items == null)
              const Center(child: CircularProgressIndicator())
            else if (items.isEmpty)
              const Text('The jar is empty for now.')
            else
              for (final item in items)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.favorite_outline),
                    title: Text(item.text),
                    subtitle: Text(MaterialLocalizations.of(context)
                        .formatMediumDate(item.createdAt)),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        await _notes.delete(item.id);
                        await _load();
                      },
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Time capsules: seal a message until a chosen day.
class NeuraTimeCapsuleScreen extends StatefulWidget {
  const NeuraTimeCapsuleScreen({super.key, this.capsules});

  final NeuraTimeCapsules? capsules;

  @override
  State<NeuraTimeCapsuleScreen> createState() => _NeuraTimeCapsuleScreenState();
}

class _NeuraTimeCapsuleScreenState extends State<NeuraTimeCapsuleScreen> {
  final _text = TextEditingController();
  DateTime? _openOn;
  List<NeuraTimeCapsule>? _items;

  NeuraTimeCapsules get _capsules =>
      widget.capsules ?? NeuraTimeCapsules.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await _capsules.list();
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) setState(() => _items = const []);
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 30)),
      firstDate: now.add(const Duration(days: 1)),
      lastDate:
          DateTime(now.year + NeuraTimeCapsules.maxYears, now.month, now.day),
      helpText: 'Open this capsule on',
    );
    if (picked != null) setState(() => _openOn = picked);
  }

  Future<void> _seal() async {
    final day = _openOn;
    if (day == null) {
      await _pickDay();
      if (_openOn == null) return;
    }
    String message;
    try {
      await _capsules.seal(_text.text, _openOn!);
      final date = MaterialLocalizations.of(context).formatMediumDate(_openOn!);
      message = 'Sealed until $date.';
      _text.clear();
      setState(() => _openOn = null);
      await _load();
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'The capsule could not be saved.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(NeuraTimeCapsule capsule) async {
    final text = await _capsules.open(capsule.id);
    if (text == null || !mounted) return;
    await showNeuraTimeCapsule(context, capsule, text);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final format = MaterialLocalizations.of(context).formatMediumDate;
    final today = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('Time capsule')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Write to yourself and choose a day. It stays sealed and '
              'encrypted on this device until then; I will tell you when it '
              'is ready.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('capsule-text'),
              controller: _text,
              minLines: 4,
              maxLines: 12,
              maxLength: NeuraTimeCapsules.maxLength,
              decoration: const InputDecoration(
                labelText: 'Dear future me…',
                border: OutlineInputBorder(),
              ),
            ),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: _pickDay,
                icon: const Icon(Icons.event),
                label: Text(_openOn == null
                    ? 'Choose a day'
                    : 'Opens ${format(_openOn!)}'),
              ),
              FilledButton.icon(
                key: const Key('capsule-seal'),
                onPressed: _seal,
                icon: const Icon(Icons.lock_clock),
                label: const Text('Seal it'),
              ),
            ]),
            const SizedBox(height: 16),
            if (items == null)
              const Center(child: CircularProgressIndicator())
            else
              for (final capsule in items)
                Card(
                  child: ListTile(
                    leading: Icon(capsule.opened
                        ? Icons.drafts_outlined
                        : Icons.lock_clock_outlined),
                    title: Text(capsule.opened
                        ? 'Opened (sealed ${format(capsule.sealedAt)})'
                        : !capsule.openOn.isAfter(today)
                            ? 'Ready to open'
                            : 'Opens ${format(capsule.openOn)}'),
                    subtitle: Text('Sealed ${format(capsule.sealedAt)}'),
                    onTap: capsule.openOn.isAfter(today)
                        ? null
                        : () => _open(capsule),
                    trailing: IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await _capsules.delete(capsule.id);
                        await _load();
                      },
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Shows an opened capsule's message.
Future<void> showNeuraTimeCapsule(
  BuildContext context,
  NeuraTimeCapsule capsule,
  String text,
) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'From you, '
          '${MaterialLocalizations.of(context).formatMediumDate(capsule.sealedAt)}',
        ),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Thank you, past me'),
          ),
        ],
      ),
    );
