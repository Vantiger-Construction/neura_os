import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/memory/encrypted_record_store.dart';
import '../models/dream_entry.dart';

/// Summary of dream themes over a time window.
class DreamThemeSummary {
  final int dreamCount;
  final List<String> topTags;
  final List<String> topWords;
  final String topMood;

  const DreamThemeSummary({
    required this.dreamCount,
    required this.topTags,
    required this.topWords,
    required this.topMood,
  });

  const DreamThemeSummary.empty()
      : dreamCount = 0,
        topTags = const [],
        topWords = const [],
        topMood = 'unknown';
}

class DreamThemeService {
  DreamThemeService._internal();
  static final DreamThemeService instance = DreamThemeService._internal();

  @visibleForTesting
  static const storageKey = 'neura_dream_theme_entries_v2';
  @visibleForTesting
  static const legacyStorageKey = 'dream_entries_v1';

  /// Encrypted at rest with the device's OS-backed key; a plain-text list
  /// from older versions is migrated on first read.
  final _records = EncryptedRecordStore(
    key: storageKey,
    label: 'dream themes',
    legacyKey: legacyStorageKey,
    readLegacy: (prefs) {
      final decoded = jsonDecode(prefs.getString(legacyStorageKey) ?? '[]');
      if (decoded is! List || decoded.any((row) => row is! Map)) {
        throw const FormatException('Invalid legacy dream list.');
      }
      return decoded
          .cast<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    },
  );

  List<DreamEntry> _entries = [];
  bool _loaded = false;

  List<DreamEntry> get entries =>
      List.unmodifiable(_entries..sort((a, b) => a.date.compareTo(b.date)));

  /// Loads the dreams once. If they cannot be read the list stays empty and
  /// not loaded (a later call retries); the stored copy is never removed.
  Future<void> load() async {
    if (_loaded) return;
    try {
      _entries = (await _records.read()).map(DreamEntry.fromMap).toList();
      _loaded = true;
    } catch (_) {
      _entries = [];
    }
  }

  /// Forgets cached dreams and revokes and drains writes for a wipe.
  Future<void> resetAfterDataWipe() async {
    _entries = [];
    _loaded = false;
    await _records.resetAfterDataWipe();
  }

  /// Re-admits reads and writes after a completed wipe.
  void resumeAfterDataWipe() => _records.resumeAfterDataWipe();

  /// Naive keyword-based theme detection to avoid external dependencies.
  List<String> detectThemes(String text) {
    final lower = text.toLowerCase();
    final Set<String> themes = {};

    void addIf(bool cond, String theme) {
      if (cond) themes.add(theme);
    }

    addIf(lower.contains('fall') || lower.contains('falling'), 'falling');
    addIf(lower.contains('fly') || lower.contains('flying'), 'flying');
    addIf(lower.contains('chase') || lower.contains('chased'), 'being_chased');
    addIf(
        lower.contains('water') ||
            lower.contains('ocean') ||
            lower.contains('sea'),
        'water');
    addIf(lower.contains('school') || lower.contains('class'), 'school');
    addIf(lower.contains('teeth') || lower.contains('tooth'), 'teeth');
    addIf(lower.contains('lost') || lower.contains('cannot find'), 'lost');
    addIf(
        lower.contains('family') ||
            lower.contains('mom') ||
            lower.contains('dad'),
        'family');
    addIf(
        lower.contains('work') ||
            lower.contains('job') ||
            lower.contains('boss'),
        'work');
    addIf(lower.contains('house') || lower.contains('home'), 'home');

    if (themes.isEmpty) {
      themes.add('other');
    }
    return themes.toList();
  }

  Future<void> addDream({
    required DateTime date,
    required String text,
  }) async {
    final entry =
        DreamEntry(date: date, description: text, tags: detectThemes(text));
    // (The legacy `text:` constructor parameter is ignored by DreamEntry,
    // which used to save every dream here with an empty description.)
    // Read and append in one queued step, so an unreadable store or a
    // concurrent add is never overwritten by this process's cache.
    final saved = await _records.update((rows) {
      rows.add(entry.toMap());
      return rows.map(DreamEntry.fromMap).toList();
    });
    _entries = saved;
    _loaded = true;
  }

  /// Aggregate recurring themes across all dreams.
  Future<Map<String, int>> themeCounts() async {
    await load();
    final Map<String, int> counts = {};
    for (final d in _entries) {
      for (final t in d.themes) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Build a summary of dream activity over [days].
  Future<DreamThemeSummary> computeSummary({int days = 7}) async {
    await load();
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final recent = _entries.where((d) => d.date.isAfter(cutoff)).toList();

    if (recent.isEmpty) return const DreamThemeSummary.empty();

    // Tag frequency
    final tagCounts = <String, int>{};
    for (final d in recent) {
      for (final t in d.themes) {
        tagCounts[t] = (tagCounts[t] ?? 0) + 1;
      }
    }
    final sortedTags = tagCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topTags = sortedTags.take(5).map((e) => e.key).toList();

    // Mood frequency
    final moodCounts = <String, int>{};
    for (final d in recent) {
      final mood = d.mood;
      moodCounts[mood] = (moodCounts[mood] ?? 0) + 1;
    }
    String topMood = 'unknown';
    int topMoodCount = 0;
    moodCounts.forEach((m, c) {
      if (c > topMoodCount) {
        topMood = m;
        topMoodCount = c;
      }
    });

    // Simple word frequency from descriptions
    final wordCounts = <String, int>{};
    for (final d in recent) {
      final words = d.text
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z\s]'), '')
          .split(RegExp(r'\s+'))
          .where((w) => w.length > 3);
      for (final w in words) {
        wordCounts[w] = (wordCounts[w] ?? 0) + 1;
      }
    }
    final sortedWords = wordCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topWords = sortedWords.take(5).map((e) => e.key).toList();

    return DreamThemeSummary(
      dreamCount: recent.length,
      topTags: topTags,
      topWords: topWords,
      topMood: topMood,
    );
  }
}
