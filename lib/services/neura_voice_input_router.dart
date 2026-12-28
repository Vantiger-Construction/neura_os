import 'dart:async';

import 'package:flutter/foundation.dart';

import 'neura_local_speech_input.dart';
import 'neura_on_device_asr_opt_in.dart';
import 'neura_on_device_speech_input.dart';
import 'neura_speech_input.dart';

/// Chooses the recognizer for each chat listening turn.
///
/// Both candidates are on-device. The Sherpa-ONNX streaming model is used
/// only when it reports available, which requires the person's explicit build
/// flag, runtime opt-in and verified local model directory; otherwise the
/// existing local SAPI recognizer is used exactly as before. There is no
/// cloud recognizer, model download or silent substitution: the choice is
/// visible through [activeEngine] and logged by the chat screen.
class NeuraVoiceInputRouter
    implements NeuraSpeechInput, NeuraSpeechLanguageSource {
  NeuraVoiceInputRouter({
    NeuraLocalSpeechInput? local,
    NeuraOnDeviceSpeechInput Function()? onDevice,
    bool Function()? optedIn,
  })  : _local = local ?? NeuraLocalSpeechInput.instance,
        _onDeviceFactory = onDevice ?? NeuraOnDeviceSpeechInput.new,
        _optedIn = optedIn ?? neuraOnDeviceAsrOptedIn;

  static final NeuraVoiceInputRouter instance = NeuraVoiceInputRouter();

  final NeuraLocalSpeechInput _local;
  final NeuraOnDeviceSpeechInput Function() _onDeviceFactory;
  final bool Function() _optedIn;
  NeuraOnDeviceSpeechInput? _onDevice;
  NeuraSpeechInput? _active;
  int _generation = 0;
  bool _starting = false;
  Future<String>? _stopping;

  final _transcripts = StreamController<String>.broadcast();
  final _finals = StreamController<String>.broadcast();
  final _statuses = StreamController<String>.broadcast();
  final List<StreamSubscription<String>> _subs = [];

  NeuraOnDeviceSpeechInput get _streaming => _onDevice ??= _onDeviceFactory();

  bool get _usingStreaming {
    final onDevice = _onDevice;
    return onDevice != null && identical(_active, onDevice);
  }

  /// Short, fixed name of the recognizer used for the current or last turn.
  String get activeEngine => _usingStreaming ? 'sherpa' : 'sapi';

  /// The on-device adapter returns the entire turn, including any text
  /// recovered during stop. SAPI's stop result may be only the last phrase.
  bool get stopReturnsWholeTurn => _usingStreaming;

  String? get lastFailure {
    if (_usingStreaming) return _onDevice?.lastFailure;
    return _local.lastFailure;
  }

  /// The language the active recognizer heard, when it knows.
  @override
  String? get heardLanguage {
    final active = _active;
    return active is NeuraSpeechLanguageSource
        ? (active as NeuraSpeechLanguageSource).heardLanguage
        : null;
  }

  void _forward(
    Stream<String> from,
    StreamController<String> to,
    NeuraSpeechInput source,
  ) {
    _subs.add(from.listen((text) {
      if (identical(_active, source)) to.add(text);
    }));
  }

  /// Makes [source] the active recognizer and forwards only its events.
  /// Subscriptions are renewed on every turn, in the caller's zone, rather
  /// than kept for the life of this singleton.
  void _follow(NeuraSpeechInput source) {
    // Not awaited: a cancel future from an earlier zone must not hold up the
    // new turn. The [identical] guard already drops stale events.
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _active = source;
    _forward(source.transcriptStream, _transcripts, source);
    _forward(source.finalPhraseStream, _finals, source);
    _forward(source.statusStream, _statuses, source);
  }

  @override
  Stream<String> get transcriptStream => _transcripts.stream;
  @override
  Stream<String> get finalPhraseStream => _finals.stream;
  @override
  Stream<String> get statusStream => _statuses.stream;
  @override
  bool get isListening => _active?.isListening ?? false;

  Future<bool> _streamingAvailable() async =>
      _optedIn() && await _streaming.isAvailable();

  Future<bool> isAvailable() async =>
      await _streamingAvailable() || await _local.isAvailable();

  @override
  Future<bool> startRecording() async {
    if (_starting ||
        _stopping != null ||
        _local.shutdownUnconfirmed ||
        _onDevice?.blocksFallback == true) {
      return false;
    }
    final generation = ++_generation;
    _starting = true;
    try {
      return await _start(generation);
    } finally {
      _starting = false;
    }
  }

  Future<bool> _start(int generation) async {
    final active = _active;
    if (active != null && active.isListening) return true;
    if (await _streamingAvailable()) {
      if (generation != _generation) return false;
      _follow(_streaming);
      if (await _streaming.startRecording()) return true;
    }
    if (generation != _generation || _onDevice?.blocksFallback == true) {
      return false;
    }
    _follow(_local);
    return _local.startRecording();
  }

  @override
  Future<String> stopRecording() {
    ++_generation;
    final existing = _stopping;
    if (existing != null) return existing;
    final stopping = (_active ?? _local)
        .stopRecording()
        .whenComplete(() => _stopping = null);
    _stopping = stopping;
    return stopping;
  }

  /// Stops both recognizers; used by data wipe and profile boundaries.
  Future<void> shutdownForDataWipe() async {
    ++_generation;
    final onDevice = _onDevice;
    if (onDevice != null) await onDevice.shutdownForDataWipe();
    await _local.shutdownForDataWipe();
  }

  /// Stops only the streaming recognizer, if it was ever created. The SAPI
  /// recognizer keeps its own, separately reported shutdown step.
  Future<void> shutdownOnDeviceForDataWipe() async {
    ++_generation;
    final onDevice = _onDevice;
    if (onDevice != null) await onDevice.shutdownForDataWipe();
  }

  @visibleForTesting
  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _onDevice?.dispose();
    await _transcripts.close();
    await _finals.close();
    await _statuses.close();
  }
}
