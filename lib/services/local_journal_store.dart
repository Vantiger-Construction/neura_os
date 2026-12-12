import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/memory/encrypted_record_store.dart';
import '../core/memory/record_migration_authority.dart';
import '../models/journal_entry.dart';

/// Local journal authority shared by prompt, voice, and sync surfaces.
///
/// Entries are encrypted at rest with the device's OS-backed key, like mood
/// history and companion memory. A plain-text list written by older versions
/// requires explicit owner-authorized migration and verified encrypted readback.
/// Cloud sync remains an explicit, separate SyncService step.
class LocalJournalStore {
  LocalJournalStore({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const storageKey = 'neura_journal_entries_v2';

  /// Plain-text list written by versions before journal encryption.
  @visibleForTesting
  static const legacyStorageKey = 'journal_entries';

  static final _records = EncryptedRecordStore(
    key: storageKey,
    label: 'journal entries',
    legacyKey: legacyStorageKey,
    validateRecord: (row) {
      JournalEntry.fromMap(row);
    },
    readLegacy: (prefs) {
      final raw = prefs.getStringList(legacyStorageKey)!;
      return [
        for (final encoded in raw)
          switch (jsonDecode(encoded)) {
            final Map<String, dynamic> row => row,
            _ => throw const FormatException('Invalid legacy journal entry.'),
          },
      ];
    },
  );

  static Future<void> migrateLegacy(RecordMigrationGrant grant) =>
      _records.migrateLegacy(grant);
  static Future<bool> hasPendingMigration() => _records.hasPendingMigration();
  static void suspendForDataWipe() => _records.suspendForDataWipe();
  static int get generation => _records.generation;
  static void requireGeneration(int generation) =>
      _records.requireGeneration(generation);

  /// Revokes and drains journal writes for a local-data wipe.
  static Future<void> resetAfterDataWipe() => _records.resetAfterDataWipe();

  /// Re-admits journal reads and writes after a completed wipe.
  static void resumeAfterDataWipe() => _records.resumeAfterDataWipe();

  static final _uuid = Uuid();

  final DateTime Function() _now;

  static String newEntryId(String prefix) {
    final cleanPrefix = prefix.trim();
    if (cleanPrefix.isEmpty ||
        cleanPrefix.codeUnits.any((unit) => unit < 0x21 || unit == 0x7f)) {
      throw ArgumentError('Journal entry id prefixes must be printable.');
    }
    return '${cleanPrefix}_${_uuid.v4()}';
  }

  static String datePart(DateTime time) {
    final local = DateTime(time.year, time.month, time.day);
    return local.toIso8601String().substring(0, 10);
  }

  static String journalPromptMoodTag(DateTime time) =>
      'journal_prompt:${datePart(time)}';

  static String legacyJournalPromptId(DateTime time) =>
      'journal_prompt_${datePart(time)}';

  static final _legacyPromptIdDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static bool isLegacyJournalPromptId(String id) {
    const prefix = 'journal_prompt_';
    if (!id.startsWith(prefix)) return false;
    return _legacyPromptIdDate.hasMatch(id.substring(prefix.length));
  }

  static bool isLegacyJournalPromptEntry(JournalEntry entry) {
    const promptPrefix = 'Prompt:\n';
    const responseSeparator = '\n\nResponse:\n';
    if (entry.isVoice || entry.moodTag.isNotEmpty) return false;
    return isLegacyJournalPromptId(entry.id) &&
        entry.content.startsWith(promptPrefix) &&
        entry.content.contains(responseSeparator);
  }

  static bool isLocalOnlyJournalEntry(JournalEntry entry) =>
      isLegacyJournalPromptId(entry.id);

  static bool isJournalPromptEntry(JournalEntry entry) =>
      !entry.isVoice &&
      (entry.moodTag.startsWith('journal_prompt:') ||
          isLegacyJournalPromptEntry(entry));

  static String journalPromptMoodTagForEntry(JournalEntry entry) {
    if (entry.moodTag.startsWith('journal_prompt:')) return entry.moodTag;
    return journalPromptMoodTag(entry.timestamp);
  }

  Future<List<JournalEntry>> loadEntries() async =>
      (await _records.read()).map(JournalEntry.fromMap).toList();

  Future<void> saveEntries(List<JournalEntry> entries) =>
      _records.write(_encode(entries));

  Future<List<JournalEntry>> updateEntries(
    Future<List<JournalEntry>> Function(List<JournalEntry>) change,
  ) =>
      _records.update((rows) async {
        final merged = await change(rows.map(JournalEntry.fromMap).toList());
        rows
          ..clear()
          ..addAll(_encode(merged));
        return merged;
      });

  static List<Map<String, dynamic>> _encode(Iterable<JournalEntry> entries) =>
      (entries.toList()
            ..sort((left, right) => right.timestamp.compareTo(left.timestamp)))
          .map((entry) => entry.toMap())
          .toList();

  Future<JournalEntry?> findById(String id) async {
    for (final entry in await loadEntries()) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  Future<JournalEntry?> findLatestByMoodTag(String moodTag) async {
    final entries = await loadEntries();
    for (final entry in entries) {
      if (entry.moodTag == moodTag) return entry;
    }
    return null;
  }

  Future<JournalEntry?> findJournalPromptForDate(DateTime time) async {
    final moodTag = journalPromptMoodTag(time);
    final legacyId = legacyJournalPromptId(time);
    final entries = await loadEntries();
    for (final entry in entries) {
      if (!entry.isVoice && entry.moodTag == moodTag) return entry;
    }
    for (final entry in entries) {
      if (entry.id == legacyId && isLegacyJournalPromptEntry(entry)) {
        return entry;
      }
    }
    return null;
  }

  Future<List<JournalEntry>> findJournalPromptEntries() async {
    return (await loadEntries())
        .where(isJournalPromptEntry)
        .toList(growable: false);
  }

  Future<List<JournalEntry>> findAll({
    String? moodTagPrefix,
    bool? isVoice,
  }) async {
    return (await loadEntries()).where((entry) {
      if (isVoice != null && entry.isVoice != isVoice) return false;
      if (moodTagPrefix != null && !entry.moodTag.startsWith(moodTagPrefix)) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  Future<JournalEntry> upsertEntry({
    required String id,
    required String content,
    DateTime? timestamp,
    String moodTag = '',
    bool isVoice = false,
  }) async {
    if (id.trim().isEmpty || content.trim().isEmpty) {
      throw ArgumentError('Journal entries require an id and content.');
    }
    // One queued read-modify-write, so concurrent saves cannot drop entries.
    return _records.update((rows) {
      final entries = rows.map(JournalEntry.fromMap).toList();
      final index = entries.indexWhere((entry) => entry.id == id);
      final current = index == -1 ? null : entries[index];
      if (current != null &&
          current.content == content &&
          current.moodTag == moodTag &&
          current.isVoice == isVoice) {
        return current;
      }
      final now = _now().toUtc();
      final next = JournalEntry(
        id: id,
        timestamp: current?.timestamp ?? timestamp ?? now,
        updatedAt: now,
        content: content,
        moodTag: moodTag,
        isVoice: isVoice,
      );
      if (index == -1) {
        entries.add(next);
      } else {
        entries[index] = next;
      }
      rows
        ..clear()
        ..addAll(_encode(entries));
      return next;
    });
  }
}
