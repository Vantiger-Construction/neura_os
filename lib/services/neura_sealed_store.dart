import 'dart:async';

import '../core/memory/memory_crypto.dart';
import '../startup/neura_prefs_cache.dart';

/// One JSON document kept in preferences, encrypted with the device memory
/// key. Writes are serialized; a local data wipe clears the preferences and
/// the key together.
class NeuraSealedStore {
  NeuraSealedStore(
    this.key, {
    Future<String> Function(Map<String, dynamic>)? encrypt,
    Future<Map<String, dynamic>> Function(String)? decrypt,
  })  : _encrypt = encrypt ??
            ((json) async => (await MemoryCrypto.demo()).encryptJson(json)),
        _decrypt = decrypt ??
            ((blob) async => (await MemoryCrypto.demo()).decryptJson(blob));

  final String key;
  final Future<String> Function(Map<String, dynamic>) _encrypt;
  final Future<Map<String, dynamic>> Function(String) _decrypt;
  Future<void> _tail = Future<void>.value();

  /// The document, or an empty one when nothing is stored.
  Future<Map<String, dynamic>> read() async {
    final blob = NeuraPrefsCache.prefs.getString(key);
    if (blob == null) return <String, dynamic>{};
    return _decrypt(blob);
  }

  /// Reads, changes and writes the document as one serialized step.
  Future<T> update<T>(
    FutureOr<T> Function(Map<String, dynamic> document) change,
  ) {
    final next = _tail.then((_) async {
      final document = await read();
      final result = await change(document);
      final blob = await _encrypt(document);
      if (!await NeuraPrefsCache.prefs.setString(key, blob)) {
        throw StateError('Could not be saved on this device.');
      }
      return result;
    });
    _tail = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// A list of JSON maps stored under [field].
  static List<Map<String, dynamic>> listOf(
    Map<String, dynamic> document,
    String field,
  ) {
    final value = document[field];
    if (value is! List) return [];
    return [
      for (final item in value)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }
}
