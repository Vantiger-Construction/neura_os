import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';
import 'package:neuro_companion/services/emotion_analysis_service.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_tts_service.dart';
import 'package:neuro_companion/services/neura_voice_tone.dart';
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
      native = SyntheticVoiceEngine();
      service = NeuraTtsService.forTesting(native,
          nativeCommandTimeout: const Duration(seconds: 1),
          speechTimeout: const Duration(seconds: 3));
      try {
        await body(tester);
      } finally {
        native.onStop = null;
        final disposing = service.dispose().catchError((Object _) {});
        await tester.pump();
        await tester.pump(const Duration(seconds: 4));
        await disposing;
        debugDefaultTargetPlatformOverride = platform;
        SafeBoot.instance.safeMode.value = safe;
        SafeBoot.instance.restartRequired.value = restart;
      }
    });
  }

  Future<void> finish(WidgetTester tester, Future<void> operation) async {
    await tester.pump();
    await native.event('speak.onComplete');
    await tester.pump();
    await operation;
  }

  Future<void> say(WidgetTester tester, String text) =>
      finish(tester, service.speak(text));

  Future<void> restart() async {
    final catalog = List<dynamic>.of(native.catalog);
    await service.dispose();
    native = SyntheticVoiceEngine()..catalog = catalog;
    service = NeuraTtsService.forTesting(native,
        nativeCommandTimeout: const Duration(seconds: 1),
        speechTimeout: const Duration(seconds: 3));
    await service.warmUp();
  }

  check(
      'catalog rejects malformed and uncertain Android voices in every language',
      (tester) async {
    native.catalog = [
      for (final l in NeuraLanguage.values) ...[
        syntheticVoice('Local ${l.code}', l.tag),
        syntheticVoice('Duplicate', l.tag),
        syntheticVoice('Duplicate', l.tag.replaceAll('-', '_')),
        syntheticVoice('Network', l.tag, network: '1'),
        syntheticVoice('Network bool', l.tag, network: true),
        syntheticVoice('Uninstalled', l.tag, features: 'NoTiNsTaLlEd'),
        {'name': 'Unknown locality', 'locale': l.tag},
        syntheticVoice('Unknown flag', l.tag, network: 'unknown'),
        syntheticVoice('', l.tag),
        {'name': 42, 'locale': l.tag, 'network_required': '0'},
      ],
      syntheticVoice('Bad language', 'english'),
      syntheticVoice('Unsupported', 'pt-BR'),
      null,
      'malformed',
    ];
    for (final l in NeuraLanguage.values) {
      final voices = await service.voicesFor(l);
      expect(
          voices.map((v) => v.name).toSet(), {'Local ${l.code}', 'Duplicate'});
      expect(voices, hasLength(2));
    }
  });

  check('Android accepts only explicit local false, zero and string zero flags',
      (tester) async {
    native.catalog = [
      syntheticVoice('Boolean local', 'en-US', network: false),
      syntheticVoice('Integer local', 'en-GB', network: 0),
      syntheticVoice('String local', 'en-AU', network: '0'),
      syntheticVoice('Uncertain string', 'en-CA', network: 'false'),
    ];
    expect((await service.availableVoices()).map((v) => v.name).toSet(),
        {'Boolean local', 'Integer local', 'String local'});
  });

  check(
      'owned Windows catalog accepts installed desktop voices without Android flags',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    native.catalog = [
      {'name': 'Local SAPI sample', 'locale': 'fr-FR', 'gender': 'female'},
      syntheticVoice('Explicitly online', 'fr-FR', network: '1'),
    ];
    expect((await service.voicesFor(NeuraLanguage.fr)).single.name,
        'Local SAPI sample');
  });

  check(
      'same-name accents are saved together and restored after restart for all five languages',
      (tester) async {
    for (final l in NeuraLanguage.values) {
      native.catalog.add(syntheticVoice('Shared name', l.tag));
      native.catalog.add(syntheticVoice('Shared name', '${l.code}-ZZ'));
    }
    for (final l in NeuraLanguage.values) {
      final voice = (await service.voicesFor(l))
          .singleWhere((v) => v.locale == '${l.code}-ZZ');
      expect(await service.chooseVoiceForLanguage(l, voice), isTrue);
      final record = jsonDecode(
          NeuraPrefsCache.prefs.getString('neura.tts.voice_for.v2.${l.code}')!);
      expect(record, {'name': 'Shared name', 'locale': '${l.code}-ZZ'});
    }
    await restart();
    for (final l in NeuraLanguage.values) {
      await service.voicesFor(l);
      expect(service.selectedVoiceForLanguage(l)?.locale, '${l.code}-ZZ');
      service.setReplyLanguage(l);
      await say(tester, 'Fictional sample ${l.code}.');
      expect(native.utterances.last.locale, '${l.code}-ZZ');
    }
    expect(service.selectedVoiceLocale, 'en-ZZ');
  });

  check(
      'legacy exact identity and unique name-only preferences remain usable without writes',
      (tester) async {
    final prefs = NeuraPrefsCache.prefs;
    await prefs.setString('neura.tts.voice_name', 'English sample');
    await prefs.setString('neura.tts.voice_locale', 'en_GB');
    await prefs.setString('neura.tts.voice_for.v1.it', 'Italian sample');
    await service.warmUp();
    expect(service.selectedVoiceLocale, 'en-GB');
    await service.voicesFor(NeuraLanguage.it);
    expect(service.selectedVoiceForLanguage(NeuraLanguage.it)?.name,
        'Italian sample');
    expect(
        prefs.getKeys().where((k) => k.startsWith('neura.tts.voice_for.v2.')),
        isEmpty);
  });

  check(
      'ambiguous legacy names and corrupt records use a same-language default',
      (tester) async {
    native.catalog.add(syntheticVoice('Natural local fallback', 'fr-FR'));
    await NeuraPrefsCache.prefs
        .setString('neura.tts.voice_for.v1.fr', 'French sample');
    await service.voicesFor(NeuraLanguage.fr);
    expect(service.selectedVoiceForLanguage(NeuraLanguage.fr)?.name,
        'Natural local fallback');
    await NeuraPrefsCache.prefs
        .setString('neura.tts.voice_for.v2.fr', '{broken');
    await service.voicesFor(NeuraLanguage.fr);
    expect(service.selectedVoiceForLanguage(NeuraLanguage.fr)?.name,
        'Natural local fallback');
  });

  check('a saved online or removed voice is never sent to the engine',
      (tester) async {
    await NeuraPrefsCache.prefs.setString('neura.tts.voice_for.v2.es',
        jsonEncode({'name': 'Online saved', 'locale': 'es-MX'}));
    native.catalog.add(syntheticVoice('Online saved', 'es-MX', network: '1'));
    service.setReplyLanguage(NeuraLanguage.es);
    await say(tester, 'Hola, esta es una frase ficticia.');
    expect(native.selections.any((v) => v['name'] == 'Online saved'), isFalse);
    expect(native.utterances.last.locale, startsWith('es-'));
    // The saved choice is retained so a temporarily unavailable voice is not forgotten.
    expect(NeuraPrefsCache.prefs.getString('neura.tts.voice_for.v2.es'),
        contains('Online saved'));
  });

  check('switching among every language preserves English and language choices',
      (tester) async {
    final british = (await service.voicesFor(NeuraLanguage.en))
        .singleWhere((v) => v.locale == 'en-GB');
    await service.chooseVoiceForLanguage(NeuraLanguage.en, british);
    for (final l in [
      NeuraLanguage.es,
      NeuraLanguage.it,
      NeuraLanguage.de,
      NeuraLanguage.fr,
      NeuraLanguage.en
    ]) {
      service.setReplyLanguage(l);
      await say(tester, 'Fictional ${l.code} message.');
      expect(NeuraLanguage.fromCode(native.utterances.last.locale), l);
    }
    expect(native.utterances.last.locale, 'en-GB');
    expect(service.selectedVoiceLocale, 'en-GB');
  });

  check(
      'a delayed reply keeps its requested language while the next turn changes language',
      (tester) async {
    await service.warmUp();
    final gate = Completer<int>();
    native.onVoice = (_) => gate.future;
    service.setReplyLanguage(NeuraLanguage.es);
    final speaking = service.speak('Frase ficticia.');
    await tester.pump();
    service.setReplyLanguage(NeuraLanguage.fr);
    gate.complete(1);
    native.onVoice = null;
    await finish(tester, speaking);
    expect(native.utterances.last.locale, startsWith('es-'));
    expect(service.replyLanguage, NeuraLanguage.fr);
    await say(tester, 'Une phrase fictive.');
    expect(native.utterances.last.locale, startsWith('fr-'));
  });

  check(
      'a missing language produces text-only output and clears its notice after recovery',
      (tester) async {
    native.catalog
        .removeWhere((v) => (v as Map)['locale'].toString().startsWith('it'));
    service.setReplyLanguage(NeuraLanguage.it);
    await say(tester, 'Una frase fittizia.');
    expect(native.utterances, isEmpty);
    expect(service.missingVoice.value, NeuraLanguage.it);
    native.catalog.add(syntheticVoice('Recovered sample', 'it-IT'));
    await service.voicesFor(NeuraLanguage.it);
    await say(tester, 'Un altro esempio.');
    expect(native.utterances.last.locale, 'it-IT');
    expect(service.missingVoice.value, isNull);
  });

  check('missing English cannot use another language for startup or a reply',
      (tester) async {
    native.catalog = [syntheticVoice('French only', 'fr-FR')];
    await say(tester, 'Fictional English phrase.');
    expect(native.utterances, isEmpty);
    expect(service.missingVoice.value, NeuraLanguage.en);
    await expectLater(service.prepareLocalStartupVoice(), throwsStateError);
  });

  check(
      'a language sample is temporary and cannot overwrite a newer reply language or tone',
      (tester) async {
    final spanish = (await service.voicesFor(NeuraLanguage.es)).first;
    await service.setSpeechRateForLanguage(NeuraLanguage.es, .35);
    await service.setMatchMood(true);
    service.setReplyTone(NeuraVoiceTone.steady);
    service.setReplyLanguage(NeuraLanguage.de);
    final preview =
        service.previewVoice(spanish, 'Hola, soy Neura. Así suena mi voz.');
    await tester.pump();
    expect(native.utterances.last.locale, spanish.locale);
    expect(native.utterances.last.rate, .35);
    expect(native.utterances.last.pitch, 1.05);
    service.setReplyLanguage(NeuraLanguage.fr);
    await finish(tester, preview);
    expect(service.replyLanguage, NeuraLanguage.fr);
    expect(service.replyTone, NeuraVoiceTone.steady);
    expect(native.activeVoice?['locale'], startsWith('fr-'));
    expect(
        NeuraPrefsCache.prefs
            .getKeys()
            .where((k) => k.startsWith('neura.tts.voice_for.v2.')),
        isEmpty);
    await say(tester, 'Bonjour, exemple fictif.');
    expect(native.utterances.last.rate, closeTo(.5 * .88, .000001));
  });

  check(
      'Stop dispatches before a pending sample selection completes and prevents replay',
      (tester) async {
    final voice = (await service.voicesFor(NeuraLanguage.es)).first;
    final gate = Completer<int>();
    native.onVoice = (_) => gate.future;
    final preview = service.previewVoice(voice, 'Una muestra ficticia.');
    await tester.pump();
    final stops = native.calls.where((v) => v == 'stop').length;
    await service.stop();
    expect(native.calls.where((v) => v == 'stop').length, greaterThan(stops));
    expect(gate.isCompleted, isFalse,
        reason: 'Stop must not wait for setVoice.');
    gate.complete(1);
    native.onVoice = null;
    await tester.pump();
    await preview;
    expect(native.utterances, isEmpty);
    await say(tester, 'A later fictional reply.');
    expect(native.utterances.single.locale, startsWith('en-'));
  });

  check(
      'a late explicit voice acknowledgement after Stop cannot begin persistence',
      (tester) async {
    final voice = (await service.voicesFor(NeuraLanguage.fr)).first;
    final gate = Completer<int>();
    native.onVoice = (_) => gate.future;
    final choosing = service.chooseVoiceForLanguage(NeuraLanguage.fr, voice);
    await tester.pump();
    await service.stop();
    gate.complete(1);
    native.onVoice = null;
    await tester.pump();
    expect(await choosing, isFalse);
    expect(
        NeuraPrefsCache.prefs.getString('neura.tts.voice_for.v2.fr'), isNull);
  });

  check(
      'rejected selections and direct requests for uncatalogued voices are not saved or sampled',
      (tester) async {
    final voice = (await service.voicesFor(NeuraLanguage.es)).first;
    native.onVoice = (_) async => 0;
    expect(
        await service.chooseVoiceForLanguage(NeuraLanguage.es, voice), isFalse);
    expect(
        NeuraPrefsCache.prefs.getString('neura.tts.voice_for.v2.es'), isNull);
    native.onVoice = null;
    const absent =
        NeuraVoiceOption(name: 'Absent', locale: 'es-MX', gender: 'unknown');
    expect(await service.chooseVoiceForLanguage(NeuraLanguage.es, absent),
        isFalse);
    final failure = expectLater(
        service.previewVoice(absent, 'Muestra ficticia.'), throwsStateError);
    await tester.pump();
    await failure;
    expect(native.utterances, isEmpty);
  });

  for (final safety in ['safe-mode', 'restart-required', 'background']) {
    check('$safety stops a running sample and never replays it',
        (tester) async {
      final voice = (await service.voicesFor(NeuraLanguage.it)).first;
      final preview = service.previewVoice(voice, 'Un esempio fittizio.');
      await tester.pump();
      expect(native.utterances, hasLength(1));
      if (safety == 'safe-mode') SafeBoot.instance.safeMode.value = true;
      if (safety == 'restart-required') {
        SafeBoot.instance.restartRequired.value = true;
      }
      if (safety == 'background') {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      }
      await tester.pump();
      await preview;
      expect(await service.voicesFor(NeuraLanguage.it), isEmpty);
      expect(await service.chooseVoiceForLanguage(NeuraLanguage.it, voice),
          isFalse);
      SafeBoot.instance.safeMode.value = false;
      SafeBoot.instance.restartRequired.value = false;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(native.utterances, hasLength(1));
    });
  }

  check(
      'shared speed and independent overrides survive voices, languages and restart',
      (tester) async {
    await service.setSpeechRate(.65);
    await service.setSpeechRateForLanguage(NeuraLanguage.es, .35);
    await service.setSpeechRateForLanguage(NeuraLanguage.fr, .50);
    await restart();
    expect(service.speechRate, .65);
    expect(service.speechRateFor(NeuraLanguage.es), .35);
    expect(service.speechRateFor(NeuraLanguage.fr), .50);
    expect(service.speechRateFor(NeuraLanguage.de), .65);
    final spanish = (await service.voicesFor(NeuraLanguage.es)).first;
    await service.chooseVoiceForLanguage(NeuraLanguage.es, spanish);
    expect(service.speechRateFor(NeuraLanguage.es), .35);
    await service.setSpeechRateForLanguage(NeuraLanguage.es, null);
    expect(service.speechRateFor(NeuraLanguage.es), .65);
    expect(service.hasSpeechRateForLanguage(NeuraLanguage.es), isFalse);
  });

  check(
      'speed changes affect the next utterance without changing a playing sample',
      (tester) async {
    final voice = (await service.voicesFor(NeuraLanguage.en)).first;
    final preview = service.previewVoice(voice, 'A fictional sample.');
    await tester.pump();
    final ratesBefore = native.calls.where((v) => v == 'rate').length;
    await service.setSpeechRate(.65);
    expect(native.calls.where((v) => v == 'rate').length, ratesBefore);
    expect(native.utterances.last.rate, .5);
    await finish(tester, preview);
    await say(tester, 'A fictional reply.');
    expect(native.utterances.last.rate, .65);
  });

  check(
      'mood multipliers are temporary, bounded, optional and absent from samples',
      (tester) async {
    await service.setSpeechRate(.65);
    await service.setMatchMood(true);
    service.setReplyTone(NeuraVoiceTone.steady);
    await say(tester, 'Fictional steady phrase.');
    expect(native.utterances.last.rate, closeTo(.65 * .88, .000001));
    expect(NeuraPrefsCache.prefs.getDouble('neura.tts.speech_rate'), .65);
    await service.setMatchMood(false);
    service.setReplyTone(NeuraVoiceTone.steady);
    await say(tester, 'Fictional neutral phrase.');
    expect(native.utterances.last.rate, .65);
    await service.setMatchMood(true);
    await service.setSpeechRateForLanguage(NeuraLanguage.es, .35);
    service.setReplyLanguage(NeuraLanguage.es);
    service.setReplyTone(NeuraVoiceTone.steady);
    await say(tester, 'Una frase ficticia.');
    expect(native.utterances.last.rate, closeTo(.35 * .88, .000001));
    expect(service.speechRateFor(NeuraLanguage.es), .35);
    expect(service.speechRate, .65);
    service.setReplyLanguage(null);
    await service.setSpeechRate(.25);
    service.useTone(NeuraVoiceTone.bedtime);
    await say(tester, 'Fictional slow phrase.');
    expect(native.utterances.last.rate, .2);
    await service.setSpeechRate(.75);
    service.setReplyTone(NeuraVoiceTone.forFeeling(
        const EmotionRead(primary: 'joy', intensity: 1)));
    await say(tester, 'Fictional bright phrase.');
    expect(native.utterances.last.rate, inInclusiveRange(.2, .8));
    expect(service.speechRate, .75);
  });

  check('a rejected native Stop quarantines playback until restart',
      (tester) async {
    final voice = (await service.voicesFor(NeuraLanguage.en)).first;
    final preview = service.previewVoice(voice, 'Fictional stop example.');
    await tester.pump();
    final failedPreview = expectLater(preview, throwsStateError);
    native.onStop = () async => 0;
    final failedStop = expectLater(service.stop(), throwsStateError);
    await tester.pump();
    await failedStop;
    await failedPreview;
    native.onStop = null;
    await expectLater(
        service.speak('A fictional later request.'), throwsStateError);
    expect(native.utterances, hasLength(1));
  });

  check('a new explicit reply waits for the Stop acknowledgement',
      (tester) async {
    await service.warmUp();
    final gate = Completer<int>();
    native.onStop = () => gate.future;
    final stopping = service.stop();
    final next = service.speak('A fictional explicitly requested reply.');
    await tester.pump();
    expect(native.utterances, isEmpty);
    gate.complete(1);
    native.onStop = null;
    await stopping;
    await finish(tester, next);
    expect(native.utterances, hasLength(1));
  });

  check('invalid and extreme saved speeds remain finite and bounded',
      (tester) async {
    await service.setSpeechRate(double.nan);
    expect(service.speechRate, .5);
    await service.setSpeechRate(100);
    expect(service.speechRate, .75);
    await service.setSpeechRate(-100);
    expect(service.speechRate, .25);
    await service.setSpeechRateForLanguage(NeuraLanguage.de, double.infinity);
    expect(service.speechRateFor(NeuraLanguage.de), .25);
  });
}
