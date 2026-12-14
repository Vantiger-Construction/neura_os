import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_chat_history.dart';
import 'package:neuro_companion/src/core/data_wipe_service.dart';

import '../helpers/data_wipe_fixture.dart';

String _platform(String key) => 'flutter.$key';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final history = NeuraChatHistory.instance;
  var now = DateTime.utc(2026, 12, 11, 9);
  setUp(() {
    now = DateTime.utc(2026, 12, 11, 9);
    history.clock = () => now;
  });

  test('saving is on by default; turned off, it stays off and saves nothing',
      () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      expect(history.enabled, isTrue);
      await history.setEnabled(false);
      expect(history.enabled, isFalse);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      expect(
          fixture.preferences.data
              .containsKey(_platform(NeuraChatHistory.storageKey)),
          isFalse);
      expect(await history.load(), isEmpty);
      fixture.expectIsolation();
    });
  });

  test('a saved exchange is encrypted at rest and reads back in order',
      () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      final raw = fixture
          .preferences.data[_platform(NeuraChatHistory.storageKey)] as String;
      expect(raw, isNot(contains('Synthetic')));
      final saved = await history.load();
      expect(saved.map((t) => (t.isUser, t.text)), [
        (true, 'Synthetic question'),
        (false, 'Synthetic answer'),
      ]);
      expect(saved.first.at, now);
      await history.setEnabled(false);
      fixture.expectIsolation();
    });
  });

  test('messages older than 30 days and beyond 500 are dropped', () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      now = DateTime.utc(2026, 10, 1);
      await history.saveExchange('Synthetic old question', 'Old answer');
      now = DateTime.utc(2026, 12, 11);
      for (var i = 0; i < 260; i++) {
        await history.saveExchange('Synthetic q$i', 'Synthetic a$i');
      }
      final saved = await history.load();
      expect(saved, hasLength(NeuraChatHistory.maxTurns));
      expect(saved.any((t) => t.text.contains('old')), isFalse);
      expect(saved.last.text, 'Synthetic a259');
      expect(saved.first.text, 'Synthetic q10');

      // An expired message is hidden even before the next save prunes it.
      now = DateTime.utc(2027, 1, 20);
      expect(await history.load(), isEmpty);
      await history.setEnabled(false);
    });
  });

  test('turning saving off deletes everything, including a queued save',
      () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      final late = history.saveExchange('Synthetic late', 'Synthetic reply');
      await history.setEnabled(false);
      await late;
      expect(history.enabled, isFalse);
      expect(
          fixture.preferences.data
              .containsKey(_platform(NeuraChatHistory.storageKey)),
          isFalse);
      await history.setEnabled(true);
      expect(await history.load(), isEmpty);
      await history.setEnabled(false);
    });
  });

  test('a falsely acknowledged chat deletion leaves the original readable',
      () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      final key = _platform(NeuraChatHistory.storageKey);
      final original = fixture.preferences.data[key];
      fixture.preferences.ignoredRemovals.add(key);
      await expectLater(history.deleteAll(), throwsStateError);
      expect(fixture.preferences.data[key], original);
      expect(await history.load(), hasLength(2));
      fixture.preferences.ignoredRemovals.clear();
      await history.deleteAll();
      expect(await history.load(), isEmpty);
      fixture.expectIsolation();
    });
  });

  test('identical chat exchanges at one timestamp remain in order', () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      for (var i = 0; i < 2; ++i) {
        await history.saveExchange('Synthetic question', 'Synthetic answer');
      }
      expect((await history.load()).map((t) => t.isUser),
          [true, false, true, false]);
      await history.setEnabled(false);
      fixture.expectIsolation();
    });
  });

  test('an ignored off switch pauses saving until a confirmed retry', () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      final key = _platform(NeuraChatHistory.storageKey);
      final original = fixture.preferences.data[key];
      fixture.preferences.ignoredWrites
          .add(_platform(NeuraChatHistory.enabledKey));
      await expectLater(history.setEnabled(false), throwsStateError);
      expect(history.enabled, isFalse);
      await history.saveExchange('Synthetic late', 'Synthetic reply');
      expect(fixture.preferences.data[key], original);
      fixture.preferences.ignoredWrites.clear();
      await history.setEnabled(false);
      expect(fixture.preferences.data.containsKey(key), isFalse);
      fixture.expectIsolation();
    });
  });

  test('delete all keeps saving on', () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      await history.deleteAll();
      expect(history.enabled, isTrue);
      expect(await history.load(), isEmpty);
      await history.setEnabled(false);
    });
  });

  test('a full local-data wipe removes saved chats and resets the setting',
      () async {
    final fixture = await DataWipeFixture.create();
    await fixture.run(() async {
      await history.setEnabled(true);
      await history.saveExchange('Synthetic question', 'Synthetic answer');
      await NeuraDataWipeService.wipeAllLocalData();
      // No settings survive the wipe, so saving is back to its default.
      expect(history.enabled, isTrue);
      expect(await history.load(), isEmpty);
      expect(
          fixture.preferences.data
              .containsKey(_platform(NeuraChatHistory.storageKey)),
          isFalse);
      // Saving works again after the wipe once turned back on.
      await history.setEnabled(true);
      await history.saveExchange('Synthetic after', 'Synthetic reply');
      expect(await history.load(), hasLength(2));
      await history.setEnabled(false);
      fixture.expectIsolation();
    });
  });
}
