import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/care/screens/care_mode_home_screen.dart';
import 'package:neuro_companion/care/screens/neura_care_loop_screen.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });

  setUp(() => SafeBoot.instance.safeMode.value = false);

  Future<void> open(WidgetTester tester, Widget home) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }

  testWidgets('Care Mode opens the Care Loop check-in', (tester) async {
    await open(tester, const CareModeHomeScreen());
    await tester.tap(find.text('Care Loop check-in'));
    await tester.pumpAndSettle();
    expect(find.byType(NeuraCareLoopScreen), findsOneWidget);
  });

  testWidgets('Care Loop opens Care Mode', (tester) async {
    await open(tester, const NeuraCareLoopScreen());
    final link = find.text('Care Mode: playbooks and trusted contacts');
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.byType(CareModeHomeScreen), findsOneWidget);
  });
}
