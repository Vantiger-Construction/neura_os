import '../companion_tools/companion_privacy.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../avatar/motion/neura_body_cues.dart';
import '../integrations/tts/neura_flutter_tts_viseme_bridge.dart';
import '../integrations/tts/neura_windows_tts.dart';
import '../avatar/motion/neura_motion.dart';
import 'neura_audio_focus.dart';
import 'neura_companion_presence.dart';
import 'neura_language.dart';
import 'neura_spoken_text.dart';
import 'neura_voice_tone.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_prefs_cache.dart';

/// One installed voice, as surfaced by the platform speech adapter.
class NeuraVoiceOption {
  final String name;
  final String locale;
  final String gender;

  const NeuraVoiceOption({
    required this.name,
    required this.locale,
    required this.gender,
  });

  /// Names may be shared by voices with different English variants.
  String get id => '$accentKey:$name';
  String get accentKey => locale.replaceAll('_', '-').toLowerCase();

  String get accentLabel => switch (accentKey) {
        'en-us' => 'American English',
        'en-gb' => 'British English',
        'en-au' => 'Australian English',
        'en-ca' => 'Canadian English',
        'en-in' => 'Indian English',
        'en-ie' => 'Irish English',
        'en-nz' => 'New Zealand English',
        'en-za' => 'South African English',
        'en-sg' => 'Singaporean English',
        'en' => 'English',
        _ => 'English ($locale)',
      };
}

enum NeuraReplySpeechMode { off, afterComplete, streamed }

extension NeuraReplySpeechModeLabel on NeuraReplySpeechMode {
  String get label => switch (this) {
        NeuraReplySpeechMode.off => 'Off',
        NeuraReplySpeechMode.afterComplete => 'After reply',
        NeuraReplySpeechMode.streamed => 'As it arrives',
      };

  String get description => switch (this) {
        NeuraReplySpeechMode.off => 'Never speak chat replies automatically.',
        NeuraReplySpeechMode.afterComplete =>
          'Wait for the complete reply, then speak it.',
        NeuraReplySpeechMode.streamed =>
          'Start speaking completed phrases while the reply streams.',
      };
}

/// Speaks Neura's chat replies aloud. Wires the existing
/// [NeuraFlutterTtsVisemeBridge] so avatar mouth/viseme events fire on the
/// Neura event bus alongside actual speech.
class NeuraTtsService with WidgetsBindingObserver {
  NeuraTtsService._()
      : _nativeCommandTimeout = const Duration(seconds: 10),
        _speechTimeout = const Duration(minutes: 2) {
    SafeBoot.instance.safeMode.addListener(_onSafeModeChanged);
    CompanionPrivacy.active.addListener(_onSafeModeChanged);
  }

  @visibleForTesting
  NeuraTtsService.forTesting(
    FlutterTts tts, {
    Duration nativeCommandTimeout = const Duration(seconds: 10),
    Duration speechTimeout = const Duration(minutes: 2),
  })  : _tts = tts,
        _nativeCommandTimeout = nativeCommandTimeout,
        _speechTimeout = speechTimeout {
    SafeBoot.instance.safeMode.addListener(_onSafeModeChanged);
    CompanionPrivacy.active.addListener(_onSafeModeChanged);
  }

  static final NeuraTtsService instance = NeuraTtsService._();

  static const _kVoiceNameKey = 'neura.tts.voice_name';
  static const _kVoiceLocaleKey = 'neura.tts.voice_locale';
  static const _kSpeechRateKey = 'neura.tts.speech_rate';
  static const _kPitchKey = 'neura.tts.pitch';
  static const _kVolumeKey = 'neura.tts.volume';
  static const _kReplySpeechModeKey = 'neura.tts.reply_speech_mode.v1';
  static const _kLegacySpeakRepliesKey = 'neura.tts.speak_replies';
  static const _kReplySoundOnStartupKey = 'neura.tts.sound_on_startup.v1';
  static const _kMatchMoodKey = 'neura.tts.match_mood.v1';
  static const _kVoiceForLanguagePrefix = 'neura.tts.voice_for.v1.';

  FlutterTts? _tts;
  final Duration _nativeCommandTimeout;
  final Duration _speechTimeout;
  Future<bool>? _initialization;
  bool _initialized = false;
  bool enabled = true;
  String? _selectedVoiceName;
  String? _selectedVoiceLocale;
  Future<void>? _nativeTail;
  _TtsPlayback? _playing;
  bool _acceptCallbacks = false;
  bool _nativeUncertain = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _observingLifecycle = false;
  Future<void>? _disposal;
  int _speechGeneration = 0;
  int _cancelGeneration = 0;
  double _speechRate = 0.5;
  double _pitch = 1.05;
  double _volume = 1.0;
  NeuraVoiceTone _tone = NeuraVoiceTone.neutral;
  // The language upcoming replies are in (null: the chosen default voice),
  // and the language of the voice the engine currently has.
  NeuraLanguage? _replyLanguage;
  NeuraLanguage? _voiceLanguage;

  /// Set when a reply was not spoken because no local voice for its language
  /// is installed. The chat shows this once; it never falls back to reading
  /// one language with another language's voice.
  final ValueNotifier<NeuraLanguage?> missingVoice =
      ValueNotifier<NeuraLanguage?>(null);
  // What the engine was last told, so an unchanged tone costs no native call.
  double? _appliedRate;
  double? _appliedPitch;
  NeuraReplySpeechMode _replySpeechMode = NeuraReplySpeechMode.off;

  bool get playbackAllowed =>
      !_disposed &&
      _foreground &&
      !SafeBoot.instance.safeMode.value &&
      !CompanionPrivacy.active.value;

  void _observeLifecycle() {
    if (_observingLifecycle) return;
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _observingLifecycle = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) unawaited(stop().catchError((_) {}));
  }

  bool get _engineUsable => playbackAllowed && !_nativeUncertain;

  /// The currently active voice's display name, or null before initialization
  /// or when no voice has been explicitly selected.
  String? get selectedVoiceName => _selectedVoiceName;
  String? get selectedVoiceLocale => _selectedVoiceLocale;
  double get speechRate => _speechRate;
  double get pitch => _pitch;
  double get volume => _volume;

  /// Reply sound is restored on normal launch unless the user opts out.
  /// This controls output preferences only, independently of microphone consent.
  bool get replySoundOnStartup =>
      NeuraPrefsCache.prefsOrNull?.getBool(_kReplySoundOnStartupKey) ?? true;

  Future<void> setReplySoundOnStartup(bool value) async {
    final saved = await NeuraPrefsCache.prefs.setBool(
      _kReplySoundOnStartupKey,
      value,
    );
    if (!saved) throw StateError('Startup sound preference was not saved.');
  }

  /// Restore audible replies without initializing native audio during boot.
  /// The separate startup-listening opt-in is never read or changed here.
  Future<void> prepareReplySoundForStartup() async {
    if (!replySoundOnStartup ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      return;
    }
    if (replySpeechMode == NeuraReplySpeechMode.off) {
      await setReplySpeechMode(NeuraReplySpeechMode.afterComplete);
    }
    final prefs = NeuraPrefsCache.prefs;
    final savedVolume = prefs.getDouble(_kVolumeKey) ?? 1.0;
    _volume = savedVolume.isFinite && savedVolume > 0
        ? savedVolume.clamp(0.0, 1.0)
        : 0.7;
    if (_volume != savedVolume) {
      await prefs.setDouble(_kVolumeKey, _volume);
    }
  }

  /// The explicit automatic speech policy for chat replies. Reading this
  /// value never forces the native TTS engine to initialize.
  NeuraReplySpeechMode get replySpeechMode {
    final prefs = NeuraPrefsCache.prefsOrNull;
    final saved = prefs?.getString(_kReplySpeechModeKey);
    if (saved != null) {
      return NeuraReplySpeechMode.values.firstWhere(
        (mode) => mode.name == saved,
        orElse: () => NeuraReplySpeechMode.off,
      );
    }

    // Preserve existing opt-ins from the former boolean setting. A missing or
    // false legacy value remains off, which is the privacy-safe default.
    if (prefs?.getBool(_kLegacySpeakRepliesKey) == true) {
      return NeuraReplySpeechMode.streamed;
    }
    return _replySpeechMode;
  }

  /// Whether her voice leans with the feeling of the user's latest message.
  /// On by default; only rate and pitch change, within about 12%.
  bool get matchMood =>
      NeuraPrefsCache.prefsOrNull?.getBool(_kMatchMoodKey) ?? true;

  Future<void> setMatchMood(bool value) async {
    try {
      await NeuraPrefsCache.prefs.setBool(_kMatchMoodKey, value);
    } catch (_) {
      // Unsaved: the default applies next launch.
    }
    if (!value) _tone = NeuraVoiceTone.neutral;
  }

  /// The tone for upcoming replies, from the on-device read of the user's
  /// latest message. It applies from the next utterance onward.
  void setReplyTone(NeuraVoiceTone tone) {
    _tone = matchMood ? tone : NeuraVoiceTone.neutral;
  }

  NeuraVoiceTone get replyTone => _tone;

  /// The language of upcoming replies. English, or null, uses the chosen
  /// default voice; another language switches to an installed local voice
  /// for it before the next utterance, and back again afterwards.
  void setReplyLanguage(NeuraLanguage? language) {
    _replyLanguage = language == NeuraLanguage.en ? null : language;
  }

  NeuraLanguage? get replyLanguage => _replyLanguage;

  /// Installed voices for [language], local voices only on Android.
  Future<List<NeuraVoiceOption>> voicesFor(NeuraLanguage language) async {
    if (!await _ensureInit() || !playbackAllowed) return const [];
    try {
      return _localVoicesFor(language, await _tts!.getVoices as List<dynamic>)
          .map(
            (voice) => NeuraVoiceOption(
              name: voice['name'].toString(),
              locale: voice['locale'].toString(),
              gender: voice['gender']?.toString() ?? 'unknown',
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// The voice to use for replies in [language]; English uses [setVoice].
  Future<void> setVoiceForLanguage(
    NeuraLanguage language,
    NeuraVoiceOption voice,
  ) async {
    if (language == NeuraLanguage.en) return setVoice(voice);
    try {
      await NeuraPrefsCache.prefs
          .setString('$_kVoiceForLanguagePrefix${language.code}', voice.name);
    } catch (_) {
      // The automatic choice still applies.
    }
    if (_voiceLanguage == language) _voiceLanguage = null;
  }

  static bool _localeIs(Object? locale, NeuraLanguage language) {
    final value = locale?.toString().toLowerCase() ?? '';
    return value == language.code ||
        value.startsWith('${language.code}-') ||
        value.startsWith('${language.code}_');
  }

  // Windows lists only Microsoft desktop voices. Elsewhere, a voice must not
  // need the network and must be installed, as for the startup voice.
  List<Map<dynamic, dynamic>> _localVoicesFor(
    NeuraLanguage language,
    List<dynamic> voices,
  ) {
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    return voices
        .whereType<Map<dynamic, dynamic>>()
        .where((voice) => _localeIs(voice['locale'], language))
        .where((voice) =>
            windows ||
            (voice['network_required']?.toString() != '1' &&
                !(voice['features']?.toString().contains('notInstalled') ??
                    false)))
        .toList();
  }

  /// Puts a voice for the reply language on the engine. False means there is
  /// no local voice for it, and the utterance is skipped.
  Future<bool> _applyLanguage(int? cancellation) async {
    final tts = _tts;
    if (tts == null) return true;
    final wanted = _replyLanguage;
    if (wanted == _voiceLanguage) return true;
    if (wanted == null) {
      await _applySavedOrDefaultVoice(cancellation);
      _voiceLanguage = null;
      return true;
    }
    final voices =
        _localVoicesFor(wanted, await tts.getVoices as List<dynamic>);
    if (voices.isEmpty) {
      missingVoice.value = wanted;
      return false;
    }
    final saved = NeuraPrefsCache.prefsOrNull
        ?.getString('$_kVoiceForLanguagePrefix${wanted.code}');
    bool female(Map<dynamic, dynamic> voice) =>
        voice['gender']?.toString().toLowerCase() == 'female';
    bool natural(Map<dynamic, dynamic> voice) =>
        voice['name']?.toString().toLowerCase().contains('natural') ?? false;
    final ranked = [
      ...voices.where((voice) => voice['name'] == saved),
      ...voices.where((voice) => female(voice) && natural(voice)),
      ...voices.where(female),
      ...voices,
    ];
    if (!_configurationAllowed(cancellation)) return false;
    final voice = ranked.first;
    final result = await tts.setVoice({
      'name': voice['name'].toString(),
      'locale': voice['locale'].toString(),
    });
    if (result == 0) {
      missingVoice.value = wanted;
      return false;
    }
    _voiceLanguage = wanted;
    return true;
  }

  /// A tone chosen by a feature itself (a bedtime story), regardless of
  /// [matchMood]. The next user message's mood read replaces it.
  void useTone(NeuraVoiceTone tone) => _tone = tone;

  /// Tells the engine the user's rate and pitch leaned by the current tone.
  Future<void> _applyTone() async {
    final tts = _tts;
    if (tts == null) return;
    final rate = (_speechRate * _tone.rate).clamp(0.2, 0.8);
    final pitch = (_pitch * _tone.pitch).clamp(0.5, 2.0);
    if (rate != _appliedRate) {
      await tts.setSpeechRate(rate);
      _appliedRate = rate;
    }
    if (pitch != _appliedPitch) {
      await tts.setPitch(pitch);
      _appliedPitch = pitch;
    }
  }

  /// Compatibility surface for existing callers. New UI should use
  /// [replySpeechMode] and [setReplySpeechMode].
  bool get speakRepliesEnabled => replySpeechMode != NeuraReplySpeechMode.off;

  Future<void> setReplySpeechMode(NeuraReplySpeechMode mode) async {
    _replySpeechMode = mode;
    try {
      final prefs = NeuraPrefsCache.prefs;
      await prefs.setString(_kReplySpeechModeKey, mode.name);
      await prefs.setBool(
        _kLegacySpeakRepliesKey,
        mode != NeuraReplySpeechMode.off,
      );
    } catch (_) {
      // The in-memory value above still applies for this session.
    }
  }

  Future<void> setSpeakRepliesEnabled(bool value) => setReplySpeechMode(
        value ? NeuraReplySpeechMode.streamed : NeuraReplySpeechMode.off,
      );

  /// Forces the native TTS engine to initialize without speaking anything.
  Future<void> warmUp() async {
    await _ensureInit();
  }

  /// Startup speech must not select an Android network voice implicitly.
  /// Windows already restricts its owned SAPI catalog to Microsoft desktop
  /// voices. Unsupported/missing local voices leave voice startup unavailable.
  Future<void> prepareLocalStartupVoice() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.windows &&
            defaultTargetPlatform != TargetPlatform.android)) {
      throw UnsupportedError('Local startup voice is unavailable.');
    }
    if (!await _ensureInit() || !playbackAllowed) {
      throw StateError('Local startup voice is unavailable.');
    }
    if (defaultTargetPlatform == TargetPlatform.windows) return;
    final voices = await _tts!.getVoices as List<dynamic>;
    final local = voices.whereType<Map>().where(
          (voice) =>
              voice['network_required']?.toString() == '0' &&
              !(voice['features']?.toString().contains('notInstalled') ??
                  false),
        );
    if (local.isEmpty) throw StateError('No installed on-device voice.');
    final selected = local.firstWhere(
      (v) =>
          v['name'] == _selectedVoiceName &&
          v['locale'] == _selectedVoiceLocale,
      orElse: () => local.firstWhere(
        (v) => v['locale']?.toString().toLowerCase().startsWith('en') ?? false,
        orElse: () => local.first,
      ),
    );
    if (!playbackAllowed) return;
    final result = await _tts!.setVoice({
      'name': selected['name'].toString(),
      'locale': selected['locale'].toString(),
    });
    if (result == 0) {
      throw StateError('Local startup voice could not be selected.');
    }
    _selectedVoiceName = selected['name'].toString();
    _selectedVoiceLocale = selected['locale'].toString();
    // The engine now has the default voice, not a reply-language one.
    _voiceLanguage = null;
  }

  Future<bool> _ensureInit() {
    if (!_engineUsable) return Future<bool>.value(false);
    // Reading voice preferences and Safe Mode no-ops must stay usable before
    // any UI binding or native speech engine exists.
    _observeLifecycle();
    if (!_engineUsable) return Future<bool>.value(false);
    if (_initialized) return Future<bool>.value(true);

    final existing = _initialization;
    if (existing != null) return existing;

    late final Future<bool> operation;
    operation = _initialize().timeout(
      _nativeCommandTimeout,
      onTimeout: () {
        _nativeUncertain = true;
        throw TimeoutException('Local speech initialization timed out.');
      },
    ).whenComplete(() {
      if (identical(_initialization, operation)) {
        _initialization = null;
      }
    });
    _initialization = operation;
    return operation;
  }

  Future<bool> _initialize() async {
    final generation = _cancelGeneration;
    bool current() => _engineUsable && generation == _cancelGeneration;
    if (!current()) return false;

    final tts = _tts ??=
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows
            ? NeuraWindowsTts()
            : FlutterTts());
    await NeuraFlutterTtsVisemeBridge.attach(
      tts,
      onCompletion: _completeSpeak,
      onCancel: () => _completeSpeak(completed: false),
      onError: (_) => _completeSpeak(error: StateError('Local speech failed.')),
      playbackAllowed: () => _acceptCallbacks && _engineUsable,
    );

    if (!current()) return false;

    // Keep native awaitSpeakCompletion disabled (issue #32 / PR #41).
    // Windows uses Neura's owned SAPI channel instead of the plugin's synthesis
    // coroutine. Other platforms retain the Dart callback completion bridge.
    // Physical Windows crash acceptance remains unverified.
    // See docs/WINDOWS_TTS_RELIABILITY.md.
    final prefs = NeuraPrefsCache.prefsOrNull;
    _speechRate = (prefs?.getDouble(_kSpeechRateKey) ?? 0.5).clamp(0.25, 0.75);
    _pitch = (prefs?.getDouble(_kPitchKey) ?? 1.05).clamp(0.5, 2.0);
    _volume = (prefs?.getDouble(_kVolumeKey) ?? 1.0).clamp(0.0, 1.0);
    await tts.setSpeechRate(_speechRate);
    _appliedRate = _speechRate;
    if (!current()) return false;
    await tts.setPitch(_pitch);
    _appliedPitch = _pitch;
    if (!current()) return false;
    await tts.setVolume(_volume);
    if (!current()) return false;
    await _applySavedOrDefaultVoice(generation);
    if (!current()) return false;

    _initialized = true;
    return true;
  }

  void _completeSpeak({Object? error, bool completed = true}) {
    if (_acceptCallbacks) {
      _finish(_playing, error: error, completed: completed);
    }
  }

  void _finish(
    _TtsPlayback? playback, {
    Object? error,
    StackTrace? stack,
    bool completed = false,
  }) {
    if (playback == null || playback.done.isCompleted) return;
    if (error == null && playback.requireCompletion && !completed) {
      error = StateError('Local startup greeting did not complete.');
    }
    playback.deadline?.cancel();
    playback.focus?.release();
    playback.presence?.release();
    if (identical(_playing, playback)) {
      NeuraSpeechBeats.instance.end();
      NeuraMotion.instance.endSpeech();
      _playing = null;
      _acceptCallbacks = false;
      NeuraFlutterTtsVisemeBridge.reset(_tts);
    }
    if (error == null) {
      playback.done.complete();
    } else {
      playback.done.completeError(error, stack ?? StackTrace.current);
    }
  }

  // Serialize only native command dispatch/acknowledgement, not the whole
  // utterance. A replacement can stop playback while its Dart caller waits.
  Future<void> _queueNative(Future<void> Function() action) {
    // Create an idle tail in the caller's zone. A constructor-created future
    // can retain an unrelated scheduler, including a previous widget clock.
    final next = (_nativeTail ?? Future<void>.value()).then((_) async {
      if (_nativeUncertain) {
        throw StateError('Local speech requires an application restart.');
      }
      await action().timeout(
        _nativeCommandTimeout,
        onTimeout: () {
          // A Dart timeout cannot cancel a native operation. Quarantine this
          // engine so a late acknowledgement cannot overlap a new utterance.
          _nativeUncertain = true;
          final error = TimeoutException('Local speech command timed out.');
          _finish(_playing, error: error);
          throw error;
        },
      );
    });
    late final Future<void> tail;
    tail = next
        .then<void>((_) {}, onError: (Object _, StackTrace __) {})
        .whenComplete(() {
      if (identical(_nativeTail, tail)) _nativeTail = null;
    });
    _nativeTail = tail;
    return next;
  }

  Future<void> _stopPlayback({Object? error}) async {
    final playback = _playing;
    playback?.deadline?.cancel();
    _acceptCallbacks = false;
    NeuraFlutterTtsVisemeBridge.reset(_tts);
    Object? failure = error;
    try {
      final result = await _tts?.stop();
      if (result == 0) throw StateError('Local speech stop was rejected.');
    } catch (stopError) {
      _nativeUncertain = true;
      failure = stopError;
      rethrow;
    } finally {
      // Native stop callbacks are untagged. Ignore them during this barrier;
      // resolve only the captured utterance after the acknowledgement.
      _finish(playback, error: failure);
    }
  }

  /// Installed English voices for the picker. Android must explicitly report
  /// a voice as local and installed; never offer a network/download voice.
  Future<List<NeuraVoiceOption>> availableVoices() async {
    if (!await _ensureInit()) return const [];
    if (!playbackAllowed) return const [];

    final cancellation = _cancelGeneration;
    try {
      final voices = await _tts!.getVoices as List<dynamic>;
      if (!_configurationAllowed(cancellation)) return const [];
      final options = <String, NeuraVoiceOption>{};
      for (final voice in voices.whereType<Map>()) {
        final name = voice['name']?.toString().trim() ?? '';
        final locale = voice['locale']?.toString().trim() ?? '';
        if (name.isEmpty ||
            locale.replaceAll('_', '-').split('-').first.toLowerCase() !=
                'en') {
          continue;
        }
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          final network = voice['network_required'];
          final local = network == '0' || network == 0 || network == false;
          final missing = voice['features']?.toString().toLowerCase().contains(
                    'notinstalled',
                  ) ??
              false;
          if (!local || missing) continue;
        }
        final option = NeuraVoiceOption(
          name: name,
          locale: locale,
          gender: voice['gender']?.toString() ?? 'unknown',
        );
        options.putIfAbsent(option.id, () => option);
      }
      return options.values.toList()
        ..sort((a, b) {
          final accent = a.accentLabel.compareTo(b.accentLabel);
          return accent != 0 ? accent : a.name.compareTo(b.name);
        });
    } catch (_) {
      return const [];
    }
  }

  /// Persists and immediately applies the chosen voice.
  Future<void> setVoice(NeuraVoiceOption voice) async {
    if (!await _ensureInit()) return;
    if (!playbackAllowed) return;

    final cancellation = _cancelGeneration;
    final result = await _tts!.setVoice({
      'name': voice.name,
      'locale': voice.locale,
    });
    if (result == 0 || !_configurationAllowed(cancellation)) return;
    _selectedVoiceName = voice.name;
    _selectedVoiceLocale = voice.locale;
    _voiceLanguage = null;
    try {
      final prefs = NeuraPrefsCache.prefs;
      await prefs.setString(_kVoiceNameKey, voice.name);
      await prefs.setString(_kVoiceLocaleKey, voice.locale);
    } catch (_) {
      // Selection still applies for this session even if persistence fails.
    }
  }

  Future<void> setSpeechRate(double value) async {
    _speechRate = value.clamp(0.25, 0.75);
    try {
      await NeuraPrefsCache.prefs.setDouble(_kSpeechRateKey, _speechRate);
    } catch (_) {}
    if (await _ensureInit()) {
      await _tts!.setSpeechRate(_speechRate);
      _appliedRate = _speechRate;
    }
  }

  Future<void> setPitch(double value) async {
    _pitch = value.clamp(0.5, 2.0);
    try {
      await NeuraPrefsCache.prefs.setDouble(_kPitchKey, _pitch);
    } catch (_) {}
    if (await _ensureInit()) {
      await _tts!.setPitch(_pitch);
      _appliedPitch = _pitch;
    }
  }

  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 1.0);
    try {
      await NeuraPrefsCache.prefs.setDouble(_kVolumeKey, _volume);
    } catch (_) {}
    if (await _ensureInit()) await _tts!.setVolume(_volume);
  }

  /// Speaks [sampleText] in [voice] without persisting it as the chosen voice.
  Future<void> previewVoice(NeuraVoiceOption voice, String sampleText) async {
    final generation = ++_speechGeneration;
    final cancellation = _cancelGeneration;
    bool current() =>
        generation == _speechGeneration && _configurationAllowed(cancellation);
    if (!await _ensureInit()) return;
    if (!current() || sampleText.trim().isEmpty) return;

    final result = await _tts!.setVoice({
      'name': voice.name,
      'locale': voice.locale,
    });
    if (result == 0) return;
    if (!current()) return;
    // A preview plays the saved settings exactly, without a mood lean, in
    // the voice being previewed rather than a reply-language voice.
    _tone = NeuraVoiceTone.neutral;
    final language = _replyLanguage;
    _replyLanguage = null;
    _voiceLanguage = null;
    try {
      await speak(sampleText);
    } finally {
      _replyLanguage = language;
    }
  }

  /// Re-applies the persisted/selected voice after a preview.
  Future<void> restoreSelectedVoice() async {
    if (!await _ensureInit()) return;
    await _applySavedOrDefaultVoice();
    _voiceLanguage = null;
  }

  bool _configurationAllowed(int? cancellation) =>
      _engineUsable &&
      (cancellation == null || cancellation == _cancelGeneration);

  Future<void> _applySavedOrDefaultVoice([int? cancellation]) async {
    final tts = _tts;
    if (!_configurationAllowed(cancellation) || tts == null) return;

    try {
      final prefs = NeuraPrefsCache.prefsOrNull;
      final savedName = prefs?.getString(_kVoiceNameKey);
      final savedLocale = prefs?.getString(_kVoiceLocaleKey);
      if (savedName != null && savedLocale != null) {
        if (!_configurationAllowed(cancellation)) return;
        final result = await tts.setVoice({
          'name': savedName,
          'locale': savedLocale,
        });
        if (result != 0) {
          _selectedVoiceName = savedName;
          _selectedVoiceLocale = savedLocale;
          return;
        }
      }
    } catch (_) {
      // Fall through to the default picker.
    }

    await _selectFemaleVoice(cancellation);
  }

  /// Picks the best available female English voice on this system.
  Future<void> _selectFemaleVoice(int? cancellation) async {
    final tts = _tts;
    if (!_configurationAllowed(cancellation) || tts == null) return;

    try {
      final voices = await tts.getVoices as List<dynamic>;
      final female = voices
          .cast<Map<dynamic, dynamic>>()
          .where(
            (voice) =>
                voice['gender']?.toString().toLowerCase() == 'female' &&
                (voice['locale']?.toString().toLowerCase().startsWith('en') ??
                    false),
          )
          .toList();
      if (female.isEmpty) return;

      final natural = female.firstWhere(
        (voice) =>
            voice['name']?.toString().toLowerCase().contains('natural') ??
            false,
        orElse: () => female.first,
      );
      if (!_configurationAllowed(cancellation)) return;
      final result = await tts.setVoice({
        'name': natural['name'].toString(),
        'locale': natural['locale'].toString(),
      });
      if (result != 0) {
        _selectedVoiceName = natural['name'].toString();
        _selectedVoiceLocale = natural['locale'].toString();
      }
    } catch (_) {
      // Fall back silently to the system default voice.
    }
  }

  /// Waits for completion, cancellation or a bounded failure in Dart.
  /// Startup speech requires the separate saved startup-voice opt-in.
  /// With [requireCompletion], skipped, rejected or cancelled speech fails
  /// instead of authorizing the startup microphone to open.
  Future<void> speak(String text, {bool requireCompletion = false}) {
    // Say words, not markdown or emoji; the displayed reply is unchanged.
    text = NeuraSpokenText.clean(text);
    if (!playbackAllowed || !enabled || text.trim().isEmpty) {
      if (requireCompletion) {
        return Future<void>.error(
          StateError('Local startup greeting is unavailable.'),
        );
      }
      return Future<void>.value();
    }
    if (_nativeUncertain) {
      return Future<void>.error(
        StateError('Local speech requires an application restart.'),
      );
    }

    final generation = ++_speechGeneration;
    final playback = _TtsPlayback(requireCompletion: requireCompletion);
    bool current() =>
        generation == _speechGeneration && _engineUsable && enabled;
    final dispatch = _queueNative(() async {
      if (!current() || !await _ensureInit() || !current()) {
        _finish(playback);
        return;
      }
      await _stopPlayback();
      if (!current()) {
        _finish(playback);
        return;
      }

      final presence = NeuraCompanionPresence.instance.acquireSpeaking();
      if (presence == null) {
        _finish(playback);
        return;
      }
      playback.presence = presence;
      playback.focus = NeuraAudioFocus.instance.acquireSpeech();
      if (!current()) {
        _finish(playback);
        return;
      }
      _playing = playback;
      _acceptCallbacks = true;
      playback.deadline = Timer(_speechTimeout, () {
        if (!identical(_playing, playback)) return;
        ++_speechGeneration;
        ++_cancelGeneration;
        _acceptCallbacks = false;
        NeuraFlutterTtsVisemeBridge.reset(_tts);
        final error = TimeoutException('Local speech completion timed out.');
        final cleanup = _queueNative(() async {
          await _stopPlayback(error: error);
          // Without a terminal callback, a later untagged event could be
          // mistaken for another utterance. Require a restart after timeout.
          _nativeUncertain = true;
        });
        unawaited(
          cleanup.catchError((Object failure, StackTrace stack) {
            _finish(playback, error: failure, stack: stack);
          }),
        );
      });
      await _applyTone();
      if (!current()) {
        _finish(playback);
        return;
      }
      if (!await _applyLanguage(null) || !current()) {
        _finish(playback);
        return;
      }
      // Body language follows her speech rhythm (punctuation only).
      NeuraSpeechBeats.instance.begin(text);
      final result = await _tts!.speak(text);
      if (result == 0) {
        NeuraSpeechBeats.instance.end();
        _finish(playback);
      }
    });
    unawaited(
      dispatch.catchError((Object error, StackTrace stack) {
        _finish(playback, error: error, stack: stack);
      }),
    );
    return playback.done.future;
  }

  /// Invalidates pending speech before waiting for the native stop barrier.
  /// A missing acknowledgement fails within the command deadline and prevents
  /// further speech; it cannot guarantee that a hung native player is silent.
  Future<void> stop() {
    NeuraSpeechBeats.instance.end();
    NeuraMotion.instance.endSpeech();
    ++_speechGeneration;
    ++_cancelGeneration;
    _acceptCallbacks = false;
    NeuraFlutterTtsVisemeBridge.reset(_tts);
    // A stop before first use must remain a no-op. In particular, do not
    // leave a native command tail owned by a disposed UI/test lifecycle when
    // there has never been a native speech engine to stop.
    if (_tts == null && _initialization == null && _playing == null) {
      return Future<void>.value();
    }
    return _queueNative(_stopPlayback);
  }

  /// The singleton normally lives for the process. Owners of an isolated
  /// service must revoke pending requests and detach its Safe Mode listener.
  Future<void> dispose() {
    if (_disposed) return _disposal ?? Future<void>.value();
    _disposed = true;
    if (_observingLifecycle) WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_onSafeModeChanged);
    CompanionPrivacy.active.removeListener(_onSafeModeChanged);
    return _disposal = stop();
  }

  void _onSafeModeChanged() {
    if (!playbackAllowed) {
      unawaited(stop().catchError((_) {}));
    }
  }
}

class _TtsPlayback {
  _TtsPlayback({required this.requireCompletion});
  final bool requireCompletion;
  final done = Completer<void>();
  Timer? deadline;
  NeuraAudioFocusLease? focus;
  NeuraPresenceLease? presence;
}
