import '../services/neura_spoken_lexicon_store.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../services/neura_tts_service.dart';
import '../services/neura_language.dart';
import '../services/neura_language_prefs.dart';
import '../services/neura_startup_voice_prefs.dart';
import '../services/neura_startup_voice_setup.dart';
import '../reliability/safe_boot.dart';
import '../modules/chat/neura_chat_screen.dart';
import '../widgets/neura_kokoro_voice_card.dart';
import '../widgets/neura_safe_mode_switch.dart';

const _sampleTexts = {
  NeuraLanguage.en: "Hi, I'm Neura. This is what I sound like.",
  NeuraLanguage.es: 'Hola, soy Neura. Así suena mi voz.',
  NeuraLanguage.it: 'Ciao, sono Neura. Questa è la mia voce.',
  NeuraLanguage.de: 'Hallo, ich bin Neura. So klingt meine Stimme.',
  NeuraLanguage.fr: 'Bonjour, je suis Neura. Voici ma voix.',
};

class NeuraVoiceSettingsScreen extends StatefulWidget {
  const NeuraVoiceSettingsScreen({super.key, this.service});

  /// Optional isolated service for synthetic settings tests.
  final NeuraTtsService? service;

  @override
  State<NeuraVoiceSettingsScreen> createState() =>
      _NeuraVoiceSettingsScreenState();
}

class _NeuraVoiceSettingsScreenState extends State<NeuraVoiceSettingsScreen>
    with WidgetsBindingObserver {
  NeuraTtsService get _service => widget.service ?? NeuraTtsService.instance;
  List<NeuraVoiceOption> _voices = const [];
  bool _loading = true;
  String? _selected;
  String _accent = 'all';
  bool _savingVoice = false;
  bool _playingSample = false;
  bool _stoppingSample = false;
  bool _needsVoiceRestore = false;
  bool _foreground = true;
  int _voiceOperation = 0;
  NeuraLanguage _language = NeuraLanguage.en;
  int _loadGeneration = 0;
  double _sharedRate = 0.5;
  double _rate = 0.5;
  bool _useSharedRate = true;
  bool _savingSpeed = false;
  double _pitch = 1.05;
  double _volume = 1.0;
  NeuraReplySpeechMode _replySpeechMode = NeuraReplySpeechMode.off;
  bool _savingStartup = false;
  bool _replySoundOnStartup = true;

  Future<void> _setReplySoundOnStartup(bool value) async {
    try {
      await _service.setReplySoundOnStartup(value);
      if (mounted) setState(() => _replySoundOnStartup = value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Startup sound preference could not be saved.'),
          ),
        );
      }
    }
  }

  Future<void> _setStartupVoice(bool value) async {
    setState(() => _savingStartup = true);
    try {
      await NeuraStartupVoiceSetup.setEnabled(
        value,
        stillWanted: () => mounted,
      );
      if (mounted) {
        setState(() => _replySpeechMode = _service.replySpeechMode);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message.toString()
                  : 'Startup voice could not be saved. You can still type.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingStartup = false);
    }
  }

  Widget _startupVoiceControls() => AnimatedBuilder(
        animation: Listenable.merge([
          NeuraStartupVoicePrefs.instance.enabled,
          SafeBoot.instance.safeMode,
          SafeBoot.instance.restartRequired,
        ]),
        builder: (context, _) {
          final enabled = NeuraStartupVoicePrefs.instance.enabled.value;
          return Column(
            children: [
              SwitchListTile(
                key: const Key('startup-voice-switch'),
                title: const Text('Voice on startup'),
                subtitle: const Text(
                  'Open voice chat, greet you, then listen on this device. '
                  'Stops when Neura leaves the foreground. Cloud replies still need approval.',
                ),
                value: enabled,
                onChanged: _savingStartup ||
                        kIsWeb ||
                        SafeBoot.instance.safeMode.value ||
                        SafeBoot.instance.restartRequired.value ||
                        (defaultTargetPlatform != TargetPlatform.windows &&
                            defaultTargetPlatform != TargetPlatform.android)
                    ? null
                    : _setStartupVoice,
              ),
              if (enabled)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    onPressed: _savingStartup ||
                            SafeBoot.instance.safeMode.value ||
                            SafeBoot.instance.restartRequired.value
                        ? null
                        : () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    const NeuraChatScreen(startWithVoice: true),
                              ),
                            );
                          },
                    icon: const Icon(Icons.mic),
                    label: const Text('Start voice now'),
                  ),
                ),
              const Divider(),
            ],
          );
        },
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    SafeBoot.instance.safeMode.addListener(_safetyChanged);
    SafeBoot.instance.restartRequired.addListener(_safetyChanged);
    _load();
  }

  @override
  void dispose() {
    _voiceOperation++;
    _loadGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_safetyChanged);
    SafeBoot.instance.restartRequired.removeListener(_safetyChanged);
    final service = _service;
    unawaited(
      service
          .stop()
          .then((_) => service.restoreSelectedVoice())
          .catchError((Object _) {}),
    );
    super.dispose();
  }

  bool get _canPlay =>
      _foreground &&
      _service.playbackAllowed &&
      !SafeBoot.instance.restartRequired.value;

  bool get _voiceBusy =>
      _savingVoice || _playingSample || _stoppingSample || _savingSpeed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground || _needsVoiceRestore) unawaited(_stopSample());
    if (mounted) setState(() {});
  }

  void _safetyChanged() {
    if (!_canPlay) unawaited(_stopSample());
    if (mounted) setState(() {});
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  String? _currentVoiceId() => _service.selectedVoiceForLanguage(_language)?.id;

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final language = _language;
    setState(() => _loading = true);
    try {
      final voices = await _service.voicesFor(language);
      if (!mounted || generation != _loadGeneration || language != _language) {
        return;
      }
      setState(() {
        _voices = voices;
        _selected = _currentVoiceId();
        if (!_voices.any((v) => v.accentKey == _accent)) _accent = 'all';
        _sharedRate = _service.speechRate;
        _rate = _service.speechRateFor(language);
        _useSharedRate = !_service.hasSpeechRateForLanguage(language);
        _pitch = _service.pitch;
        _volume = _service.volume;
        _replySpeechMode = _service.replySpeechMode;
        _replySoundOnStartup = _service.replySoundOnStartup;
      });
    } catch (_) {
      _notice('Voices could not be loaded. You can try Refresh voices.');
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _browseLanguage(NeuraLanguage? language) async {
    if (language == null || language == _language) return;
    await _stopSample();
    if (!mounted) return;
    setState(() {
      _language = language;
      _accent = 'all';
    });
    await _load();
  }

  Future<void> _select(String? id, {bool force = false}) async {
    if (id == null || (!force && id == _selected) || _voiceBusy || !_canPlay) {
      return;
    }
    final voice = _voices.firstWhere((v) => v.id == id);
    final language = _language;
    final operation = ++_voiceOperation;
    setState(() => _savingVoice = true);
    try {
      await _service.stop();
      if (!mounted || operation != _voiceOperation || !_canPlay) return;
      final saved = await _service.chooseVoiceForLanguage(language, voice);
      if (!mounted || operation != _voiceOperation || language != _language) {
        return;
      }
      setState(() => _selected = _currentVoiceId());
      if (!saved) _notice('That installed local voice could not be selected.');
    } catch (_) {
      _notice('The voice choice could not be saved. Try again.');
    } finally {
      if (mounted) setState(() => _savingVoice = false);
    }
  }

  Future<void> _setRate(double rate, {bool shared = false}) async {
    if (_savingSpeed) return;
    setState(() => _savingSpeed = true);
    final language = _language;
    try {
      if (shared) {
        await _service.setSpeechRate(rate);
      } else {
        await _service.setSpeechRateForLanguage(language, rate);
      }
      if (mounted && language == _language) {
        setState(() {
          _sharedRate = _service.speechRate;
          _rate = _service.speechRateFor(language);
        });
      }
    } catch (_) {
      _notice('Speaking speed could not be saved.');
    } finally {
      if (mounted) setState(() => _savingSpeed = false);
    }
  }

  Future<void> _setUseSharedRate(bool value) async {
    if (_savingSpeed) return;
    setState(() => _savingSpeed = true);
    try {
      await _service.setSpeechRateForLanguage(
          _language, value ? null : _sharedRate);
      if (mounted) {
        setState(() {
          _useSharedRate = !_service.hasSpeechRateForLanguage(_language);
          _rate = _service.speechRateFor(_language);
        });
      }
    } catch (_) {
      _notice('Language speed preference could not be saved.');
    } finally {
      if (mounted) setState(() => _savingSpeed = false);
    }
  }

  Widget _languageControls() {
    // Force preference loading before building the listener.
    final prefs = NeuraLanguagePrefs.instance;
    final listening = prefs.listeningLanguage;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Replies follow the language you speak or type. Choose a '
            'language below to configure its output voice; browsing never changes the conversation.'),
        const SizedBox(height: 12),
        DropdownButtonFormField<NeuraLanguage>(
          key: const Key('voice-language'),
          initialValue: _language,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Voice language'),
          items: [
            for (final language in NeuraLanguage.values)
              DropdownMenuItem(
                  value: language, child: Text(language.nativeName))
          ],
          onChanged: _savingVoice || _stoppingSample || _savingSpeed
              ? null
              : (v) => unawaited(_browseLanguage(v)),
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder<NeuraLanguage?>(
          valueListenable: prefs.listening,
          builder: (context, value, _) => DropdownButtonFormField<String>(
            key: ValueKey(
                'listening-language-${value?.code ?? listening?.code ?? 'auto'}'),
            initialValue: value?.code ?? 'auto',
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Listening language'),
            items: [
              const DropdownMenuItem(value: 'auto', child: Text('Automatic')),
              for (final language in NeuraLanguage.values)
                DropdownMenuItem(
                    value: language.code, child: Text(language.nativeName)),
            ],
            onChanged: (v) => unawaited(
                prefs.setListeningLanguage(NeuraLanguage.fromCode(v))),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
            'Listening language only sets a preference; it does not start a microphone. '
            'Automatic detection requires an already available multilingual recognizer. '
            'A missing recognition language is reported without switching to another language.'),
      ]),
    );
  }

  Widget _speedControls({required bool shared}) {
    final rate = shared ? _sharedRate : _rate;
    final prefix = shared ? 'shared' : _language.code;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _slider(
        label: shared
            ? 'Shared speaking speed'
            : '${_language.englishName} speaking speed',
        sliderKey: ValueKey('$prefix-speech-rate-slider'),
        valueLabel: rate.toStringAsFixed(2),
        value: rate,
        min: 0.25,
        max: 0.75,
        onChanged: _savingSpeed
            ? null
            : (v) => setState(() {
                  if (shared) {
                    _sharedRate = v;
                  } else {
                    _rate = v;
                  }
                }),
        onChangeEnd:
            _savingSpeed ? null : (v) => unawaited(_setRate(v, shared: shared)),
      ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final preset in const [
          (label: 'Slower', rate: 0.35),
          (label: 'Normal', rate: 0.50),
          (label: 'Faster', rate: 0.65),
        ])
          ChoiceChip(
            key: ValueKey('$prefix-speech-speed-${preset.label.toLowerCase()}'),
            label: Text(preset.label),
            selected: (rate - preset.rate).abs() < 0.001,
            onSelected: _savingSpeed
                ? null
                : (_) => unawaited(_setRate(preset.rate, shared: shared)),
          ),
      ]),
    ]);
  }

  Future<void> _preview(NeuraVoiceOption voice) async {
    if (_voiceBusy || !_canPlay) return;
    final operation = ++_voiceOperation;
    _needsVoiceRestore = true;
    setState(() => _playingSample = true);
    try {
      await _service.previewVoice(voice, _sampleTexts[_language]!);
    } catch (_) {
      if (operation == _voiceOperation) {
        _notice('The voice sample could not play.');
      }
    } finally {
      if (mounted && operation == _voiceOperation) {
        try {
          if (_canPlay) {
            await _service.restoreSelectedVoice();
            _needsVoiceRestore = false;
          }
        } catch (_) {
          _notice('The selected voice could not be restored.');
        }
        if (mounted) setState(() => _playingSample = false);
      }
    }
  }

  Future<void> _stopSample() async {
    final operation = ++_voiceOperation;
    if (mounted) setState(() => _stoppingSample = true);
    try {
      await _service.stop();
      if (mounted && operation == _voiceOperation && _canPlay) {
        await _service.restoreSelectedVoice();
        _needsVoiceRestore = false;
      }
    } catch (_) {
      _notice(
        'Speech could not be stopped. Restart Neura before trying again.',
      );
    } finally {
      if (mounted && operation == _voiceOperation) {
        setState(() {
          _playingSample = false;
          _stoppingSample = false;
        });
      }
    }
  }

  Widget _voiceChoices() {
    final accents = <String, String>{
      for (final voice in _voices) voice.accentKey: voice.accentLabel,
    };
    final visible = _voices.where(
      (voice) => _accent == 'all' || voice.accentKey == _accent,
    );
    final selected =
        _voices.where((voice) => voice.id == _selected).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Voice and accent',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'Browse an accent, then choose a voice. Only installed '
                'local voices for this language are listed. Accents depend on this device; '
                'a regional label describes engine metadata, not guaranteed pronunciation.',
              ),
              if (selected != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Selected: ${selected.name} · ${selected.accentLabel}',
                  key: const Key('selected-voice-summary'),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (selected != null)
                    OutlinedButton.icon(
                      key: const Key('save-current-voice'),
                      onPressed: _voiceBusy || !_canPlay
                          ? null
                          : () => unawaited(_select(selected.id, force: true)),
                      icon: const Icon(Icons.check),
                      label: const Text('Save selected voice'),
                    ),
                  OutlinedButton.icon(
                    key: const Key('refresh-voices'),
                    onPressed: _voiceBusy || !_canPlay ? null : _load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh voices'),
                  ),
                ],
              ),
              if (_voices.isNotEmpty) ...[
                const SizedBox(height: 16),
                Padding(
                  key: const Key('voice-accent-filter'),
                  padding: EdgeInsets.zero,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey(_accent),
                    initialValue: _accent,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Accent'),
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('All installed accents'),
                      ),
                      for (final entry in accents.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: _voiceBusy
                        ? null
                        : (value) {
                            if (value != null) setState(() => _accent = value);
                          },
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_voices.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _canPlay
                  ? 'No installed local ${_language.englishName} voices were found. '
                      'Replies in this language stay visible without speech. '
                      'Refresh to check the existing engine again.'
                  : 'Voice browsing and samples are unavailable in Safe Mode, '
                      'in the background, or while a restart is required.',
            ),
          )
        else
          RadioGroup<String>(
            groupValue: _selected,
            onChanged: _select,
            child: Column(
              children: [
                for (final voice in visible)
                  RadioListTile<String>(
                    key: ValueKey('voice-${voice.id}'),
                    value: voice.id,
                    enabled: !_voiceBusy && _canPlay,
                    title: Text(voice.name),
                    subtitle: Text(
                      voice.gender == 'unknown'
                          ? voice.accentLabel
                          : '${voice.accentLabel} · ${voice.gender}',
                    ),
                    secondary: IconButton(
                      icon: const Icon(Icons.play_arrow),
                      tooltip: 'Play a sample',
                      onPressed: _voiceBusy || !_canPlay
                          ? null
                          : () => _preview(voice),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  void _setReplySpeechMode(NeuraReplySpeechMode? mode) {
    if (mode == null) return;
    setState(() => _replySpeechMode = mode);
    unawaited(_service.setReplySpeechMode(mode));
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double>? onChanged,
    required ValueChanged<double>? onChangeEnd,
    Key? sliderKey,
    String? valueLabel,
  }) {
    return Semantics(
      label: label,
      value: valueLabel ?? value.toStringAsFixed(2),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              Text(valueLabel ?? value.toStringAsFixed(2)),
            ],
          ),
          Slider(
            key: sliderKey,
            value: value,
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    return Scaffold(
      appBar: AppBar(title: const Text("Neura's Voice"), actions: [
        IconButton(
          key: const Key('stop-voice-sample'),
          tooltip: 'Stop speech',
          onPressed: _stoppingSample ? null : () => unawaited(_stopSample()),
          icon: const Icon(Icons.stop),
        ),
      ]),
      body: ListView(
        children: [
          const NeuraSafeModeSwitch(),
          const Divider(),
          SwitchListTile(
            key: const Key('reply-sound-on-startup-switch'),
            title: const Text('Spoken replies on startup'),
            subtitle: const Text(
              'Turn reply speech on when Neura opens. '
              'Restore muted voice volume to 70%.',
            ),
            value: _replySoundOnStartup,
            onChanged: _setReplySoundOnStartup,
          ),
          _startupVoiceControls(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Automatic reply speech',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                RadioGroup<NeuraReplySpeechMode>(
                  groupValue: _replySpeechMode,
                  onChanged: _setReplySpeechMode,
                  child: Column(
                    children: [
                      for (final mode in NeuraReplySpeechMode.values)
                        RadioListTile<NeuraReplySpeechMode>(
                          value: mode,
                          title: Text(mode.label),
                          subtitle: Text(mode.description),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          NeuraKokoroVoiceCard(service: widget.service),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              children: [
                _speedControls(shared: true),
                const SizedBox(height: 8),
                const Text(
                    'Speed applies to the next sample or reply. Actual pace varies by voice. '
                    'Each language can use this shared speed or its own saved speed.'),
                const SizedBox(height: 16),
                _slider(
                  label: 'Pitch',
                  value: _pitch,
                  min: 0.5,
                  max: 2.0,
                  onChanged: (value) => setState(() => _pitch = value),
                  onChangeEnd: service.setPitch,
                ),
                _slider(
                  label: 'Volume',
                  value: _volume,
                  min: 0.0,
                  max: 1.0,
                  onChanged: (value) => setState(() => _volume = value),
                  onChangeEnd: service.setVolume,
                ),
                SwitchListTile(
                  key: const Key('match-mood-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Match my mood'),
                  subtitle: const Text(
                    'Speak a little slower and softer when you are '
                    'having a hard time, brighter for good news. Changes are temporary; '
                    'saved speeds do not change. Samples use your base speed. '
                    'Turn this off for a steady conversational pace.',
                  ),
                  value: service.matchMood,
                  onChanged: (value) async {
                    await service.setMatchMood(value);
                    if (mounted) setState(() {});
                  },
                ),
                const Text(
                  'Settings stay on this device. Ambient sound lowers automatically while Neura speaks.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          _languageControls(),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else
            _voiceChoices(),
          SwitchListTile(
            key: const Key('use-shared-speed'),
            title: Text('Use shared speed for ${_language.englishName}'),
            value: _useSharedRate,
            onChanged: _savingSpeed || _loading ? null : _setUseSharedRate,
          ),
          if (!_useSharedRate)
            Padding(
              padding: const EdgeInsets.all(16),
              child: _speedControls(shared: false),
            ),
          const _CorrectionSettings(),
        ],
      ),
    );
  }
}

class _CorrectionSettings extends StatefulWidget {
  const _CorrectionSettings();
  @override
  State<_CorrectionSettings> createState() => _CorrectionSettingsState();
}

class _CorrectionSettingsState extends State<_CorrectionSettings> {
  final store = NeuraSpokenLexiconStore.instance;
  bool busy = false;
  String? error;

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) setState(() => error = 'Saved corrections are unavailable.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: store.revision,
        builder: (context, _, child) => ExpansionTile(
          title: const Text('Remembered speech corrections'),
          onExpansionChanged: (open) {
            if (open && store.available) run(store.load);
          },
          children: [
            SwitchListTile(
                title: const Text('Use my saved corrections'),
                value: store.enabled,
                onChanged: busy || !store.available
                    ? null
                    : (enabled) => run(() async {
                          await store.setEnabled(enabled);
                          await store.load();
                        })),
            if (error != null) Text(error!),
            for (final entry in store.entries)
              ListTile(
                  title: Text(entry.meant),
                  subtitle: Text(entry.heard),
                  trailing: TextButton(
                      onPressed: busy
                          ? null
                          : () => run(() => store.forget(entry.heard)),
                      child: const Text('Forget'))),
            if (store.entries.isNotEmpty)
              TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final revision = store.revision.value;
                          final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (dialogContext) => AlertDialog(
                                      title: const Text(
                                          'Forget all speech corrections?'),
                                      actions: [
                                        TextButton(
                                            onPressed: () => Navigator.pop(
                                                dialogContext, false),
                                            child: const Text('Cancel')),
                                        TextButton(
                                            onPressed: () => Navigator.pop(
                                                dialogContext, true),
                                            child: const Text('Forget all')),
                                      ]));
                          if (mounted &&
                              confirmed == true &&
                              store.available &&
                              revision == store.revision.value) {
                            await run(store.clear);
                          }
                        },
                  child: const Text('Forget all corrections')),
          ],
        ),
      );
}
