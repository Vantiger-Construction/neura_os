import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/navigation/neura_screen_targets.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_map.dart';
import 'package:neuro_companion/neura_shell/neura_screen_opener.dart';

void main() {
  late bool safeMode;
  late NeuraScreenOpener opener;

  setUp(() {
    safeMode = false;
    opener = NeuraScreenOpener(safeMode: () => safeMode);
  });

  test('opens a requested screen once its reply settles', () {
    expect(opener.request('mood-history', owner: 'r1'), isTrue);
    expect(opener.pending?.id, 'mood-history');
    expect(opener.settle('r2'), isNull, reason: 'another reply');
    expect(opener.settle('r1')?.screen.id, 'mood-history');
    expect(opener.pending, isNull);
    expect(opener.settle('r1'), isNull, reason: 'only once');
  });

  test('refuses guide-only, unknown and chat screens', () {
    for (final id in <String>[
      'controls',
      'money',
      'trusted-devices',
      'talk-voice',
      'talk',
      'privacy',
      'not-a-screen',
      '',
    ]) {
      expect(opener.request(id, owner: 'r1'), isFalse, reason: id);
    }
    expect(opener.pending, isNull);
  });

  test('allows one screen per reply', () {
    expect(opener.request('quests', owner: 'r1'), isTrue);
    expect(opener.request('jokes', owner: 'r1'), isFalse);
    expect(opener.settle('r1')?.screen.id, 'quests');
  });

  test('a stopped or failed reply drops its screen', () {
    expect(opener.request('quests', owner: 'r1'), isTrue);
    opener.drop('other');
    expect(opener.pending?.id, 'quests');
    opener.drop('r1');
    expect(opener.settle('r1'), isNull);
  });

  test('never queues or opens in Safe Mode', () {
    safeMode = true;
    expect(opener.request('quests', owner: 'r1'), isFalse);
    safeMode = false;
    expect(opener.request('quests', owner: 'r1'), isTrue);
    safeMode = true;
    expect(opener.settle('r1'), isNull);
    expect(opener.pending, isNull);
  });

  test(
      'every screen Neura may open has the widget its palette or voice '
      'command opens, under the same route', () {
    final openable = NeuraAppMap.openable.toList();
    expect(openable, isNotEmpty);
    for (final screen in openable) {
      final target = neuraScreenTarget(screen.id);
      expect(target, isNotNull, reason: screen.id);
      expect(target!.route, screen.route, reason: screen.id);
      expect(NeuraScreenOpener.canOpen(screen.id), isTrue, reason: screen.id);
    }
  });

  test('guide-only screens have no target', () {
    for (final screen in NeuraAppMap.screens) {
      if (screen.access == NeuraScreenAccess.guideOnly) {
        expect(neuraScreenTarget(screen.id), isNull, reason: screen.id);
        expect(NeuraScreenOpener.canOpen(screen.id), isFalse,
            reason: screen.id);
      }
    }
  });
}
