import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/kids/screens/kids_mode_home_screen.dart';
import 'package:neuro_companion/kids/services/kids_game_library_service.dart';
import 'package:neuro_companion/services/local_owner_login.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeOwner extends LocalOwnerLogin {
  _FakeOwner({required this.configured});
  final bool configured;

  @override
  Future<bool> isConfigured() async => configured;

  @override
  Future<bool> verify(String password) async => password == 'parent-pass';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.clear();
  });

  Future<KidsGameLibraryService> open(
      WidgetTester tester, _FakeOwner owner) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final games = KidsGameLibraryService(openLink: (_) async => true);
    await tester.pumpWidget(MaterialApp(
      home: KidsModeHomeScreen(games: games, ownerLogin: owner),
    ));
    await tester.pumpAndSettle();
    return games;
  }

  testWidgets('the add button appears only in edit mode', (tester) async {
    await open(tester, _FakeOwner(configured: true));
    expect(find.text('Add a game link'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Add a game link'), findsOneWidget);
  });

  testWidgets('without an owner password nothing can be added', (tester) async {
    final games = await open(tester, _FakeOwner(configured: false));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a game link'));
    await tester.pumpAndSettle();
    expect(find.textContaining('needs a Neura owner password'), findsOneWidget);
    expect(find.text('Add a web game'), findsNothing);
    expect(games.games, hasLength(2));
  });

  testWidgets('a wrong password adds nothing', (tester) async {
    final games = await open(tester, _FakeOwner(configured: true));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a game link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'guess');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('That password did not match.'), findsOneWidget);
    expect(find.text('Add a web game'), findsNothing);
    expect(games.games, hasLength(2));
  });

  testWidgets('the owner password lets a parent add a game', (tester) async {
    final games = await open(tester, _FakeOwner(configured: true));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a game link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'parent-pass');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Puzzle Time');
    await tester.enterText(fields.at(1), 'https://games.example/puzzle');
    await tester.tap(find.text('Add'));
    // Saving goes through the preferences plugin, which needs real time.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(games.games.last, 'Puzzle Time');
    expect(find.text('Puzzle Time'), findsOneWidget);
    expect(find.text('Opens in the browser.'), findsOneWidget);
  });
}
