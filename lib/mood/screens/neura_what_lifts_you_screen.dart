import 'package:flutter/material.dart';

import '../../modules/mood/mood_models.dart';
import '../../modules/mood/mood_store.dart';
import '../../profiles/local_profile_service.dart';
import '../services/neura_mood_patterns.dart';

/// What lifts you: patterns in the user's own check-ins, computed on this
/// device. Nothing here is sent anywhere.
class NeuraWhatLiftsYouScreen extends StatefulWidget {
  const NeuraWhatLiftsYouScreen({super.key, this.loadEntries, this.now});

  final Future<List<MoodEntry>> Function()? loadEntries;
  final DateTime? now;

  @override
  State<NeuraWhatLiftsYouScreen> createState() =>
      _NeuraWhatLiftsYouScreenState();
}

class _NeuraWhatLiftsYouScreenState extends State<NeuraWhatLiftsYouScreen> {
  List<NeuraMoodPattern>? _patterns;
  int _count = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (LocalProfileService.instance.enabled) {
      setState(() => _patterns = const []);
      return;
    }
    try {
      final entries = await (widget.loadEntries ?? MoodStore.instance.getAll)();
      final now = widget.now ?? DateTime.now();
      final recent = entries
          .where((e) => now.difference(e.timestamp) <= NeuraMoodPatterns.window)
          .length;
      if (!mounted) return;
      setState(() {
        _count = recent;
        _patterns = NeuraMoodPatterns.find(entries, now);
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final patterns = _patterns;
    return Scaffold(
      appBar: AppBar(title: const Text('What lifts you')),
      body: SafeArea(
        child: _failed
            ? const Center(child: Text('Mood history could not be read.'))
            : patterns == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (patterns.isEmpty)
                        Text(
                          _count < NeuraMoodPatterns.minimumEntries
                              ? 'After about ${NeuraMoodPatterns.minimumEntries} '
                                  'check-ins (you have $_count in the last 90 '
                                  "days), I'll start noticing what lifts you. "
                                  'Adding sleep, energy and a word or two '
                                  'helps.'
                              : 'No clear patterns yet. That is useful too: '
                                  'your days are your own.',
                          style: theme.textTheme.bodyLarge,
                        )
                      else ...[
                        for (final pattern in patterns)
                          Card(
                            child: ListTile(
                              leading: const Icon(Icons.auto_awesome),
                              title: Text(pattern.text),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          'From $_count check-ins over the last 90 days, '
                          'worked out on this device. Patterns, not rules: '
                          'they show what tends to go together, not what '
                          'causes what.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
      ),
    );
  }
}
