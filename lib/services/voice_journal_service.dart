import 'dart:async';
import '../companion_tools/companion_privacy.dart';
import '../profiles/local_profile_service.dart';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../core/neura_offline_only.dart';
import '../modules/core/app_log.dart';
import '../reliability/safe_boot.dart';
import 'neura_companion_presence.dart';
import 'neura_speech_engine.dart';
import 'neura_speech_input.dart';
import 'neura_speech_to_text_service.dart';
import 'neura_voice_input_router.dart';

/// Local speech-to-text used by Voice Journal.
///
/// Windows is routed through Neura's native WinRT recognizer because the
/// speech_to_text plugin is not the supported desktop path in this app.
/// Other supported platforms continue to use speech_to_text. Transcript text
/// stays on the local transcript stream and is never copied into presence.
class VoiceJournalService {
  VoiceJournalService({NeuraSpeechInput? localInput})
      : _local = localInput ??
            (NeuraOfflineOnly.enforced &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.windows
                ? NeuraVoiceInputRouter.instance
                : null) {
    _owners.add(this);
    SafeBoot.instance.safeMode.addListener(_onSafeModeChanged);
    CompanionPrivacy.active.addListener(_onSafeModeChanged);
  }

  static final Set<VoiceJournalService> _owners = {};
  Future<bool>? _startInFlight;
  static Future<void> shutdownAllForProfiles() async {
    for (final owner in _owners.toList()) {
      final owned = owner.isListening || owner._startInFlight != null;
      owner._startGeneration++;
      await owner._startInFlight;
      if (owner._local != null) {
        if (owned) await owner._local!.stopRecording();
      } else if (owner._usesNativeWindows) {
        await owner._native.shutdownForProfiles();
      } else if (owned) {
        await owner._stt.cancel().timeout(const Duration(seconds: 3));
      }
      owner._pluginListening = false;
      owner._current = '';
      owner._lastPluginFinalAtUtc = null;
      owner._markRecordingStopped();
    }
  }

  /// The on-device recognizer used when Neura never goes online. It hears
  /// one utterance at a time.
  final NeuraSpeechInput? _local;
  StreamSubscription<String>? _localFinals;

  /// Shown after each take from the on-device recognizer.
  static const takeFinished = 'Got that. Tap the microphone to add more.';

  final stt.SpeechToText _stt = stt.SpeechToText();
  final StreamController<String> _pluginTranscriptStream =
      StreamController<String>.broadcast();
  final StreamController<String> _pluginStatusStream =
      StreamController<String>.broadcast();
  final StreamController<NeuraSpeechSegment> _pluginSegmentStream =
      StreamController<NeuraSpeechSegment>.broadcast();
  final ValueNotifier<bool> _recording = ValueNotifier(false);
  StreamController<String>? _nativeStatusStream;
  StreamSubscription<String>? _nativeStatusSubscription;

  bool get _usesNativeWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  NeuraSpeechToTextService get _native => NeuraSpeechToTextService.instance;

  String _current = '';
  bool _pluginListening = false;
  bool _disposed = false;
  int _startGeneration = 0;
  NeuraPresenceLease? _presenceLease;
  DateTime? _lastPluginFinalAtUtc;

  Stream<String> get transcriptStream =>
      _local?.transcriptStream ??
      (_usesNativeWindows
          ? _native.transcriptStream
          : _pluginTranscriptStream.stream);
  Stream<String> get statusStream => _local != null || _usesNativeWindows
      ? _nativeStatusController().stream
      : _pluginStatusStream.stream;
  Stream<NeuraSpeechSegment> get segmentStream =>
      _usesNativeWindows ? _native.segmentStream : _pluginSegmentStream.stream;

  ValueListenable<bool> get recording => _recording;

  bool get isListening =>
      _local?.isListening ??
      (_usesNativeWindows ? _native.isListening : _pluginListening);

  bool get listeningAllowed =>
      !SafeBoot.instance.safeMode.value &&
      !CompanionPrivacy.active.value &&
      !LocalProfileService.instance.enabled;

  StreamController<String> _nativeStatusController() {
    final existing = _nativeStatusStream;
    if (existing != null) return existing;

    late final StreamController<String> controller;
    controller = StreamController<String>.broadcast(
      onListen: () {
        _localFinals ??= _local?.finalPhraseStream.listen((_) async {
          if (!_recording.value) return;
          await _local!.stopRecording();
          _markRecordingStopped();
          if (!_disposed) controller.add(takeFinished);
        });
        _nativeStatusSubscription ??=
            (_local?.statusStream ?? _native.statusStream).listen(
          (status) {
            if (!isListening) _markRecordingStopped();
            controller.add(status);
          },
          onError: controller.addError,
          onDone: () {
            unawaited(controller.close());
          },
        );
      },
      onCancel: () async {
        if (controller.hasListener) return;
        await _nativeStatusSubscription?.cancel();
        _nativeStatusSubscription = null;
      },
    );
    _nativeStatusStream = controller;
    return controller;
  }

  Future<bool> startRecording() {
    final existing = _startInFlight;
    if (existing != null) return existing;
    late final Future<bool> operation;
    operation = _startRecording().whenComplete(() {
      if (identical(_startInFlight, operation)) _startInFlight = null;
    });
    _startInFlight = operation;
    return operation;
  }

  Future<bool> _startRecording() async {
    if (_disposed || !listeningAllowed) return false;
    final generation = ++_startGeneration;

    final local = _local;
    if (local != null) {
      final started = await local.startRecording();
      if (!started ||
          !_canCompleteStart(generation) ||
          !_markRecordingStarted()) {
        if (started) await local.stopRecording();
        _markRecordingStopped();
        return false;
      }
      return true;
    }

    if (_usesNativeWindows) {
      final started = await _native.startRecording();
      if (!started || !_canCompleteStart(generation)) {
        if (started) await _native.stopRecording();
        _markRecordingStopped();
        return false;
      }
      if (!_markRecordingStarted()) {
        await _native.stopRecording();
        return false;
      }
      return true;
    }
    if (_pluginListening) return _markRecordingStarted();

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      final permission = await Permission.microphone.request();
      if (!_canCompleteStart(generation)) return false;
      if (!permission.isGranted) {
        _pluginStatusStream.add(
          permission.isPermanentlyDenied
              ? 'Microphone access is disabled. Enable it in system settings.'
              : 'Microphone permission is required for voice journaling.',
        );
        return false;
      }
    }

    try {
      final available = await _stt.initialize(
        onError: (error) {
          _pluginListening = false;
          _markRecordingStopped();
          _pluginStatusStream.add(
            'Speech-to-text error: ${error.errorMsg}',
          );
        },
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            _pluginListening = false;
            _markRecordingStopped();
          }
        },
      );
      if (!_canCompleteStart(generation)) return false;
      if (!available) {
        _pluginStatusStream.add(
          'Speech-to-text is not available on this device.',
        );
        return false;
      }

      _current = '';
      _lastPluginFinalAtUtc = null;
      _pluginListening = true;
      await _stt.listen(
        onResult: (result) {
          if (_disposed || !listeningAllowed || !_pluginListening) return;
          _current = result.recognizedWords;
          _pluginTranscriptStream.add(_current);
          final observedAtUtc = DateTime.now().toUtc();
          final pauseBefore =
              result.finalResult && _lastPluginFinalAtUtc != null
                  ? observedAtUtc.difference(_lastPluginFinalAtUtc!)
                  : Duration.zero;
          final confidence = result.confidence >= 0 && result.confidence <= 1
              ? result.confidence
              : null;
          _pluginSegmentStream.add(
            NeuraSpeechSegment(
              engineId: 'platform_speech_to_text',
              text: _current,
              isFinal: result.finalResult,
              confidence: confidence,
              pauseBefore: pauseBefore,
              observedAtUtc: observedAtUtc,
            ),
          );
          if (result.finalResult) _lastPluginFinalAtUtc = observedAtUtc;
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
        ),
      );
      if (!_canCompleteStart(generation)) {
        _pluginListening = false;
        await _stt.cancel();
        _markRecordingStopped();
        return false;
      }
      if (!_pluginListening || !_markRecordingStarted()) {
        _pluginListening = false;
        await _stt.cancel();
        _markRecordingStopped();
        return false;
      }
      return true;
    } catch (error, stack) {
      _pluginListening = false;
      _markRecordingStopped();
      await AppLog.instance.caught('voice_journal_start_failed', error, stack);
      if (!_disposed) {
        _pluginStatusStream.add(
          'Speech-to-text could not start on this device.',
        );
      }
      return false;
    }
  }

  bool _canCompleteStart(int generation) =>
      !_disposed && listeningAllowed && generation == _startGeneration;

  bool _markRecordingStarted() {
    if (_disposed || !listeningAllowed) return false;
    _presenceLease ??= NeuraCompanionPresence.instance.acquireListening();
    if (_presenceLease == null) return false;
    if (!_recording.value) _recording.value = true;
    return true;
  }

  void _markRecordingStopped() {
    _presenceLease?.release();
    _presenceLease = null;
    if (_recording.value) _recording.value = false;
  }

  Future<String> stopRecording() async {
    // A revoked journal may still be awaiting permission or native startup.
    ++_startGeneration;
    final local = _local;
    if (local != null) {
      try {
        return await local.stopRecording();
      } finally {
        _markRecordingStopped();
      }
    }
    if (_usesNativeWindows) {
      try {
        return await _native.stopRecording();
      } finally {
        _markRecordingStopped();
      }
    }
    if (!_pluginListening) {
      _markRecordingStopped();
      return _current;
    }

    _pluginListening = false;
    _markRecordingStopped();
    try {
      await _stt.stop();
    } catch (error, stack) {
      await AppLog.instance.caught('voice_journal_stop_failed', error, stack);
    }
    return _current;
  }

  void _onSafeModeChanged() {
    if (!listeningAllowed) {
      _startGeneration++;
      _markRecordingStopped();
      if (isListening) unawaited(stopRecording());
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _startGeneration++;
    SafeBoot.instance.safeMode.removeListener(_onSafeModeChanged);
    CompanionPrivacy.active.removeListener(_onSafeModeChanged);
    _markRecordingStopped();

    if (_local != null) {
      if (_local!.isListening) await _local!.stopRecording();
    } else if (_usesNativeWindows) {
      await _native.stopRecording();
    } else {
      _pluginListening = false;
      await _stt.cancel();
    }
    await _localFinals?.cancel();
    await _nativeStatusSubscription?.cancel();
    await _pluginTranscriptStream.close();
    await _pluginStatusStream.close();
    await _pluginSegmentStream.close();
    await _nativeStatusStream?.close();
    _owners.remove(this);
  }
}
