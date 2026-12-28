import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../startup/neura_prefs_cache.dart';
import 'memory_crypto.dart';
import 'record_migration_authority.dart';

/// The platform did not confirm a write. The preferences cache is reloaded
/// from durable storage, so the unconfirmed value is never treated as saved
/// and a retry writes again. If even that reload fails, the store refuses
/// further use in this process.
class EncryptedRecordsUnconfirmedException extends StateError {
  EncryptedRecordsUnconfirmedException(this.label)
      : super('Saving $label could not be confirmed.');
  final String label;
}

class LegacyMigrationPending extends StateError {
  LegacyMigrationPending(String label)
      : super('Owner authorization is required to migrate $label.');
}

/// A list of JSON records kept encrypted at rest under one preference key,
/// with the same OS-backed key as [MemoryCrypto]'s other callers.
///
/// - Legacy records require a separately authorized migration. Ordinary
///   reads and mutations fail closed while a legacy source exists.
/// - An encrypted value that cannot be decrypted is never replaced or
///   deleted: reads and writes fail until it can be read again.
/// - Writes are serialised, so a read-modify-write ([update]) cannot lose a
///   concurrent change, and [resetAfterDataWipe] revokes and drains them.
class EncryptedRecordStore {
  EncryptedRecordStore({
    required this.key,
    required this.label,
    this.legacyKey,
    this.readLegacy,
    required this.validateRecord,
  })  : _ordered = false,
        assert((legacyKey == null) == (readLegacy == null));

  /// Chat turns are an ordered log. Repeated messages and equal timestamps
  /// are valid. Never reconcile them by ID or admit a legacy source.
  EncryptedRecordStore.ordered({
    required this.key,
    required this.label,
    required this.validateRecord,
  })  : _ordered = true,
        legacyKey = null,
        readLegacy = null;

  final bool _ordered;

  /// Preference key of the encrypted envelope.
  final String key;

  /// Human-readable name used in errors ("journal entries").
  final String label;

  /// Preference key of the old plain-text copy, if there was one.
  final String? legacyKey;

  /// Parses the old plain-text copy. Throws [FormatException] if it is not a
  /// genuine record list; then it is left untouched.
  final List<Map<String, dynamic>> Function(SharedPreferences prefs)?
      readLegacy;

  final void Function(Map<String, dynamic>) validateRecord;
  Future<void>? _queue;
  int _pending = 0;
  bool _suspended = false;
  bool _unconfirmed = false;
  int _generation = 0;

  Future<List<Map<String, dynamic>>> read() =>
      _enqueue((generation) => _loadEncryptedOnly(generation));

  // Metadata-only check; no legacy parsing, key creation, or encryption.
  Future<bool> hasPendingMigration() => _enqueue((generation) async {
        await _refresh(generation);
        return _needsMigration;
      });

  Future<void> migrateLegacy(RecordMigrationGrant grant) =>
      _enqueue((generation) async {
        void check() {
          _requireCurrent(generation);
          grant.requireCurrentFor(key);
        }

        check();
        await _refresh(generation);
        check();
        if (!_needsMigration) return;
        final prefs = NeuraPrefsCache.prefs;
        final source = _fingerprint(prefs.get(legacyKey!));
        final legacy = _validated(readLegacy!(prefs));
        check();
        final encrypted = await _readEncrypted(generation, check: check);
        check();
        final records = _reconcile(encrypted, legacy);
        final verified = await _persist(records, generation,
            requireOsKey: true, check: check);
        check();
        await _refresh(generation);
        check();
        if (prefs.getString(key) != verified ||
            !_needsMigration ||
            _fingerprint(prefs.get(legacyKey!)) != source) {
          throw StateError('Legacy source changed during migration.');
        }
        await _removeLegacy(generation, check: check);
        check();
      });

  Future<void> write(List<Map<String, dynamic>> records) =>
      _enqueue((generation) async {
        if (_ordered) throw StateError('Use update for ordered records.');
        final requested = _validated(records);
        final current = await _loadEncryptedOnly(generation);
        final ids = requested.map((row) => row['id']).toSet();
        if (current.any((row) => !ids.contains(row['id']))) {
          throw StateError('Replacement would discard stored records.');
        }
        await _persist(requested, generation, refuseLegacy: true);
      });

  Future<T> update<T>(
    FutureOr<T> Function(List<Map<String, dynamic>> records) change,
  ) =>
      _enqueue((generation) async {
        final records = await _loadEncryptedOnly(generation);
        final result = await change(records);
        _requireCurrent(generation);
        await _persist(records, generation, refuseLegacy: true);
        return result;
      });

  int get generation => _generation;
  void requireGeneration(int generation) => _requireCurrent(generation);

  /// Serialize the setting with every read, save and deletion. A reload from
  /// a concurrent save must not revive a previous opt-in during revocation.
  Future<void> setLogEnabled(String setting, bool on) =>
      _enqueue((generation) async {
        if (!_ordered) throw StateError('Expected an ordered log.');
        final prefs = NeuraPrefsCache.prefs;
        bool written = false;
        try {
          written = await prefs.setBool(setting, on);
        } catch (_) {
          // Check the platform value before permitting subsequent operations.
        }
        await _refresh(generation);
        if (!written || prefs.getBool(setting) != on) {
          throw StateError('Changing the $label setting was not confirmed.');
        }
        if (!on) await _deleteLog(generation);
      });

  Future<void> delete() => _enqueue(_deleteLog);

  /// SharedPreferences may update its cache even when removal fails.
  Future<void> _deleteLog(int generation) async {
    if (!_ordered) throw StateError('Only an ordered log can be cleared.');
    _requireCurrent(generation);
    final prefs = NeuraPrefsCache.prefs;
    bool removed = false;
    try {
      removed = await prefs.remove(key);
    } catch (_) {
      // Reload the platform value even when removal threw.
    }
    await _refresh(generation);
    if (!removed || prefs.containsKey(key)) {
      throw StateError('Deleting $label could not be confirmed.');
    }
  }

  /// Revokes queued and later operations, then waits for the one in flight.
  void suspendForDataWipe() {
    if (!_suspended) {
      _suspended = true;
      _generation += 1;
    }
  }

  Future<void> resetAfterDataWipe() async {
    suspendForDataWipe();
    Object? drainFailure;
    final queue = _queue;
    if (_pending != 0 && queue != null) {
      try {
        await queue.timeout(const Duration(seconds: 3));
      } catch (error) {
        drainFailure = error;
      }
    }
    if (drainFailure != null) {
      throw StateError('The $label writer shutdown could not be verified.');
    }
  }

  /// Re-admits reads and writes once the wipe has finished.
  void resumeAfterDataWipe() {
    if (_pending != 0) {
      throw StateError('Record operations have not drained.');
    }
    _suspended = false;
    _unconfirmed = false;
  }

  bool get _needsMigration {
    final legacy = legacyKey;
    return legacy != null && NeuraPrefsCache.prefs.containsKey(legacy);
  }

  Future<void> _refresh(int generation) async {
    _requireCurrent(generation);
    try {
      await NeuraPrefsCache.prefs.reload();
    } catch (_) {
      _unconfirmed = true;
      throw EncryptedRecordsUnconfirmedException(label);
    }
    _requireCurrent(generation);
  }

  static Object? _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  static String _fingerprint(Object? value) => jsonEncode(_canonical(value));

  List<Map<String, dynamic>> _validated(List<Map<String, dynamic>> rows) {
    final ids = <String>{};
    for (final row in rows) {
      try {
        validateRecord(row);
        if (_ordered) continue;
        final id = row['id'];
        if (id is! String || id.trim().isEmpty || !ids.add(id)) {
          throw const FormatException('Invalid or duplicate record identity.');
        }
      } catch (_) {
        throw FormatException('Stored $label could not be validated.');
      }
    }
    return rows;
  }

  List<Map<String, dynamic>> _reconcile(
      List<Map<String, dynamic>> encrypted, List<Map<String, dynamic>> legacy) {
    final byId = {for (final row in encrypted) row['id']: row};
    for (final row in legacy) {
      final existing = byId[row['id']];
      if (existing != null && _fingerprint(existing) != _fingerprint(row)) {
        // No reliable revision clock for all dream records. Preserve both
        // sources and require explicit conflict resolution; never guess.
        throw StateError('Conflicting legacy and encrypted records.');
      }
      byId[row['id']] = row;
    }
    return byId.values.toList();
  }

  Future<List<Map<String, dynamic>>> _loadEncryptedOnly(int generation) async {
    await _refresh(generation);
    if (_needsMigration) throw LegacyMigrationPending(label);
    final rows = await _readEncrypted(generation);
    await _refresh(generation);
    if (_needsMigration) throw LegacyMigrationPending(label);
    return rows;
  }

  // Caller must have refreshed prefs. No legacy access on this path.
  Future<List<Map<String, dynamic>>> _readEncrypted(int generation,
      {void Function()? check}) async {
    _requireCurrent(generation);
    check?.call();
    final prefs = NeuraPrefsCache.prefs;
    if (!prefs.containsKey(key)) return <Map<String, dynamic>>[];
    final blob = prefs.getString(key);
    if (blob == null || blob.trim().isEmpty) {
      throw FormatException('Stored $label envelope is invalid.');
    }
    final rows = await _decrypt(blob, generation, check: check);
    _requireCurrent(generation);
    check?.call();
    return rows;
  }

  Future<List<Map<String, dynamic>>> _decrypt(String blob, int generation,
      {void Function()? check}) async {
    void guard() {
      _requireCurrent(generation);
      check?.call();
    }

    guard();
    final crypto = await (check == null
        ? MemoryCrypto.demo()
        : MemoryCrypto.forRecordMigration(check));
    guard();
    final decrypted = await crypto.decryptJson(blob);
    guard();
    final rows = decrypted['items'];
    if (rows is! List || rows.any((row) => row is! Map)) {
      throw FormatException('Stored $label could not be read.');
    }
    return _validated(
        rows.cast<Map>().map((row) => Map<String, dynamic>.from(row)).toList());
  }

  Future<String> _persist(List<Map<String, dynamic>> records, int generation,
      {bool requireOsKey = false,
      bool refuseLegacy = false,
      void Function()? check}) async {
    void guard() {
      _requireCurrent(generation);
      check?.call();
    }

    guard();
    if (refuseLegacy) {
      await _refresh(generation);
      guard();
      if (_needsMigration) throw LegacyMigrationPending(label);
    }
    _validated(records);
    final expected = _fingerprint(records);
    final crypto = await (check == null
        ? MemoryCrypto.demo()
        : MemoryCrypto.forRecordMigration(check));
    guard();
    if (requireOsKey) {
      await _refresh(generation);
      guard();
      crypto.requireOsBackedKey();
    }
    final blob = await crypto.encryptJson({'items': records});
    guard();
    if (refuseLegacy) {
      await _refresh(generation);
      guard();
      if (_needsMigration) throw LegacyMigrationPending(label);
    }
    final prefs = NeuraPrefsCache.prefs;
    bool written = false;
    guard(); // No await between this check and issuance of the platform write.
    try {
      written = await prefs.setString(key, blob);
    } catch (_) {}
    // Keep #299's reload even if the platform reports failure. A revoked
    // operation must never perform subsequent mutations. Refresh itself is read-only.
    await _refresh(generation);
    guard();
    final stored = prefs.getString(key);
    if (!written || stored != blob) {
      throw EncryptedRecordsUnconfirmedException(label);
    }
    final decoded = await _decrypt(stored!, generation, check: check);
    guard();
    if (_fingerprint(decoded) != expected) {
      throw EncryptedRecordsUnconfirmedException(label);
    }
    return blob;
  }

  Future<void> _removeLegacy(int generation,
      {required void Function() check}) async {
    _requireCurrent(generation);
    check();
    bool removed = false;
    try {
      removed = await NeuraPrefsCache.prefs.remove(legacyKey!);
    } catch (_) {}
    await _refresh(generation);
    _requireCurrent(generation);
    check();
    if (!removed || _needsMigration) {
      throw StateError('The plain-text copy of $label could not be removed.');
    }
  }

  Future<T> _enqueue<T>(Future<T> Function(int generation) operation) {
    try {
      _requireUsable();
    } catch (error, stack) {
      return Future<T>.error(error, stack);
    }
    final generation = _generation;
    Future<T> run() {
      _requireCurrent(generation);
      return operation(generation);
    }

    // An idle queue runs at once instead of chaining onto a finished future,
    // which would otherwise tie every later write to the zone that created it.
    final previous = _pending == 0 ? null : _queue;
    _pending += 1;
    final next = previous == null
        ? Future<T>.sync(run)
        : previous.then<T>((_) => run(), onError: (_) => run());
    final settled = next.then<void>((_) {}, onError: (_) {});
    _queue = settled;
    settled.whenComplete(() {
      _pending -= 1;
      if (_pending == 0 && identical(_queue, settled)) _queue = null;
    });
    return next;
  }

  void _requireUsable() {
    if (_suspended) {
      throw StateError('The $label store is closed for a local-data wipe.');
    }
    if (_unconfirmed) throw EncryptedRecordsUnconfirmedException(label);
  }

  bool _isCurrent(int generation) => !_suspended && generation == _generation;

  void _requireCurrent(int generation) {
    if (!_isCurrent(generation)) {
      throw StateError('The $label operation was cancelled by a wipe.');
    }
    if (_unconfirmed) throw EncryptedRecordsUnconfirmedException(label);
  }

  @visibleForTesting
  bool get isSuspended => _suspended;
}
