import '../../core/memory/record_migration_revocation.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:cryptography/cryptography.dart';
import '../../shared/services/self_heal_service.dart';

import '../../core/memory/encrypted_record_store.dart';
import '../../core/memory/record_migration_authority.dart';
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
  DreamThemeService._internal() {
    RecordMigrationRevocation.addListener(invalidateSession);
  }

  void invalidateSession() {
    ++_revision;
    _entries = [];
    _loaded = false;
  }

  static final DreamThemeService instance = DreamThemeService._internal();

  static const storageKey = 'neura_dream_theme_entries_v2';
  @visibleForTesting
  static const legacyStorageKey = 'dream_entries_v1';

  /// Encrypted at rest with the device's OS-backed key; a plain-text list
  /// from older versions requires explicit owner-authorized migration.
  final _records = EncryptedRecordStore(
    key: storageKey,
    label: 'dream themes',
    legacyKey: legacyStorageKey,
    validateRecord: DreamEntry.validateStoredMap,
    readLegacy: (prefs) {
      final decoded = jsonDecode(prefs.getString(legacyStorageKey)!);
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
  int _revision = 0;
  bool _suspended = false;

  List<DreamEntry> get entries {
    if (_suspended) return const [];
    if (!_loaded) throw StateError('Dream themes are unavailable; reload.');
    return List.unmodifiable(
        [..._entries]..sort((a, b) => a.date.compareTo(b.date)));
  }

  Future<void> migrateLegacy(RecordMigrationGrant grant) =>
      _records.migrateLegacy(grant);
  Future<bool> hasPendingMigration() => _records.hasPendingMigration();

  int _begin() {
    if (_suspended) throw StateError('Dream themes unavailable during wipe.');
    _loaded = false;
    return ++_revision;
  }

  void _publish(int revision, List<DreamEntry> entries) {
    if (_suspended || revision != _revision) return;
    _entries = entries;
    _loaded = true;
  }

  Future<void> load() async {
    final revision = _begin();
    final generation = _records.generation;
    try {
      final rows = await _records.read();
      _records.requireGeneration(generation);
      _publish(revision, rows.map(DreamEntry.fromMap).toList());
    } on LegacyMigrationPending {
      if (revision == _revision && !_suspended) {
        _entries = [];
        _loaded = false;
      }
      rethrow;
    } catch (_, stack) {
      if (revision == _revision && !_suspended) {
        _entries = [];
        _loaded = false;
        await SelfHealService.instance.recordError('DreamThemeService.load',
            StateError('Dream themes unavailable.'), stack);
      }
      rethrow;
    }
  }

  void suspendForDataWipe() {
    _suspended = true;
    ++_revision;
    _entries = [];
    _loaded = false;
    _records.suspendForDataWipe();
  }

  Future<void> resetAfterDataWipe() async {
    suspendForDataWipe();
    await _records.resetAfterDataWipe();
  }

  void resumeAfterDataWipe() {
    _records.resumeAfterDataWipe();
    _suspended = false;
  }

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
    String? operationId,
  }) async {
    final revision = _begin();
    final generation = _records.generation;
    // Compatibility fallback: same exact date/text is one logical request.
    // New callers should retain a random operation ID across retries.
    try {
      final saved = await _records.update((rows) async {
        final id = operationId ??
            'theme_${base64UrlEncode((await Sha256().hash(utf8.encode(jsonEncode([
                  date.toUtc().toIso8601String(),
                  text
                ])))).bytes)}';
        _records.requireGeneration(generation);
        final entry = DreamEntry(
            id: id, date: date, description: text, tags: detectThemes(text));
        final index = rows.indexWhere((row) => row['id'] == id);
        if (index < 0) {
          rows.add(entry.toMap());
        } else {
          final existing = DreamEntry.fromMap(rows[index]);
          if (existing.date.toUtc() != date.toUtc() || existing.text != text) {
            throw StateError('Dream operation ID already used.');
          }
        }
        return rows.map(DreamEntry.fromMap).toList();
      });
      _records.requireGeneration(generation);
      _publish(revision, saved);
    } catch (_) {
      if (revision == _revision && !_suspended) {
        _entries = [];
        _loaded = false;
      }
      rethrow;
    }
  }

  /// Aggregate recurring themes across all dreams.
  Future<Map<String, int>> themeCounts() async {
    await load();
    final Map<String, int> counts = {};
    for (final d in entries) {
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
    return summarise(entries.where((d) => d.date.isAfter(cutoff)).toList());
  }

  /// Dreams from [from] (inclusive) to [to] (exclusive), for recaps.
  Future<DreamThemeSummary> computeSummaryBetween(
    DateTime from,
    DateTime to,
  ) async {
    await load();
    return summarise(
      entries
          .where((d) => !d.date.isBefore(from) && d.date.isBefore(to))
          .toList(),
    );
  }

  /// Top tags, mood and words of [recent]. Pure, so it can be tested alone.
  @visibleForTesting
  static DreamThemeSummary summarise(List<DreamEntry> recent) {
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
