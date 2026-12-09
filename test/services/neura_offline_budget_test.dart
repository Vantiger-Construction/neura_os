import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_offline_budget.dart';

Map<String, dynamic> turn(String role, String text) =>
    {'role': role, 'content': text};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('compact preserves newest user text without orphan assistant context',
      () {
    final messages = [
      turn('user', 'a' * 800),
      turn('assistant', 'b' * 300),
      turn('user', 'c' * 900)
    ];
    final retained = NeuraOfflineBudget.compact.retain(messages);
    expect(retained, [messages.last]);
    expect(messages.length, 3);
  });

  test('standard keeps complete recent text and copies retained maps', () {
    final messages = [
      turn('user', 'hello'),
      turn('assistant', 'hi'),
      turn('user', 'next')
    ];
    final retained = NeuraOfflineBudget.standard.retain(messages);
    expect(retained, messages);
    retained.last['content'] = 'changed';
    expect(messages.last['content'], 'next');
  });

  test('UTF-8 cap rejects newest turn rather than truncating it', () {
    expect(() => NeuraOfflineBudget.compact.retain([turn('user', '🙂' * 376)]),
        throwsStateError);
    expect(
        NeuraOfflineBudget.standard
            .retain([turn('user', '🙂' * 376)]).single['content'],
        '🙂' * 376);
  });

  test('history count stays bounded with first user and last user', () {
    final messages = [
      for (var i = 0; i < 25; i++) turn(i.isEven ? 'user' : 'assistant', '$i')
    ];
    final retained = NeuraOfflineBudget.standard.retain(messages);
    // 16 newest turns, minus the leading orphaned assistant reply.
    expect(retained.length, 15);
    expect(retained.first['role'], 'user');
    expect(retained.last['content'], '24');
  });

  group('stable prefix', () {
    // Replays a synthetic chat the way NeuraAiService does: the fingerprints
    // of each window are passed to the next request.
    List<int> starts(NeuraOfflineBudget budget, int exchanges, int bytes) {
      final history = <Map<String, dynamic>>[];
      var previous = <String>[];
      final result = <int>[];
      for (var i = 0; i < exchanges; i++) {
        history.add(turn('user', 'u$i '.padRight(bytes, 'x')));
        final window = budget.retain(history, previous: previous);
        expect(window.length, lessThanOrEqualTo(NeuraOfflineBudget.maxTurns));
        expect(
            window.fold<int>(0, (n, m) => n + (m['content'] as String).length),
            lessThanOrEqualTo(budget.contextBytes));
        expect(window.first['role'], 'user');
        expect(window.last, history.last);
        result.add(
            history.indexWhere((m) => m['content'] == window.first['content']));
        previous = [for (final m in window) NeuraOfflineBudget.fingerprint(m)];
        history.add(turn('assistant', 'a$i '.padRight(bytes, 'y')));
      }
      return result;
    }

    test('byte-bound window keeps its first turn for several replies', () {
      final s = starts(NeuraOfflineBudget.standard, 40, 300);
      final shifts = [
        for (var i = 1; i < s.length; i++)
          if (s[i] != s[i - 1]) i
      ];
      // A sliding window would move on nearly every reply once full.
      expect(shifts.length, lessThan(s.length ~/ 3));
      for (var k = 1; k < shifts.length; k++) {
        expect(shifts[k] - shifts[k - 1], greaterThanOrEqualTo(2));
      }
    });

    test('turn-bound window keeps its first turn for several replies', () {
      final s = starts(NeuraOfflineBudget.standard, 40, 20);
      final shifts = [
        for (var i = 1; i < s.length; i++)
          if (s[i] != s[i - 1]) i
      ];
      expect(shifts.length, lessThan(s.length ~/ 3));
      for (var k = 1; k < shifts.length; k++) {
        expect(shifts[k] - shifts[k - 1], greaterThanOrEqualTo(2));
      }
    });

    test('an edited history falls back to the newest turns that fit', () {
      final messages = [
        for (var i = 0; i < 25; i++) turn(i.isEven ? 'user' : 'assistant', '$i')
      ];
      final retained = NeuraOfflineBudget.standard
          .retain(messages, previous: const ['user:7:12345']);
      expect(retained.length, 15);
      expect(retained.last['content'], '24');
    });

    test('fingerprints carry no text', () {
      final key = NeuraOfflineBudget.fingerprint(turn('user', 'private words'));
      expect(key, isNot(contains('private')));
    });
  });

  test('rejects tool, image and missing current user messages', () {
    expect(() => NeuraOfflineBudget.standard.retain([]), throwsStateError);
    expect(
        () => NeuraOfflineBudget.standard.retain([turn('assistant', 'reply')]),
        throwsStateError);
    expect(
        () => NeuraOfflineBudget.standard
            .retain([turn('tool', 'secret'), turn('user', 'hello')]),
        throwsStateError);
    expect(
        () => NeuraOfflineBudget.standard.retain([
              {
                'role': 'user',
                'content': <String>['image']
              }
            ]),
        throwsStateError);
  });

  test('memory snapshot uses strict schema and conservative floor', () async {
    const channel = MethodChannel('test/offline_memory');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final value in [
      null,
      {'totalMiB': 8192},
      {'totalMiB': '8192', 'availableMiB': 4096},
      {'totalMiB': 8192, 'availableMiB': 9000},
      {'totalMiB': 8192, 'availableMiB': -1}
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readOfflineMemory');
        expect(call.arguments, isNull);
        return value;
      });
      expect(await NeuraOfflineMemory.read(channel: channel), isNull);
    }
    messenger.setMockMethodCallHandler(
        channel, (_) async => {'totalMiB': 8192, 'availableMiB': 3584});
    expect((await NeuraOfflineMemory.read(channel: channel))!.admitted, true);
    expect(const NeuraOfflineMemory(8192, 3583).admitted, false);
    expect(const NeuraOfflineMemory(7167, 4096).admitted, false);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await NeuraOfflineMemory.read(channel: channel), isNull);
  });
}
