import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/neura_offline_only.dart';

void main() {
  tearDown(NeuraOfflineOnly.resetForTesting);

  test('only this PC and the home network count as local', () {
    for (final host in [
      'localhost',
      '127.0.0.1',
      '::1',
      '192.168.1.20',
      '10.0.0.5',
      '172.16.0.1',
      'homeassistant.local',
      'nas',
    ]) {
      expect(NeuraOfflineOnly.isLocalHost(host), isTrue, reason: host);
    }
    for (final host in [
      'api.anthropic.com',
      'api.openai.com',
      'github.com',
      '8.8.8.8',
      '172.32.0.1',
      '2606:4700::1111',
      '',
    ]) {
      expect(NeuraOfflineOnly.isLocalHost(host), isFalse, reason: host);
    }
  });

  test('once enforced, online requests fail and local ones work', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => request.response
      ..write('ok')
      ..close());
    addTearDown(() => server.close(force: true));
    NeuraOfflineOnly.enforce();
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final local = await client
        .getUrl(Uri.parse('http://127.0.0.1:${server.port}/'))
        .then((request) => request.close());
    expect(local.statusCode, 200);

    await expectLater(
      client.getUrl(Uri.parse('https://api.anthropic.com/v1/messages')),
      throwsA(isA<SocketException>()),
    );
  });
}
