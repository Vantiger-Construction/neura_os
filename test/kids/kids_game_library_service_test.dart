import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/kids/services/kids_game_library_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Uri> opened;
  KidsGameLibraryService service() =>
      KidsGameLibraryService(openLink: (url) async {
        opened.add(url);
        return true;
      });

  setUp(() async {
    opened = [];
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.clear();
  });

  test('built-in games stay and open inside Neura', () async {
    final games = service();
    await games.load();
    expect(games.games, ['Calm Breathing Game', 'Gratitude Stars']);
    expect(await games.launchGame('Gratitude Stars'), isTrue);
    expect(opened, isEmpty);
    expect(games.isParentAdded('Gratitude Stars'), isFalse);
  });

  test('a parent-added game is saved, reloaded and opened in the browser',
      () async {
    await service().addLink('  Puzzle Time ', 'https://games.example/puzzle');
    final reloaded = service();
    await reloaded.load();
    expect(reloaded.games.last, 'Puzzle Time');
    expect(reloaded.isParentAdded('Puzzle Time'), isTrue);
    expect(await reloaded.launchGame('Puzzle Time'), isTrue);
    expect(opened, [Uri.parse('https://games.example/puzzle')]);

    await reloaded.removeLink('Puzzle Time');
    final after = service();
    await after.load();
    expect(after.games, hasLength(2));
  });

  test('only full https links with a fresh name are accepted', () async {
    final games = service();
    await games.load();
    for (final url in [
      'http://games.example',
      'file:///C:/Windows/notepad.exe',
      'javascript:alert(1)',
      'games.example',
      'https://user:secret@games.example',
      'https://',
    ]) {
      expect(() => games.addLink('Game', url), throwsArgumentError,
          reason: url);
    }
    expect(
        () => games.addLink('', 'https://games.example'), throwsArgumentError);
    expect(() => games.addLink('gratitude stars', 'https://games.example'),
        throwsArgumentError);
    expect(games.games, hasLength(2));
  });

  test('holds at most twelve added games', () async {
    final games = service();
    await games.load();
    for (var i = 0; i < KidsGameLibraryService.maxParentGames; i++) {
      await games.addLink('Game $i', 'https://games.example/$i');
    }
    expect(() => games.addLink('One more', 'https://games.example/x'),
        throwsArgumentError);
  });

  test('a damaged saved list is ignored', () async {
    await NeuraPrefsCache.prefs
        .setString(KidsGameLibraryService.storageKey, '{not json');
    final games = service();
    await games.load();
    expect(games.games, hasLength(2));
  });
}
