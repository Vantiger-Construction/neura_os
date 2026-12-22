import 'dart:io';

/// Neura never uses an online service.
///
/// [enforce] runs once at the start of the real app. From then on every Dart
/// HTTP and WebSocket connection must stay on this PC or the home network,
/// saved cloud AI keys are not handed out, and Windows online dictation stays
/// off. Tests that exercise the dormant cloud code do not call it.
///
/// This cannot police other programs: a link the person taps still opens in
/// their browser.
abstract final class NeuraOfflineOnly {
  static bool _enforced = false;

  static bool get enforced => _enforced;

  static void enforce() {
    _enforced = true;
    HttpOverrides.global = LocalOnlyHttpOverrides();
  }

  static void resetForTesting() {
    _enforced = false;
    HttpOverrides.global = null;
  }

  /// This PC, a home-network address, or a name that only resolves locally.
  static bool isLocalHost(String host) {
    final name = host.toLowerCase();
    final address = InternetAddress.tryParse(name);
    if (address == null) {
      return name == 'localhost' ||
          name.endsWith('.localhost') ||
          name.endsWith('.local') ||
          (name.isNotEmpty && !name.contains('.') && !name.contains(':'));
    }
    if (address.isLoopback || address.isLinkLocal) return true;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv6) {
      return (bytes[0] & 0xfe) == 0xfc; // fc00::/7, private
    }
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }
}

class LocalOnlyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (url, proxyHost, proxyPort) async {
      if (!NeuraOfflineOnly.isLocalHost(url.host)) {
        throw const SocketException('Neura does not use online services.');
      }
      return url.isScheme('https')
          ? SecureSocket.startConnect(url.host, url.port, context: context)
          : Socket.startConnect(url.host, url.port);
    };
    return client;
  }
}
