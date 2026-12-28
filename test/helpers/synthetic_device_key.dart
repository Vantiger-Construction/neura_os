import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:neuro_companion/core/memory/memory_crypto.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

/// Exercise production AES-GCM against an isolated in-memory OS key transport.
Future<void> resetSyntheticDeviceKey() async {
  FlutterSecureStorage.setMockInitialValues({});
  await NeuraPrefsCache.init();
  await NeuraPrefsCache.prefs.clear();
  await MemoryCrypto.clearDeviceKey();
  MemoryCrypto.resumeAfterDataWipe();
}
