import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../startup/neura_prefs_cache.dart';
import 'memory_crypto.dart';

/// The platform did not confirm a write. The preferences cache is reloaded
/// from durable storage, so the unconfirmed value is never treated as saved
/// and a retry writes again. If even that reload fails, the store refuses
/// further use in this process.
class EncryptedRecordsUnconfirmedException extends StateError {
  EncryptedRecordsUnconfirmedException(this.label)
      : super('Saving $label could not be confirmed.');
  final String label;
}

/// A list of JSON records kept encrypted at rest under one preference key,
/// with the same OS-backed key as [MemoryCrypto]'s other callers.
///
/// - A record list stored in plain text by an older version is read once,
///   written back encrypted, verified, and only then removed.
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
  }) : assert((legacyKey == null) == (readLegacy == null));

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

  Future<void>? _queue;
  int _pending = 0;
  bool _suspended = false;
  bool _unconfirmed = false;
  int _generation = 0;

  /// Current records. Migrates an old plain-text copy on first read.
  Future<List<Map<String, dynamic>>> read() async {
    _requireUsable();
    if (_needsMigration) {
      return _enqueue((generation) => _load(generation, migrate: true));
    }
    return _load(_generation, migrate: false);
  }

  /// Replaces all records.
  Future<void> write(List<Map<String, dynamic>> records) =>
      _enqueue((generation) => _persist(records, generation));

  /// Reads, changes and writes the records as one queued step. Returns
  /// whatever [change] returns; the list it is given may be modified in place.
  Future<T> update<T>(
    FutureOr<T> Function(List<Map<String, dynamic>> records) change,
  ) =>
      _enqueue((generation) async {
        final records = await _load(generation, migrate: false);
        final result = await change(records);
        await _persist(records, generation);
        return result;
      });

  /// Removes the stored records, queued after any write in flight. Throws if
  /// the removal cannot be confirmed, so a caller never reports a deletion
  /// that did not happen.
  Future<void> delete() => _enqueue((generation) async {
        _requireCurrent(generation);
        final prefs = NeuraPrefsCache.prefs;
        final removed = await prefs.remove(key);
        if (!removed || prefs.containsKey(key)) {
          await _discardUnconfirmedCache();
          throw StateError('Deleting $label could not be confirmed.');
        }
      });

  /// Revokes queued and later operations, then waits for the one in flight.
  Future<void> resetAfterDataWipe() async {
    _suspended = true;
    _generation += 1;
    Object? drainFailure;
    final queue = _queue;
    if (queue != null) {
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
    _suspended = false;
    _unconfirmed = false;
  }

  bool get _needsMigration {
    final legacy = legacyKey;
    return legacy != null && NeuraPrefsCache.prefs.containsKey(legacy);
  }

  Future<List<Map<String, dynamic>>> _load(
    int generation, {
    required bool migrate,
  }) async {
    _requireCurrent(generation);
    final prefs = NeuraPrefsCache.prefs;
    final blob = prefs.getString(key);
    if (blob != null && blob.trim().isNotEmpty) {
      final records = await _decrypt(blob, generation);
      // A plain-text copy left by an interrupted migration is now redundant.
      if (migrate && _needsMigration) await _removeLegacy(generation);
      return records;
    }
    if (!_needsMigration) return <Map<String, dynamic>>[];
    final legacy = readLegacy!(prefs);
    if (migrate) await _persist(legacy, generation);
    return legacy;
  }

  Future<List<Map<String, dynamic>>> _decrypt(
    String blob,
    int generation,
  ) async {
    final crypto = await MemoryCrypto.demo();
    _requireCurrent(generation);
    final decrypted = await crypto.decryptJson(blob);
    _requireCurrent(generation);
    final rows = decrypted['items'];
    if (rows is! List || rows.any((row) => row is! Map)) {
      throw FormatException('Stored $label could not be read.');
    }
    return rows
        .cast<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _persist(
    List<Map<String, dynamic>> records,
    int generation,
  ) async {
    _requireCurrent(generation);
    final crypto = await MemoryCrypto.demo();
    _requireCurrent(generation);
    final blob = await crypto.encryptJson({'items': records});
    _requireCurrent(generation);
    final prefs = NeuraPrefsCache.prefs;
    bool written;
    try {
      written = await prefs.setString(key, blob);
    } catch (_) {
      await _discardUnconfirmedCache();
      throw EncryptedRecordsUnconfirmedException(label);
    }
    if (!_isCurrent(generation)) {
      // A wipe began while this write was in flight: do not leave it behind.
      await prefs.remove(key);
      _requireCurrent(generation);
    }
    if (!written || prefs.getString(key) != blob) {
      await _discardUnconfirmedCache();
      throw EncryptedRecordsUnconfirmedException(label);
    }
    // Prove the stored copy decrypts before dropping any plain-text copy.
    await _decrypt(blob, generation);
    if (_needsMigration) await _removeLegacy(generation);
  }

  /// Drops the speculative cached value of a write the platform did not
  /// confirm, so reads and retries see durable storage again.
  Future<void> _discardUnconfirmedCache() async {
    try {
      await NeuraPrefsCache.prefs.reload();
    } catch (_) {
      _unconfirmed = true;
    }
  }

  Future<void> _removeLegacy(int generation) async {
    _requireCurrent(generation);
    final removed = await NeuraPrefsCache.prefs.remove(legacyKey!);
    if (!removed) {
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
