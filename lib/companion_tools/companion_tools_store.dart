import '../core/memory/memory_crypto.dart';
import '../startup/neura_prefs_cache.dart';
import 'companion_tools_models.dart';

abstract interface class CompanionToolsStore {
  bool get authorityCurrent;
  Future<CompanionToolsData> read({required bool Function() current});
  Future<void> write(CompanionToolsData value,
      {required bool Function() current});
}

class EncryptedCompanionToolsStore implements CompanionToolsStore {
  static const storageKey = 'neura.companion_tools.authored.v1';
  MemoryCrypto? _authority;
  bool _hasRecord = false;
  @override
  bool get authorityCurrent {
    if (!_hasRecord) return true;
    try {
      _authority!.requireOsBackedKey();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<CompanionToolsData> read({required bool Function() current}) async {
    if (!current()) throw StateError('Tools review ended.');
    final prefs = NeuraPrefsCache.prefs;
    await prefs.reload();
    if (!current()) throw StateError('Tools review ended.');
    final raw = prefs.getString(storageKey);
    _hasRecord = raw != null;
    _authority = null;
    if (raw == null) return CompanionToolsData();
    if (raw.isEmpty || raw.length > 400000) {
      throw const FormatException('Invalid tools envelope.');
    }
    final crypto = await MemoryCrypto.demo();
    crypto.requireOsBackedKey();
    if (!current()) throw StateError('Tools review ended.');
    final json = await crypto.decryptJson(raw);
    crypto.requireOsBackedKey();
    if (!current()) throw StateError('Tools review ended.');
    final value = CompanionToolsData.fromJson(json);
    _authority = crypto;
    return value;
  }

  @override
  Future<void> write(CompanionToolsData value,
      {required bool Function() current}) async {
    final prefs = NeuraPrefsCache.prefs;
    if (!current()) throw StateError('Tools save ended.');
    if (value.isEmpty) {
      if (!await prefs.remove(storageKey)) {
        throw StateError('Tools removal unconfirmed.');
      }
      await prefs.reload();
      if (prefs.containsKey(storageKey)) {
        throw StateError('Tools removal unconfirmed.');
      }
      _hasRecord = false;
      _authority = null;
      return;
    }
    final crypto = await MemoryCrypto.demo();
    crypto.requireOsBackedKey();
    if (!current()) throw StateError('Tools save ended.');
    final ciphertext = await crypto.encryptJson(value.toJson());
    crypto.requireOsBackedKey();
    if (ciphertext.length > 400000) {
      throw const FormatException('Saved tools are full.');
    }
    if (!current()) throw StateError('Tools save ended.');
    if (!await prefs.setString(storageKey, ciphertext)) {
      throw StateError('Tools save unconfirmed.');
    }
    await prefs.reload();
    if (prefs.getString(storageKey) != ciphertext) {
      throw StateError('Tools save unconfirmed.');
    }
    _authority = crypto;
    _hasRecord = true;
  }
}
