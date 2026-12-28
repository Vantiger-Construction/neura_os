import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An in-memory stand-in for the OS credential store, so code that encrypts
/// with [MemoryCrypto] can run in tests. Returns the stored secrets.
Map<String, String> installFakeSecureStorage() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final secrets = <String, String>{};
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
    final args = (call.arguments as Map?) ?? const {};
    final key = args['key'] as String?;
    switch (call.method) {
      case 'read':
        return secrets[key];
      case 'write':
        secrets[key!] = args['value'] as String;
        return null;
      case 'delete':
        secrets.remove(key);
        return null;
      case 'containsKey':
        return secrets.containsKey(key);
      case 'readAll':
        return Map<String, String>.from(secrets);
      case 'deleteAll':
        secrets.clear();
        return null;
    }
    return null;
  });
  return secrets;
}
