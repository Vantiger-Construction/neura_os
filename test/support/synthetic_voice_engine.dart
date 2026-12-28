import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Fictional catalog and acknowledgements; never calls a native speech engine.
Map<String, Object> syntheticVoice(String name, String locale,
        {Object network = '0', String features = ''}) =>
    {
      'name': name,
      'locale': locale,
      'gender': 'female',
      'network_required': network,
      'features': features
    };

class SyntheticVoiceEngine extends FlutterTts {
  List<dynamic> catalog = [
    syntheticVoice('English sample', 'en-US'),
    syntheticVoice('English sample', 'en-GB'),
    syntheticVoice('Spanish sample', 'es-ES'),
    syntheticVoice('Spanish sample', 'es-MX'),
    syntheticVoice('Italian sample', 'it-IT'),
    syntheticVoice('German sample', 'de-DE'),
    syntheticVoice('French sample', 'fr-FR'),
    syntheticVoice('French sample', 'fr-CA'),
  ];
  final selections = <Map<String, String>>[];
  final utterances = <({
    String text,
    String? name,
    String? locale,
    double rate,
    double pitch
  })>[];
  final calls = <String>[];
  Map<String, String>? activeVoice;
  double rate = .5;
  double pitch = 1.05;
  Future<int> Function(Map<String, String>)? onVoice;
  Future<int> Function()? onStop;
  Future<List<dynamic>> Function()? onCatalog;

  Future<void> event(String method) async {
    await platformCallHandler(MethodCall(method, null));
  }

  @override
  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) =>
      throw StateError('Native completion waiting must remain disabled.');
  @override
  Future<dynamic> get getVoices async {
    calls.add('catalog');
    return onCatalog == null ? List<dynamic>.of(catalog) : await onCatalog!();
  }

  @override
  Future<dynamic> setVoice(Map<String, String> voice) async {
    calls.add('voice');
    selections.add(Map.of(voice));
    final accepted = onVoice == null ? 1 : await onVoice!(voice);
    if (accepted == 1) activeVoice = Map.of(voice);
    return accepted;
  }

  @override
  Future<dynamic> setSpeechRate(double value) async {
    calls.add('rate');
    rate = value;
    return 1;
  }

  @override
  Future<dynamic> setPitch(double value) async {
    calls.add('pitch');
    pitch = value;
    return 1;
  }

  @override
  Future<dynamic> setVolume(double volume) async => 1;
  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    calls.add('speak');
    utterances.add((
      text: text,
      name: activeVoice?['name'],
      locale: activeVoice?['locale'],
      rate: rate,
      pitch: pitch
    ));
    return 1;
  }

  @override
  Future<dynamic> stop() async {
    calls.add('stop');
    return onStop == null ? 1 : await onStop!();
  }
}
