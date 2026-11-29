import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/screens/neura_voice_settings_screen.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_language_prefs.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';

import '../support/synthetic_voice_engine.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late SyntheticVoiceEngine native;
  late NeuraTtsService service;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });

  void check(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      final platform = debugDefaultTargetPlatformOverride;
      final safe = SafeBoot.instance.safeMode.value;
      final restart = SafeBoot.instance.restartRequired.value;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SafeBoot.instance.safeMode.value = false;
      SafeBoot.instance.restartRequired.value = false;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await NeuraPrefsCache.prefs.clear();
      NeuraLanguagePrefs.instance.resetAfterDataWipe();
      native = SyntheticVoiceEngine();
      service = NeuraTtsService.forTesting(native);
      try {
        await body(tester);
      } finally {
        native.onStop = null;
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await service.dispose();
        debugDefaultTargetPlatformOverride = platform;
        SafeBoot.instance.safeMode.value = safe;
        SafeBoot.instance.restartRequired.value = restart;
      }
    });
  }

  Future<void> show(WidgetTester tester,
      {double width = 800, double scale = 1}) async {
    tester.view.physicalSize = Size(width, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: NeuraVoiceSettingsScreen(service: service),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
    }
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(finder, 220,
          scrollable: find.byType(Scrollable).first, maxScrolls: 40);
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> language(WidgetTester tester, NeuraLanguage language) async {
    final picker = find.byKey(const Key('voice-language'));
    await reveal(tester, picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text(language.nativeName).last);
    await tester.pumpAndSettle();
  }

  Future<void> sample(WidgetTester tester, String id) async {
    final row = find.byKey(ValueKey('voice-$id'));
    await reveal(tester, row);
    await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Play a sample')));
    await tester.pumpAndSettle();
  }

  check(
      'all five languages have installed-accent browsing and localized samples',
      (tester) async {
    await show(tester);
    for (final entry in const [
      (NeuraLanguage.en, 'en-us:English sample', "Hi, I'm Neura."),
      (NeuraLanguage.es, 'es-es:Spanish sample', 'Hola, soy Neura.'),
      (NeuraLanguage.it, 'it-it:Italian sample', 'Ciao, sono Neura.'),
      (NeuraLanguage.de, 'de-de:German sample', 'Hallo, ich bin Neura.'),
      (NeuraLanguage.fr, 'fr-fr:French sample', 'Bonjour, je suis Neura.'),
    ]) {
      await language(tester, entry.$1);
      await sample(tester, entry.$2);
      expect(native.utterances.last.text, startsWith(entry.$3));
      expect(NeuraLanguage.fromCode(native.utterances.last.locale), entry.$1);
      await tester.tap(find.byKey(const Key('stop-voice-sample')));
      await tester.pumpAndSettle();
    }
    expect(
        NeuraPrefsCache.prefs
            .getKeys()
            .where((k) => k.startsWith('neura.tts.voice_for.v2.')),
        isEmpty);
  });

  check(
      'same-name accent selection persists and filter browsing keeps the selected summary',
      (tester) async {
    await show(tester);
    await language(tester, NeuraLanguage.es);
    final mexican = find.byKey(const ValueKey('voice-es-mx:Spanish sample'));
    await reveal(tester, mexican);
    await tester.tap(mexican);
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('save-current-voice'));
    await reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
        jsonDecode(NeuraPrefsCache.prefs
            .getString('neura.tts.voice_for.v2.es')!)['locale'],
        'es-MX');
    final count = native.selections.length;
    final filter = find.byKey(const Key('voice-accent-filter'));
    await reveal(tester, filter);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spanish (Spain)').last);
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('voice-es-mx:Spanish sample')), findsNothing);
    expect(find.text('Selected: Spanish sample · Spanish (Mexico)'),
        findsOneWidget);
    expect(native.selections, hasLength(count));
  });

  check(
      'shared presets and independent language speed survive screen reopening without speech',
      (tester) async {
    await show(tester);
    final faster = find.byKey(const ValueKey('shared-speech-speed-faster'));
    await reveal(tester, faster);
    await tester.tap(faster);
    await tester.pumpAndSettle();
    expect(service.speechRate, .65);
    await language(tester, NeuraLanguage.es);
    final inherit = find.byKey(const Key('use-shared-speed'));
    await reveal(tester, inherit);
    await tester.tap(inherit);
    await tester.pumpAndSettle();
    final slower = find.byKey(const ValueKey('es-speech-speed-slower'));
    await reveal(tester, slower);
    await tester.tap(slower);
    await tester.pumpAndSettle();
    expect(service.speechRateFor(NeuraLanguage.es), .35);
    expect(service.speechRateFor(NeuraLanguage.fr), .65);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await show(tester);
    await language(tester, NeuraLanguage.es);
    await reveal(tester, find.byKey(const Key('use-shared-speed')));
    expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('use-shared-speed')))
            .value,
        isFalse);
    expect(service.speechRateFor(NeuraLanguage.es), .35);
    expect(native.utterances, isEmpty);
  });

  check(
      'the continuous speed slider saves a non-preset rate used by the next sample',
      (tester) async {
    await show(tester);
    final slider = find.byKey(const ValueKey('shared-speech-rate-slider'));
    await reveal(tester, slider);
    await tester.drag(slider, const Offset(54, 0));
    await tester.pumpAndSettle();
    final rate = tester.widget<Slider>(slider).value;
    expect(rate, greaterThan(.5));
    expect(rate, lessThan(.75));
    expect(service.speechRate, closeTo(rate, .000001));
    expect(native.utterances, isEmpty);
    await sample(tester, 'en-us:English sample');
    expect(native.utterances.last.rate, closeTo(rate, .000001));
    await tester.tap(find.byKey(const Key('stop-voice-sample')));
    await tester.pumpAndSettle();
  });

  check(
      'fixed Stop is usable while a sample selection acknowledgement is pending',
      (tester) async {
    await show(tester);
    final gate = Completer<int>();
    native.onVoice = (_) => gate.future;
    await sample(tester, 'en-gb:English sample');
    final before = native.calls.where((v) => v == 'stop').length;
    await tester.tap(find.byKey(const Key('stop-voice-sample')));
    await tester.pump();
    expect(native.calls.where((v) => v == 'stop').length, greaterThan(before));
    gate.complete(1);
    native.onVoice = null;
    await tester.pumpAndSettle();
    expect(native.utterances, isEmpty);
  });

  check(
      'switching output language stops a sample and leaves the conversation language alone',
      (tester) async {
    await show(tester);
    service.setReplyLanguage(NeuraLanguage.de);
    await sample(tester, 'en-gb:English sample');
    await language(tester, NeuraLanguage.fr);
    expect(native.utterances, hasLength(1));
    expect(service.replyLanguage, NeuraLanguage.de);
    expect(find.byKey(const ValueKey('voice-fr-fr:French sample')),
        findsOneWidget);
  });

  check('background return and leaving settings stop samples without replay',
      (tester) async {
    await show(tester);
    await sample(tester, 'en-gb:English sample');
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(native.utterances, hasLength(1));
    expect(native.activeVoice?['locale'], 'en-US');
    await sample(tester, 'en-gb:English sample');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(native.utterances, hasLength(2));
    expect(native.activeVoice?['locale'], 'en-US');
  });

  check(
      'restart-required disables samples and missing-language copy promises no unavailable accent',
      (tester) async {
    native.catalog
        .removeWhere((v) => (v as Map)['locale'].toString().startsWith('it'));
    await show(tester);
    await language(tester, NeuraLanguage.it);
    expect(find.textContaining('No installed local Italian voices'),
        findsOneWidget);
    await language(tester, NeuraLanguage.en);
    SafeBoot.instance.restartRequired.value = true;
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('voice-en-gb:English sample'));
    await reveal(tester, row);
    final play = find.descendant(of: row, matching: find.byType(IconButton));
    expect(tester.widget<IconButton>(play).onPressed, isNull);
    expect(native.utterances, isEmpty);
  });

  check(
      'listening preference changes without starting capture or changing output preferences',
      (tester) async {
    const channel = MethodChannel('neura/local_speech_input');
    final calls = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      return 1;
    });
    addTearDown(() =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await show(tester);
    final picker = find.byKey(const ValueKey('listening-language-auto'));
    await reveal(tester, picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deutsch').last);
    await tester.pumpAndSettle();
    expect(NeuraLanguagePrefs.instance.listeningLanguage, NeuraLanguage.de);
    expect(service.replyLanguage, isNull);
    expect(calls, isEmpty);
    expect(native.utterances, isEmpty);
  });

  check(
      '360 pixel screen at doubled text retains language, speed, accent and Stop controls',
      (tester) async {
    await show(tester, width: 360, scale: 2);
    await language(tester, NeuraLanguage.fr);
    await reveal(tester, find.byKey(const Key('voice-accent-filter')));
    expect(tester.takeException(), isNull);
    await reveal(
        tester, find.byKey(const ValueKey('shared-speech-speed-slower')));
    await tester.tap(find.byKey(const ValueKey('shared-speech-speed-slower')));
    await tester.pumpAndSettle();
    expect(service.speechRate, .35);
    expect(find.byKey(const Key('stop-voice-sample')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
