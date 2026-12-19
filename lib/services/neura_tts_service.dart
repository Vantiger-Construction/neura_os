import 'dart:async';
import 'dart:io' show Platform;

import '../companion_tools/companion_privacy.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../avatar/motion/neura_body_cues.dart';
import '../integrations/tts/neura_flutter_tts_viseme_bridge.dart';
import '../integrations/tts/neura_windows_tts.dart';
import '../avatar/motion/neura_motion.dart';
import '../modules/core/app_log.dart';
import 'neura_audio_focus.dart';
import 'neura_companion_presence.dart';
import 'neura_kokoro_voice.dart';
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

  /// Names may be shared by voices with different regional variants.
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
        'es-es' => 'Spanish (Spain)',
        'es-mx' => 'Spanish (Mexico)',
        'es-us' => 'Spanish (United States)',
        'it-it' => 'Italian (Italy)',
        'de-de' => 'German (Germany)',
        'de-at' => 'German (Austria)',
        'de-ch' => 'German (Switzerland)',
        'fr-fr' => 'French (France)',
        'fr-ca' => 'French (Canada)',
        'fr-be' => 'French (Belgium)',
        'fr-ch' => 'French (Switzerland)',
        _ =>
          '${NeuraLanguage.fromCode(locale)?.englishName ?? 'Voice'} ($locale)',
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
    SafeBoot.instance.restartRequired.addListener(_onSafeModeChanged);
  }

  @visibleForTesting
  NeuraTtsService.forTesting(
    FlutterTts tts, {
    Duration nativeCommandTimeout = const Duration(seconds: 10),
    Duration speechTimeout = const Duration(minutes: 2),
    NeuraKokoroVoice? kokoro,
  })  : _tts = tts,
        _kokoro = kokoro ?? NeuraKokoroVoice.instance,
        _nativeCommandTimeout = nativeCommandTimeout,
        _speechTimeout = speechTimeout {
    SafeBoot.instance.safeMode.addListener(_onSafeModeChanged);
    CompanionPrivacy.active.addListener(_onSafeModeChanged);
    SafeBoot.instance.restartRequired.addListener(_onSafeModeChanged);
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
  // One atomic identity record per language; old keys are read, never overwritten.
  static const _kVoiceV2Prefix = 'neura.tts.voice_for.v2.';
  static const _kRateForLanguagePrefix = 'neura.tts.rate_for.v1.';
  static const _kKokoroKey = 'neura.tts.kokoro.v1';

  FlutterTts? _tts;
  NeuraKokoroVoice _kokoro = NeuraKokoroVoice.instance;
  // Only the active player can acknowledge a stop for this reply.
  _TtsPlayback? _kokoroPlayback;
  final Duration _nativeCommandTimeout;
  final Duration _speechTimeout;
  Future<bool>? _initialization;
  bool _initialized = false;
  bool enabled = true;
  String? _selectedVoiceName;
  String? _selectedVoiceLocale;
  final _selectedVoices = <NeuraLanguage, NeuraVoiceOption>{};
  Future<void>? _stopBarrier;
  Future<void>? _nativeTail;
  _TtsPlayback? _playing;
  bool _acceptCallbacks = false;
  bool _nativePlaybackNeedsStop = false;
  bool _nativeUncertain = false;
  final _stopUnconfirmed = ValueNotifier<bool>(false);
  ValueListenable<bool> get stopUnconfirmed => _stopUnconfirmed;
  bool get stopInFlight => _stopBarrier != null;

  // Sticky for this engine. A late callback or a second stop cannot prove
  // what happened to the original utterance.
  void _markStopUnconfirmed() {
    _nativeUncertain = true;
    _stopUnconfirmed.value = true;
  }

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
  // On by default: replies are spoken after they finish unless turned off.
  NeuraReplySpeechMode _replySpeechMode = NeuraReplySpeechMode.afterComplete;

  bool get playbackAllowed =>
      !_disposed &&
      _foreground &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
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

  /// Whether English replies use the installed Kokoro offline voice instead
  /// of the system voice. Off by default; set only from Voice settings.
  bool get kokoroSelected =>
      NeuraPrefsCache.prefsOrNull?.getBool(_kKokoroKey) ?? false;

  /// Extra time per character for the offline voice, on top of the fixed
  /// limit. Measured on a 4-core laptop CPU: 176 characters took 24 s to
  /// synthesize and 10 s to play, so a long reply outlasts any fixed limit.
  static const _kokoroTimePerCharacter = Duration(milliseconds: 300);

  /// Whether the current reply is spoken by the offline voice. It speaks only
  /// English; other languages keep the system voice.
  bool get _replyUsesKokoro =>
      kokoroSelected &&
      (_replyLanguage ?? NeuraLanguage.en) == NeuraLanguage.en;

  /// How long speaking [text] in the current reply may take before it counts
  /// as stuck, given the fixed [base] limit for the system voice.
  Duration speechLimit(String text, Duration base) =>
      _replyUsesKokoro ? _kokoroLimit(text, base) : base;

  static Duration _kokoroLimit(String text, Duration base) =>
      base + _kokoroTimePerCharacter * text.length;

  @visibleForTesting
  static int? debugProcessorCount;

  /// Whether the offline voice should wait until an on-device reply is fully
  /// written. On a 4-core laptop CPU the two compete: a 63-character sentence
  /// took 74 s to synthesize beside the model and 12 s alone.
  bool get waitsForOfflineReply =>
      !kIsWeb &&
      _replyUsesKokoro &&
      (debugProcessorCount ?? Platform.numberOfProcessors) <= 4;

  Future<void> setKokoroSelected(bool value) async {
    final prefs = NeuraPrefsCache.prefs;
    if (value) {
      await prefs.setBool(_kKokoroKey, true);
    } else {
      await prefs.remove(_kKokoroKey);
      if (_kokoroPlayback != null) await stop();
    }
  }

  /// The currently active voice's display name, or null before initialization
  /// or when no voice has been explicitly selected.
  String? get selectedVoiceName => _selectedVoiceName;
  String? get selectedVoiceLocale => _selectedVoiceLocale;
  NeuraVoiceOption? selectedVoiceForLanguage(NeuraLanguage language) =>
      _selectedVoices[language];

  static double _boundedRate(double? value, double fallback) =>
      value != null && value.isFinite ? value.clamp(0.25, 0.75) : fallback;

  double get speechRate => _boundedRate(
      NeuraPrefsCache.prefsOrNull?.getDouble(_kSpeechRateKey), _speechRate);

  bool hasSpeechRateForLanguage(NeuraLanguage language) =>
      NeuraPrefsCache.prefsOrNull
          ?.containsKey('$_kRateForLanguagePrefix${language.code}') ??
      false;

  double speechRateFor(NeuraLanguage language) => _boundedRate(
      NeuraPrefsCache.prefsOrNull
          ?.getDouble('$_kRateForLanguagePrefix${language.code}'),
      speechRate);
  double get pitch => _pitch;
  double get volume => _volume;

  /// Reply sound is restored on normal launch unless the user opts out.
  /// This controls output preferences only, independently of microphone consent.
  bool get replySoundOnStartup =>
      NeuraPrefsCache.prefsOrNull?.getBool(_kReplySoundOnStartupKey) ?? true;

  Future<void> setReplySoundOnStartup(bool value) async {
    final saved =
        await NeuraPrefsCache.prefs.setBool(_kReplySoundOnStartupKey, value);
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

    // Respect a choice saved by the former boolean setting either way. With
    // nothing saved, replies are spoken after they finish (on by default);
    // Safe Mode, privacy mode and the background still keep her silent.
    final legacy = prefs?.getBool(_kLegacySpeakRepliesKey);
    if (legacy != null) {
      return legacy ? NeuraReplySpeechMode.streamed : NeuraReplySpeechMode.off;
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

  /// The same catalog policy is used by settings, samples, replies and startup.
  /// Only the owned Windows SAPI adapter may omit locality metadata.
  List<NeuraVoiceOption> _localVoicesFor(
    NeuraLanguage language,
    List<dynamic> raw,
  ) {
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (kIsWeb) return const [];
    final found = <String, NeuraVoiceOption>{};
    for (final item in raw.whereType<Map>()) {
      if (item['name'] is! String || item['locale'] is! String) continue;
      final name = (item['name'] as String).trim();
      final locale = (item['locale'] as String).trim();
      if (name.isEmpty ||
          !RegExp(r'^[a-zA-Z]{2}([_-][a-zA-Z0-9]{2,8})*$').hasMatch(locale) ||
          locale.replaceAll('_', '-').split('-').first.toLowerCase() !=
              language.code) {
        continue;
      }
      final network = item['network_required'];
      final local = network == '0' || network == 0 || network == false;
      final missing =
          item['features']?.toString().toLowerCase().contains('notinstalled') ??
              false;
      final networkOnly = network == '1' || network == 1 || network == true;
      if (missing || networkOnly || (!windows && !local)) continue;
      final voice = NeuraVoiceOption(
        name: name,
        locale: locale,
        gender: item['gender']?.toString() ?? 'unknown',
      );
      found.putIfAbsent(voice.id, () => voice);
    }
    return found.values.toList()
      ..sort((a, b) {
        final accent = a.accentLabel.compareTo(b.accentLabel);
        return accent == 0 ? a.name.compareTo(b.name) : accent;
      });
  }

  NeuraVoiceOption? _preferredVoice(
    NeuraLanguage language,
    List<NeuraVoiceOption> voices,
  ) {
    final prefs = NeuraPrefsCache.prefsOrNull;
    String? name;
    String? locale;
    final record = prefs?.getString('$_kVoiceV2Prefix${language.code}');
    if (record != null) {
      // A corrupt v2 record must not revive an older, different preference.
      try {
        final data = jsonDecode(record);
        if (data is! Map ||
            data['name'] is! String ||
            data['locale'] is! String) {
          return null;
        }
        name = data['name'] as String;
        locale = data['locale'] as String;
      } catch (_) {
        return null;
      }
    } else if (language == NeuraLanguage.en) {
      name = prefs?.getString(_kVoiceNameKey);
      locale = prefs?.getString(_kVoiceLocaleKey);
    } else {
      name = prefs?.getString('$_kVoiceForLanguagePrefix${language.code}');
    }
    if (name == null) return null;
    final accent = locale?.replaceAll('_', '-').toLowerCase();
    final matches = voices
        .where(
            (v) => v.name == name && (accent == null || v.accentKey == accent))
        .toList();
    // Name-only legacy preferences are usable only when unambiguous.
    return matches.length == 1 ? matches.single : null;
  }

  NeuraVoiceOption? _chooseVoice(
    NeuraLanguage language,
    List<NeuraVoiceOption> voices,
  ) {
    final saved = _preferredVoice(language, voices);
    if (saved != null) return saved;
    bool female(NeuraVoiceOption v) => v.gender.toLowerCase() == 'female';
    return voices
            .where((v) => female(v) && v.name.toLowerCase().contains('natural'))
            .firstOrNull ??
        voices.where(female).firstOrNull ??
        voices.firstOrNull;
  }

  Future<List<NeuraVoiceOption>> voicesFor(NeuraLanguage language) async {
    final cancellation = _cancelGeneration;
    if (!await _ensureInit() || !_configurationAllowed(cancellation)) {
      return const [];
    }
    try {
      final raw = await _tts!.getVoices as List<dynamic>;
      if (!_configurationAllowed(cancellation)) return const [];
      final voices = _localVoicesFor(language, raw);
      final chosen = _chooseVoice(language, voices);
      if (chosen == null) {
        _selectedVoices.remove(language);
      } else {
        _selectedVoices[language] = chosen;
      }
      // Refreshing a catalog also revokes the engine's cached voice choice.
      _voiceLanguage = null;
      return voices;
    } catch (_) {
      return const [];
    }
  }

  Future<void> setVoiceForLanguage(
    NeuraLanguage language,
    NeuraVoiceOption voice,
  ) async {
    await chooseVoiceForLanguage(language, voice);
  }

  /// Called only for an explicit choice. A late native acknowledgement after
  /// Stop cannot begin a save. Once an acknowledged choice begins saving,
  /// Stop cancels playback, not that already-authorized preference commit.
  Future<bool> chooseVoiceForLanguage(
    NeuraLanguage language,
    NeuraVoiceOption requested,
  ) async {
    final cancellation = _cancelGeneration;
    if (!await _ensureInit() || !_configurationAllowed(cancellation)) {
      return false;
    }
    bool saved = false;
    await _queueNative(() async {
      if (!_configurationAllowed(cancellation)) return;
      await _beginStop(stopIdleInitializedEngine: false);
      if (!_configurationAllowed(cancellation)) return;
      final raw = await _tts!.getVoices as List<dynamic>;
      if (!_configurationAllowed(cancellation)) return;
      final voice = _localVoicesFor(language, raw)
          .where((v) => v.id == requested.id)
          .firstOrNull;
      if (voice == null) return;
      final accepted =
          await _tts!.setVoice({'name': voice.name, 'locale': voice.locale});
      _voiceLanguage = null; // Never leave an uncommitted selection cached.
      if (accepted != 1 || !_configurationAllowed(cancellation)) return;
      final ok = await NeuraPrefsCache.prefs.setString(
        '$_kVoiceV2Prefix${language.code}',
        jsonEncode({'name': voice.name, 'locale': voice.locale}),
      );
      if (!ok) throw StateError('Voice preference could not be saved.');
      _selectedVoices[language] = voice;
      if (language == NeuraLanguage.en) {
        _selectedVoiceName = voice.name;
        _selectedVoiceLocale = voice.locale;
      }
      saved = true;
    });
    return saved;
  }

  /// False means text-only output; never use another language's voice.
  Future<bool> _applyLanguage(
    int? cancellation, {
    NeuraLanguage? language,
    NeuraVoiceOption? preview,
  }) async {
    final wanted = language ?? _replyLanguage ?? NeuraLanguage.en;
    if (!_configurationAllowed(cancellation) || _tts == null) return false;
    if (preview == null && _voiceLanguage == wanted) return true;
    final raw = await _tts!.getVoices as List<dynamic>;
    if (!_configurationAllowed(cancellation)) return false;
    final voices = _localVoicesFor(wanted, raw);
    final voice = preview == null
        ? _chooseVoice(wanted, voices)
        : voices.where((v) => v.id == preview.id).firstOrNull;
    if (voice == null) {
      _voiceLanguage = null;
      if (preview == null) missingVoice.value = wanted;
      return false;
    }
    final accepted =
        await _tts!.setVoice({'name': voice.name, 'locale': voice.locale});
    if (!_configurationAllowed(cancellation)) return false;
    if (accepted != 1) {
      _voiceLanguage = null;
      if (preview == null) missingVoice.value = wanted;
      return false;
    }
    _appliedRate = null;
    _appliedPitch = null;
    // Preview identity must never satisfy a later reply's cached choice.
    _voiceLanguage = preview == null ? wanted : null;
    if (preview == null) {
      _selectedVoices[wanted] = voice;
      if (wanted == NeuraLanguage.en) {
        _selectedVoiceName = voice.name;
        _selectedVoiceLocale = voice.locale;
      }
      missingVoice.value = null;
    }
    return true;
  }

  /// A tone chosen by a feature itself (a bedtime story), regardless of
  /// [matchMood]. The next user message's mood read replaces it.
  void useTone(NeuraVoiceTone tone) => _tone = tone;

  /// A request snapshots its base rate and tone; mood never changes preferences.
  Future<void> _applyTone(
    double baseRate,
    NeuraVoiceTone tone,
    bool Function() current,
  ) async {
    final tts = _tts;
    if (tts == null || !current()) return;
    final rate = (baseRate * tone.rate).clamp(0.2, 0.8);
    final pitch = (_pitch * tone.pitch).clamp(0.5, 2.0);
    if (rate != _appliedRate) {
      final accepted = await tts.setSpeechRate(rate);
      if (!current()) return;
      if (accepted != 1) throw StateError('Speaking speed was rejected.');
      _appliedRate = rate;
    }
    if (!current()) return;
    if (pitch != _appliedPitch) {
      final accepted = await tts.setPitch(pitch);
      if (!current()) return;
      if (accepted != 1) throw StateError('Voice pitch was rejected.');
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

  /// The existing startup greeting is English and needs a local English voice.
  Future<void> prepareLocalStartupVoice() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.windows &&
            defaultTargetPlatform != TargetPlatform.android)) {
      throw UnsupportedError('Local startup voice is unavailable.');
    }
    final cancellation = _cancelGeneration;
    if (!await _ensureInit() || !_configurationAllowed(cancellation)) {
      throw StateError('Local startup voice is unavailable.');
    }
    bool ready = false;
    await _queueNative(() async {
      if (!_configurationAllowed(cancellation)) return;
      _voiceLanguage = null;
      ready = await _applyLanguage(cancellation, language: NeuraLanguage.en);
    });
    if (!ready || !_configurationAllowed(cancellation)) {
      throw StateError(
          'Startup speech needs an installed offline English voice. You can still type.');
    }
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
        _markStopUnconfirmed();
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
    _speechRate = _boundedRate(prefs?.getDouble(_kSpeechRateKey), 0.5);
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

  void _finish(_TtsPlayback? playback,
      {Object? error, StackTrace? stack, bool completed = false}) {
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
      final stopping = _stopBarrier;
      if (stopping != null) await stopping;
      if (_nativeUncertain) {
        throw StateError('Local speech requires an application restart.');
      }
      await action().timeout(
        _nativeCommandTimeout,
        onTimeout: () {
          // A Dart timeout cannot cancel a native operation. Quarantine this
          // engine so a late acknowledgement cannot overlap a new utterance.
          final error = TimeoutException('Local speech command timed out.');
          _markStopUnconfirmed();
          // A hung dispatch can still have started playback. Keep the
          // captured reply behind the same Stop barrier as an explicit mute.
          if (_playing != null) {
            _nativePlaybackNeedsStop = true;
            unawaited(_beginStop(error: error).catchError((_) {}));
          }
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

  Future<void> _stopPlayback({
    Object? error,
    bool stopIdleInitializedEngine = false,
  }) async {
    final playback = _playing;
    playback?.deadline?.cancel();
    _acceptCallbacks = false;
    NeuraFlutterTtsVisemeBridge.reset(_tts);
    Object? failure = error;
    final isKokoro = playback != null && identical(_kokoroPlayback, playback);
    try {
      if (isKokoro) {
        // Take ownership of completion before a late poll can finish the
        // reply. The system TTS result says nothing about the offline player.
        _kokoroPlayback = null;
        await _kokoro.stop().timeout(_nativeCommandTimeout);
        return;
      }
      final engine = _tts;
      if (engine != null &&
          (playback != null ||
              _nativePlaybackNeedsStop ||
              (stopIdleInitializedEngine && _initialized))) {
        final result = await engine.stop().timeout(_nativeCommandTimeout);
        final needsAck = engine is NeuraWindowsTts ||
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
        if (needsAck ? (result is! int || result != 1) : result == 0) {
          throw StateError('Local speech stop was not acknowledged.');
        }
        _nativePlaybackNeedsStop = false;
      }
    } catch (stopError) {
      if (!isKokoro && playback != null) _nativePlaybackNeedsStop = true;
      _markStopUnconfirmed();
      failure = stopError;
      rethrow;
    } finally {
      // Native stop callbacks are untagged. Ignore them during this barrier;
      // resolve only the captured utterance after the acknowledgement.
      _finish(playback, error: failure);
    }
  }

  Future<List<NeuraVoiceOption>> availableVoices() =>
      voicesFor(NeuraLanguage.en);

  Future<void> setVoice(NeuraVoiceOption voice) =>
      setVoiceForLanguage(NeuraLanguage.en, voice);

  /// Base speed is independent of the voice, language and temporary mood.
  /// Changes apply to the next utterance, never a partly spoken sample/reply.
  Future<void> setSpeechRate(double value) async {
    final rate = _boundedRate(value, 0.5);
    if (!await NeuraPrefsCache.prefs.setDouble(_kSpeechRateKey, rate)) {
      throw StateError('Speaking speed could not be saved.');
    }
    _speechRate = rate;
  }

  Future<void> setSpeechRateForLanguage(
      NeuraLanguage language, double? value) async {
    final prefs = NeuraPrefsCache.prefs;
    final key = '$_kRateForLanguagePrefix${language.code}';
    final ok = value == null
        ? await prefs.remove(key)
        : await prefs.setDouble(key, _boundedRate(value, speechRate));
    if (!ok) throw StateError('Language speed could not be saved.');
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

  /// Samples snapshot the language and base speed without changing any
  /// conversation language, reply tone or persisted voice preference.
  Future<void> previewVoice(NeuraVoiceOption voice, String sampleText) async {
    final language = NeuraLanguage.fromCode(voice.locale);
    if (language == null) return;
    final generation = _speechGeneration + 1;
    try {
      await _speak(sampleText,
          language: language,
          preview: voice,
          tone: NeuraVoiceTone.neutral,
          baseRate: speechRateFor(language));
    } finally {
      if (generation == _speechGeneration && _engineUsable) {
        await restoreSelectedVoice();
      }
    }
  }

  Future<void> restoreSelectedVoice() async {
    if (!_initialized || !_engineUsable) return;
    final generation = _speechGeneration;
    final cancellation = _cancelGeneration;
    await _queueNative(() async {
      if (!_configurationAllowed(cancellation) ||
          generation != _speechGeneration ||
          _playing != null) {
        return;
      }
      _voiceLanguage = null;
      await _applyLanguage(cancellation,
          language: _replyLanguage ?? NeuraLanguage.en);
    });
  }

  bool _configurationAllowed(int? cancellation) =>
      _engineUsable &&
      (cancellation == null || cancellation == _cancelGeneration);

  Future<void> _applySavedOrDefaultVoice([int? cancellation]) async {
    await _applyLanguage(cancellation, language: NeuraLanguage.en);
  }

  /// Waits for completion, cancellation or a bounded failure in Dart.
  /// Startup speech requires the separate saved startup-voice opt-in.
  /// With [requireCompletion], skipped, rejected or cancelled speech fails
  /// instead of authorizing the startup microphone to open.
  Future<void> speak(String text, {bool requireCompletion = false}) {
    final language = _replyLanguage ?? NeuraLanguage.en;
    return _speak(text,
        requireCompletion: requireCompletion,
        language: language,
        tone: _tone,
        baseRate: speechRateFor(language));
  }

  Future<void> _speak(
    String text, {
    bool requireCompletion = false,
    required NeuraLanguage language,
    required NeuraVoiceTone tone,
    required double baseRate,
    NeuraVoiceOption? preview,
  }) {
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
    final cancellation = _cancelGeneration;
    final playback = _TtsPlayback(requireCompletion: requireCompletion);
    bool current() =>
        generation == _speechGeneration &&
        _configurationAllowed(cancellation) &&
        enabled;
    // Kokoro speaks English replies only when chosen; previews and the
    // startup greeting keep the system voice. It never falls back to the
    // system voice on failure: a failed reply stays silent and is logged.
    if (preview == null &&
        !requireCompletion &&
        language == NeuraLanguage.en &&
        kokoroSelected) {
      return _speakKokoro(text, playback, current, baseRate);
    }
    final dispatch = _queueNative(() async {
      if (!current() || !await _ensureInit() || !current()) {
        _finish(playback);
        return;
      }
      await _beginStop(stopIdleInitializedEngine: false);
      if (!current()) {
        _finish(playback);
        return;
      }

      final ready = await _applyLanguage(cancellation,
          language: language, preview: preview);
      if (!current() || !ready) {
        _finish(playback,
            error: current() && preview != null && !ready
                ? StateError('Voice sample is unavailable.')
                : null);
        return;
      }
      await _applyTone(baseRate, tone, current);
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
        // No terminal callback: publish quarantine before any waiter resumes.
        // Stop bypasses the native queue, which now rejects quarantined work.
        _markStopUnconfirmed();
        final cleanup = _beginStop(error: error);
        unawaited(
          cleanup.catchError((Object failure, StackTrace stack) {
            _finish(playback, error: failure, stack: stack);
          }),
        );
      });
      // Body language follows her speech rhythm (punctuation only).
      NeuraSpeechBeats.instance.begin(text);
      final dynamic result;
      try {
        result = await _tts!.speak(text);
      } catch (error) {
        if (identical(_playing, playback)) {
          await _beginStop(error: error);
        }
        rethrow;
      }
      if (result == 0 && _stopBarrier == null) {
        NeuraSpeechBeats.instance.end();
        _finish(playback);
      }
    });
    unawaited(
      dispatch.catchError((Object error, StackTrace stack) {
        if (identical(_playing, playback) && _stopBarrier != null) return;
        _finish(playback, error: error, stack: stack);
      }),
    );
    return playback.done.future;
  }

  Future<void> _speakKokoro(
    String text,
    _TtsPlayback playback,
    bool Function() current,
    double baseRate,
  ) {
    // Only the hand-over runs in the bounded native queue: stop any system
    // voice and take presence/focus. The reply itself plays outside it.
    final start = _queueNative(() async {
      if (!current()) return _finish(playback);
      await _stopPlayback();
      if (!current()) return _finish(playback);
      final presence = NeuraCompanionPresence.instance.acquireSpeaking();
      if (presence == null) return _finish(playback);
      playback.presence = presence;
      playback.focus = NeuraAudioFocus.instance.acquireSpeech();
      if (!current()) return _finish(playback);
      _playing = playback;
      _kokoroPlayback = playback;
      // Like the system voice, a reply that never reports done is cut off,
      // so a stuck player cannot keep her speaking or holding audio focus.
      playback.deadline = Timer(_kokoroLimit(text, _speechTimeout), () {
        if (!identical(_playing, playback)) return;
        ++_speechGeneration;
        unawaited(_beginStop().catchError((_) {}));
        unawaited(AppLog.instance.caught(
          'kokoro_speak_failed',
          TimeoutException('Kokoro speech did not finish in time.'),
          StackTrace.current,
        ));
      });
    });
    unawaited(start.then((_) async {
      if (!identical(_kokoroPlayback, playback) || playback.done.isCompleted) {
        return;
      }
      NeuraSpeechBeats.instance.begin(text);
      try {
        await _kokoro.speak(
          text,
          // Rate 0.25-0.75 (0.5 normal) maps to Kokoro speed 0.5-1.5.
          speed: _boundedRate(baseRate, 0.5) * 2,
          current: () => current() && identical(_playing, playback),
        );
      } catch (error, stack) {
        unawaited(AppLog.instance.caught('kokoro_speak_failed', error, stack));
        // A failed poll can leave the native voice playing. Only the current
        // utterance may initiate cleanup. Stop owns completion and disarms
        // further voice activity if the native acknowledgement is missing.
        if (identical(_kokoroPlayback, playback)) {
          await _beginStop().catchError((_) {});
        }
        return;
      }
      if (identical(_kokoroPlayback, playback)) {
        _kokoroPlayback = null;
        _finish(playback);
      }
    }, onError: (Object error, StackTrace stack) {
      _finish(playback, error: error, stack: stack);
    }));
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
    // Dispatch Stop immediately, including while catalog/selection is awaiting
    // a native acknowledgement. Future dispatch waits for this bounded barrier.
    _voiceLanguage = null;
    return _beginStop();
  }

  Future<void> _beginStop({
    Object? error,
    bool stopIdleInitializedEngine = true,
  }) {
    final existing = _stopBarrier;
    if (existing != null) return existing;
    // Publish the barrier before dispatch. A synchronous callback, a
    // replacement and a repeated Stop must join the same acknowledgement and
    // never issue another native Stop. Once the engine is initialized an
    // explicit Stop is ordered at the native boundary even with no admitted
    // utterance, including while a voice-selection command awaits
    // acknowledgement. Replacing an utterance stops only admitted speech.
    final done = Completer<void>();
    final barrier = done.future;
    _stopBarrier = barrier;
    _stopPlayback(
      error: error,
      stopIdleInitializedEngine: stopIdleInitializedEngine,
    ).then((_) {
      if (identical(_stopBarrier, barrier)) _stopBarrier = null;
      done.complete();
    }, onError: (Object failure, StackTrace stack) {
      if (identical(_stopBarrier, barrier)) _stopBarrier = null;
      done.completeError(failure, stack);
    });
    return done.future;
  }

  /// The singleton normally lives for the process. Owners of an isolated
  /// service must revoke pending requests and detach its Safe Mode listener.
  Future<void> dispose() {
    if (_disposed) return _disposal ?? Future<void>.value();
    _disposed = true;
    if (_observingLifecycle) WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_onSafeModeChanged);
    CompanionPrivacy.active.removeListener(_onSafeModeChanged);
    SafeBoot.instance.restartRequired.removeListener(_onSafeModeChanged);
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
