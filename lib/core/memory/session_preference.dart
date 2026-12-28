import 'package:shared_preferences/shared_preferences.dart';

/// The caller serializes mutations of this key and drains them before deletion.
/// Native preference writes can finish after a session has been revoked.
Future<void> writeSessionPreference(SharedPreferences prefs, String key,
    String? value, void Function() requireCurrent) async {
  requireCurrent();
  final previous = prefs.getString(key);
  Future<bool> put(String? data) =>
      data == null ? prefs.remove(key) : prefs.setString(key, data);
  try {
    if (!await put(value)) {
      throw StateError('Local storage rejected the write.');
    }
    requireCurrent();
  } catch (_) {
    // SharedPreferences updates its memory cache before native completion.
    await prefs.reload();
    if (prefs.getString(key) == value && value != previous) {
      if (!await put(previous)) throw StateError('Local rollback failed.');
      await prefs.reload();
      if (prefs.getString(key) != previous) {
        throw StateError('Local rollback could not be verified.');
      }
    }
    rethrow;
  }
}
