import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_home_scene_editor.dart';
import 'package:neuro_companion/companion_tools/companion_performance.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/companion_tools/companion_privacy_shell.dart';
import 'package:neuro_companion/companion_tools/companion_tools_models.dart';
import 'package:neuro_companion/companion_tools/companion_tools_screen.dart';
import 'package:neuro_companion/companion_tools/companion_tools_service.dart';
import 'package:neuro_companion/companion_tools/companion_tools_store.dart';
import 'package:neuro_companion/modules/chat/neura_rehearsal_screen.dart';
import 'package:neuro_companion/modules/core/app_log.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/neura_ai_service.dart';
import 'package:neuro_companion/services/neura_generation_cancel.dart';
import 'package:neuro_companion/services/neura_model_router.dart';
import 'package:neuro_companion/services/neura_ollama_chat.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:neuro_companion/teaching/teach_neura_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements CompanionToolsStore {
  CompanionToolsData data = CompanionToolsData();
  int reads = 0, writes = 0;
  @override
  bool get authorityCurrent => true;
  @override
  Future<CompanionToolsData> read({required bool Function() current}) async {
    if (!current()) throw StateError('Revoked');
    reads++;
    return data;
  }

  @override
  Future<void> write(CompanionToolsData value,
      {required bool Function() current}) async {
    if (!current()) throw StateError('Revoked');
    writes++;
    data = value;
  }
}

class _PausedModel extends NeuraOllamaChat {
  _PausedModel() : super(supported: true);
  final entered = Completer<void>();
  final result = Completer<String>();
  NeuraGenerationCancel? token;
  @override
  Future<String> reply(
      {required String system,
      required List<Map<String, dynamic>> messages,
      required NeuraGenerationCancel cancel,
      void Function(String partial)? onPartial,
      List<Map<String, dynamic>> tools = const [],
      String cue = '',
      int? maxTokens}) async {
    token = cancel;
    entered.complete();
    return result.future;
  }
}

Finder _field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label);
Widget _app(Widget screen) =>
    MaterialApp(navigatorObservers: [teachNeuraRouteObserver], home: screen);
CompanionToolsService _service(_Store store) => CompanionToolsService(
    store: store, requirePreferences: false, profileMode: () => false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
    await AppLog.instance.resetAfterDataWipe();
  });
  setUp(() {
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    CompanionPrivacy.reveal();
    CompanionToolsService.resetWipeForTesting();
  });
  tearDown(() {
    CompanionPrivacy.reveal();
    SafeBoot.instance.safeMode.value = false;
    CompanionPerformance.instance.resetAfterDataWipe();
  });

  testWidgets(
      'all ten tools are reachable without reading saved content at hub entry',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store(), service = _service(_Store());
    addTearDown(service.dispose);
    final actual = _service(store);
    addTearDown(actual.dispose);
    await tester.pumpWidget(_app(CompanionToolsScreen(service: actual)));
    await tester.pumpAndSettle();
    for (final tool in CompanionTool.values) {
      expect(find.text(tool.title), findsOneWidget);
    }
    expect(store.reads, 0);
    expect(store.writes, 0);
    await tester.tap(find.text('Teach Neura My Way'));
    await tester.pumpAndSettle();
    expect(find.text('Routine name'), findsOneWidget);
    expect(store.reads, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('routine edit, save and guided steps never execute actions',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store(), service = _service(_Store());
    addTearDown(service.dispose);
    final owner = _service(store);
    addTearDown(owner.dispose);
    await tester.pumpWidget(_app(
        CompanionToolsScreen(tool: CompanionTool.routines, service: owner)));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Routine name'), 'Fictional routine');
    await tester.enterText(_field('Phrase after “Neura,”'), 'help me prepare');
    await tester.enterText(_field('Steps — one per line, up to 12'),
        'Choose a book.\nPut it in the bag.');
    await tester.tap(find.text('Save routine on this device'));
    await tester.pumpAndSettle();
    expect(store.data.routines.single.steps,
        ['Choose a book.', 'Put it in the bag.']);
    await tester.tap(find.text('Fictional routine').first);
    await tester.pumpAndSettle();
    expect(find.text('Choose a book.'), findsOneWidget);
    await tester.tap(find.text('Next step'));
    await tester.pumpAndSettle();
    expect(find.text('Put it in the bag.'), findsOneWidget);
    await tester.tap(find.text('Finish routine'));
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    await tester.tap(find.text('Edit routine'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('Routine name')).controller!.text,
        'Fictional routine');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'bookmarks save only reviewed fields and can be reopened after restart',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store();
    final owner = _service(store);
    addTearDown(owner.dispose);
    await tester.pumpWidget(_app(CompanionToolsScreen(
        tool: CompanionTool.bookmarks,
        service: owner,
        draftProgress: 'Fictional draft to review.')));
    await tester.pumpAndSettle();
    expect(store.writes, 0);
    await tester.enterText(
        _field('Task or conversation title'), 'Prepare a fictional bag');
    await tester.enterText(
        _field('Where I left off — review before saving'), 'Selected a book.');
    await tester.enterText(_field('Next step'), 'Choose a notebook.');
    await tester.tap(find.text('Save bookmark on this device'));
    await tester.pumpAndSettle();
    expect(store.data.bookmarks.single.progress, 'Selected a book.');
    await tester.pumpWidget(const SizedBox());
    final restarted = _service(store);
    addTearDown(restarted.dispose);
    await tester.pumpWidget(_app(CompanionToolsScreen(
        tool: CompanionTool.bookmarks, service: restarted)));
    await tester.pumpAndSettle();
    expect(find.text('Next: Choose a notebook.'), findsOneWidget);
    expect(store.writes, 1);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('document source lines and checklist stay session-local',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store();
    final owner = _service(store);
    addTearDown(owner.dispose);
    await tester.pumpWidget(_app(
        CompanionToolsScreen(tool: CompanionTool.paperwork, service: owner)));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Document text'),
        '\nFictional invoice\nPlease pay \$15 by 2026-12-04.');
    await tester.tap(find.text('Review source and build checklist'));
    await tester.pumpAndSettle();
    expect(find.text('[L3] Please pay \$15 by 2026-12-04.'), findsOneWidget);
    expect(find.text('Source line 3'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(store.reads, 0);
    expect(store.writes, 0);
    SafeBoot.instance.safeMode.value = true;
    await tester.pumpAndSettle();
    SafeBoot.instance.safeMode.value = false;
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('Document text')).controller!.text,
        isEmpty);
    expect(find.text('[L3] Please pay \$15 by 2026-12-04.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('decision inputs produce explicit unknown ratings',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _Store();
    final owner = _service(store);
    addTearDown(owner.dispose);
    await tester.pumpWidget(_app(
        CompanionToolsScreen(tool: CompanionTool.decisions, service: owner)));
    await tester.pumpAndSettle();
    await tester.enterText(
        _field('What am I deciding?'), 'Which fictional material?');
    await tester.enterText(_field('Options — 2 to 4, one per line'), 'A\nB');
    await tester.enterText(_field('Priorities — 1 to 5, one per line'), 'Cost');
    await tester.tap(find.text('Build comparison'));
    await tester.pumpAndSettle();
    expect(find.text('Unknown'), findsNWidgets(2));
    expect(find.text('Fill every rating to compare fairly.'), findsNWidgets(2));
    await tester.tap(find.text('Save this reviewed comparison'));
    await tester.pumpAndSettle();
    expect(store.data.decisions.single.ratings, [
      [null],
      [null]
    ]);
    expect(store.data.decisions.single.score(0), isNull);
    await tester.tap(find.text('Unknown').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 / 5').last);
    await tester.pumpAndSettle();
    expect(find.text('Which fictional material?'), findsWidgets);
    await tester.tap(find.text('Unknown').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3 / 5').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save this reviewed comparison'));
    await tester.pumpAndSettle();
    expect(store.data.decisions.single.ratings, [
      [5],
      [3]
    ]);
    expect(store.data.decisions.single.score(0), 5);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'virtual home scene preview and undo do not imply real device state',
      (tester) async {
    await tester.pumpWidget(_app(const Scaffold(
        body: SingleChildScrollView(
            child: CompanionHomeSceneEditor(
                actionLabel: 'Fictional light action')))));
    await tester.tap(find.text('Preview scene'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Virtual room\nLights: 50%'), findsOneWidget);
    expect(find.textContaining('Neura cannot inspect'), findsOneWidget);
    await tester.tap(find.text('Undo virtual preview'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Virtual room\nLights:'), findsNothing);
  });
  testWidgets(
      'privacy curtain removes private paint and semantics and preserves navigator state',
      (tester) async {
    final semantics = tester.ensureSemantics();

    var state = 0;
    await tester.pumpWidget(MaterialApp(
        home: CompanionPrivacyShell(
            child: Scaffold(
                body: Column(children: [
      const Text('Fictional private card'),
      TextButton(onPressed: () => state++, child: const Text('Private action')),
    ])))));
    await tester.tap(find.text('Someone’s here'));
    await tester.pumpAndSettle();
    expect(find.text('Fictional private card'), findsNothing);
    expect(find.text('Private action'), findsNothing);
    expect(find.bySemanticsLabel('Fictional private card'), findsNothing);
    expect(state, 0);
    await tester.tap(find.text('Show my workspace'));
    await tester.pumpAndSettle();
    expect(find.text('Fictional private card'), findsOneWidget);
    expect(state, 0);
    expect(tester.takeException(), isNull);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'practice template, Stop and delayed reply suppression work locally',
      (tester) async {
    final model = _PausedModel();
    addTearDown(model.dispose);
    final ai = NeuraAiService.forTesting(
        modelRouter: NeuraSecureModelRouter(),
        configuredReader: () => false,
        ollama: model);
    await tester.pumpWidget(
        _app(NeuraRehearsalScreen(localOllama: true, aiService: ai)));
    await tester.tap(find.byTooltip('Practice scenario'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Job interview'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('rehearsal-who')))
            .controller!
            .text,
        'An interviewer');
    await tester.tap(find.byKey(const Key('rehearsal-start')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rehearsal-message')),
        'I built a fictional project.');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => model.entered.future);
    await tester.pump();
    await tester.tap(find.byTooltip('Stop practice immediately'));
    await tester.pump();
    expect(model.token!.isCancelled, isTrue);
    model.result.complete('Late fictional reply.');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Late fictional reply.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'Android guided practice works without a model and labels its self-review',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester
          .pumpWidget(_app(const NeuraRehearsalScreen(localOllama: true)));
      expect(find.textContaining('Guided prompts — no model'), findsOneWidget);
      await tester.tap(find.byTooltip('Practice scenario'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Job interview'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rehearsal-start')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('rehearsal-message')),
          'I built a fictional project.');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('What would you like the other person to understand?'),
          findsOneWidget);
      expect(find.text('Practice prompt'), findsOneWidget);
      await tester.tap(find.text('How did I do?'));
      await tester.pumpAndSettle();
      expect(find.text('Self-review prompts'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('practice is cleared by privacy and cannot restart itself',
      (tester) async {
    await tester
        .pumpWidget(_app(const NeuraRehearsalScreen(localOllama: true)));
    await tester.tap(find.byTooltip('Practice scenario'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appointment'));
    await tester.pumpAndSettle();
    CompanionPrivacy.hide();
    await tester.pumpAndSettle();
    CompanionPrivacy.reveal();
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('rehearsal-who')))
            .controller!
            .text,
        isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'tool foreground return restores controls without restoring a document draft',
      (tester) async {
    final owner = _service(_Store());
    addTearDown(owner.dispose);
    await tester.pumpWidget(_app(
        CompanionToolsScreen(tool: CompanionTool.paperwork, service: owner)));
    await tester.pumpAndSettle();
    await tester.enterText(_field('Document text'), 'Fictional private draft.');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('Document text')).controller!.text,
        isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'practice foreground return restores setup without previous private role text',
      (tester) async {
    await tester
        .pumpWidget(_app(const NeuraRehearsalScreen(localOllama: true)));
    await tester.enterText(
        find.byKey(const Key('rehearsal-who')), 'Fictional private role.');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('rehearsal-who')))
            .controller!
            .text,
        isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact large-text tools and practice layouts remain usable',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final owner = _service(_Store());
    addTearDown(owner.dispose);
    for (final tool in [
      CompanionTool.hearing,
      CompanionTool.home,
      CompanionTool.performance
    ]) {
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
              child: CompanionToolsScreen(
                  key: ValueKey(tool), tool: tool, service: owner))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: tool.title);
    }
    await tester.pumpWidget(const SizedBox());
  });
  test(
      'performance policy persists, reacts to content-free frame pressure and recovers',
      () async {
    await CompanionPerformance.instance
        .select(CompanionPerformanceMode.automatic);
    for (var i = 0; i < 10; i++) {
      CompanionPerformance.instance
          .recordFrame(const Duration(milliseconds: 50));
    }
    expect(CompanionPerformance.instance.reduceEffects, isTrue);
    for (var i = 0; i < 30; i++) {
      CompanionPerformance.instance
          .recordFrame(const Duration(milliseconds: 10));
    }
    expect(CompanionPerformance.instance.reduceEffects, isFalse);
    await CompanionPerformance.instance
        .select(CompanionPerformanceMode.economy);
    expect(NeuraPrefsCache.prefs.getString(CompanionPerformance.storageKey),
        'economy');
    expect(CompanionPerformance.instance.reduceEffects, isTrue);
  });
}
