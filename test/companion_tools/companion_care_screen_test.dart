import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_screen.dart';
import 'package:neuro_companion/companion_tools/companion_locale.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/companion_tools/companion_tools_models.dart';
import 'package:neuro_companion/companion_tools/companion_tools_service.dart';
import 'package:neuro_companion/companion_tools/companion_tools_store.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/teaching/teach_neura_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements CompanionToolsStore {
  CompanionToolsData value = CompanionToolsData();
  int reads = 0;
  @override
  bool get authorityCurrent => true;
  @override
  Future<CompanionToolsData> read({required bool Function() current}) async {
    reads++;
    if (!current()) throw StateError('revoked');
    return value;
  }

  @override
  Future<void> write(CompanionToolsData v,
      {required bool Function() current}) async {
    if (!current()) throw StateError('revoked');
    value = v;
  }
}

Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    CompanionPrivacy.reveal();
    CompanionToolsService.resetWipeForTesting();
    await CompanionLocale.select(NeuraLanguage.en);
  });
  tearDown(() {
    CompanionPrivacy.reveal();
    SafeBoot.instance.safeMode.value = false;
  });
  Widget app(Widget child) =>
      MaterialApp(navigatorObservers: [teachNeuraRouteObserver], home: child);
  testWidgets(
      'care entry does not decrypt saved records and reviewed chapter save is explicit',
      (tester) async {
    final disk = _Store();
    final service = CompanionToolsService(
        store: disk, requirePreferences: false, profileMode: () => false);
    addTearDown(service.dispose);
    await tester.pumpWidget(app(CompanionCareScreen(service: service)));
    await tester.pumpAndSettle();
    expect(disk.reads, 0);
    await tester.ensureVisible(find.text('Review saved tools on this device'));
    await tester.tap(find.text('Review saved tools on this device'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field('Chapter title'));
    await tester.enterText(field('Chapter title'), 'Fictional move');
    await tester.ensureVisible(field('What is happening in my life'));
    await tester.enterText(
        field('What is happening in my life'), 'Packing a fictional room');
    expect(disk.value.chapters, isEmpty);
    await tester.ensureVisible(find.text('Save reviewed chapter'));
    await tester.tap(find.text('Save reviewed chapter'));
    await tester.pumpAndSettle();
    expect(disk.value.chapters.single.title, 'Fictional move');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('privacy clears private reflection and editor undo state',
      (tester) async {
    final service = CompanionToolsService(
        store: _Store(), requirePreferences: false, profileMode: () => false);
    addTearDown(service.dispose);
    await tester.pumpWidget(app(CompanionCareScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(field('What I need'), 500,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(field('What I need'), 'Fictional private sentence');
    CompanionPrivacy.hide();
    await tester.pump();
    expect(find.text('Fictional private sentence'), findsNothing);
    CompanionPrivacy.reveal();
    await tester.pump();
    await tester.scrollUntilVisible(field('What I need'), 500,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<TextField>(field('What I need')).controller!.text,
        isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('changing tool language keeps an unsaved chapter',
      (tester) async {
    final service = CompanionToolsService(
        store: _Store(), requirePreferences: false, profileMode: () => false);
    addTearDown(service.dispose);
    await tester.pumpWidget(app(CompanionCareScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field('Chapter title'));
    await tester.enterText(field('Chapter title'), 'Fictional private chapter');
    await tester.tap(find.byTooltip('Tool language'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field(ct('Chapter title')));
    expect(
        tester.widget<TextField>(field(ct('Chapter title'))).controller!.text,
        'Fictional private chapter');
    expect(CompanionLocale.language, NeuraLanguage.es);
    await tester.pumpWidget(const SizedBox());
  });
  for (final language in NeuraLanguage.values) {
    testWidgets(
        'care controls render in ${language.code} on a narrow enlarged-text screen',
        (tester) async {
      await CompanionLocale.select(language);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = CompanionToolsService(
          store: _Store(), requirePreferences: false, profileMode: () => false);
      addTearDown(service.dispose);
      await tester.pumpWidget(app(MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: CompanionCareScreen(service: service))));
      await tester.pumpAndSettle();
      expect(find.text(ct('Understand Me First')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
