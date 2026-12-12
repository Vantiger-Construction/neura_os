import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/memory/encrypted_record_store.dart';
import '../../core/memory/record_migration_authority.dart';
import '../models/dream_entry.dart';
import '../../shared/services/self_heal_service.dart';

/// Dream journal, encrypted at rest with the device's OS-backed key. A
/// plain-text list from older versions requires explicit owner-authorized migration.
class DreamService {
  DreamService._internal();
  static final DreamService instance = DreamService._internal();

  static const storageKey = 'neura_dream_entries_v2';
  @visibleForTesting
  static const legacyStorageKey = 'neura_dream_entries_v1';

  final _records = EncryptedRecordStore(
    key: storageKey,
    label: 'dream entries',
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

  final _selfHeal = SelfHealService.instance;

  /// Dreams newest first. If they cannot be read (for example the OS key
  /// store is unavailable) this shows none, but the stored copy is kept and
  /// every change below fails instead of overwriting it.
  Future<List<DreamEntry>> loadDreams() async {
    try {
      final dreams = (await _records.read()).map(DreamEntry.fromMap).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
      return dreams;
    } on LegacyMigrationPending {
      rethrow;
    } catch (_, st) {
      await _selfHeal.recordError('DreamService.loadDreams',
          StateError('Dream records unavailable.'), st);
      rethrow;
    }
  }

  Future<void> addOrUpdateDream(DreamEntry entry) => _records.update((rows) {
        final idx = rows.indexWhere((row) => row['id'] == entry.id);
        if (idx >= 0) {
          rows[idx] = entry.toMap();
        } else {
          rows.add(entry.toMap());
        }
      });

  Future<void> deleteDream(String id) =>
      _records.update((rows) => rows.removeWhere((row) => row['id'] == id));

  Future<void> migrateLegacy(RecordMigrationGrant grant) =>
      _records.migrateLegacy(grant);
  Future<bool> hasPendingMigration() => _records.hasPendingMigration();
  void suspendForDataWipe() => _records.suspendForDataWipe();

  /// Revokes and drains dream writes for a local-data wipe.
  Future<void> resetAfterDataWipe() => _records.resetAfterDataWipe();

  /// Re-admits dream reads and writes after a completed wipe.
  void resumeAfterDataWipe() => _records.resumeAfterDataWipe();
}
