import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import '../companion_tools/companion_privacy.dart';
import '../profiles/local_profile_service.dart';
import '../services/neura_generation_cancel.dart';
import '../startup/neura_error_pipeline.dart';
import '../modules/mood/mood_checkin_screen.dart';
import '../modules/support/get_help_frame.dart';
import '../reliability/safe_boot.dart';
import '../services/neura_ai_service.dart';
import 'guided_check_in.dart';
import 'wellness_practices_screen.dart';

/// Writes Neura's reflection from the on-device model, or returns null.
typedef GuidedCheckInReflector = Future<String?> Function(
  String system,
  String prompt,
);

/// The guided daily check-in: Neura asks how the person feels and one
/// follow-up, reflects back what she heard, and offers one practice.
///
/// The reflection comes from the on-device model only, through
/// [NeuraAiService.offlineNote], which screens both the prompt and the reply
/// and is off in Safe Mode and profile sessions; then fixed wording is used.
/// Crisis language skips the model entirely. Nothing is saved here: "Save
/// this check-in" opens the usual mood check-in with the score and words
/// filled in, and only its Save button stores anything.
class GuidedCheckInScreen extends StatefulWidget {
  const GuidedCheckInScreen({
    super.key,
    this.reflect,
    this.reflectWithCancel,
    this.saveBuilder,
    this.practiceBuilder,
  });

  /// Test hook; defaults to [NeuraAiService.offlineNote].
  final GuidedCheckInReflector? reflect;

  final Future<String?> Function(String, String, NeuraGenerationCancel)?
      reflectWithCancel;

  /// Test hooks for the screens opened at the end.
  final Widget Function(int mood, String note)? saveBuilder;
  final WidgetBuilder? Function(String practiceId)? practiceBuilder;

  @override
  State<GuidedCheckInScreen> createState() => _GuidedCheckInScreenState();
}

enum _Step { mood, followUp, reflecting, done }

class _GuidedCheckInScreenState extends State<GuidedCheckInScreen>
    with WidgetsBindingObserver {
  NeuraGenerationCancel? _pending;
  final _profiles = LocalProfileService.instance;
  late int _profileEpoch;
  late bool _profileMode;

  void _checkProfile() {
    if (_profileEpoch == _profiles.epoch && _profileMode == _profiles.enabled) {
      return;
    }
    _profileEpoch = _profiles.epoch;
    _profileMode = _profiles.enabled;
    _restart();
  }

  void _cancelPending() {
    _pending?.cancel();
    _pending = null;
  }

  @override
  Future<AppExitResponse> didRequestAppExit() {
    _cancelPending();
    return super.didRequestAppExit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      _restart();
    } else if (state != AppLifecycleState.resumed) {
      _cancelPending();
    }
  }

  final _answer = TextEditingController();
  _Step _step = _Step.mood;
  int _mood = 5;
  String _reflection = '';
  bool _crisis = false;
  bool _fromNeura = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _profileEpoch = _profiles.epoch;
    _profileMode = _profiles.enabled;
    WidgetsBinding.instance.addObserver(this);
    _profiles.addListener(_checkProfile);
    CompanionPrivacy.active.addListener(_restart);
    NeuraErrorPipeline.instance.fatalError.addListener(_restart);
    SafeBoot.instance.safeMode.addListener(_restart);
    SafeBoot.instance.restartRequired.addListener(_restart);
  }

  @override
  void dispose() {
    _epoch++;
    _cancelPending();
    WidgetsBinding.instance.removeObserver(this);
    _profiles.removeListener(_checkProfile);
    CompanionPrivacy.active.removeListener(_restart);
    NeuraErrorPipeline.instance.fatalError.removeListener(_restart);
    SafeBoot.instance.safeMode.removeListener(_restart);
    SafeBoot.instance.restartRequired.removeListener(_restart);
    _answer.dispose();
    super.dispose();
  }

  /// Safe Mode drops the draft, like the mood check-in.
  void _restart() {
    if (!mounted) return;
    _epoch++;
    _cancelPending();
    setState(() {
      _answer.clear();
      _mood = 5;
      _step = _Step.mood;
      _reflection = '';
      _crisis = false;
      _fromNeura = false;
    });
  }

  String get _words => _answer.text.trim();

  Future<void> _reflect() async {
    if (_step != _Step.followUp || _pending != null) return;
    final epoch = ++_epoch;
    final mood = _mood;
    final words = _words;
    if (GuidedCheckIn.needsCrisisSupport(words)) {
      setState(() {
        _crisis = true;
        _fromNeura = false;
        _reflection = GuidedCheckIn.crisisReflection;
        _step = _Step.done;
      });
      return;
    }
    setState(() => _step = _Step.reflecting);
    final cancel = _pending = NeuraGenerationCancel('guided-$epoch');
    String? written;
    final timer = Timer(const Duration(seconds: 45), cancel.cancel);
    try {
      const system = GuidedCheckIn.reflectionSystem;
      final prompt = GuidedCheckIn.reflectionPrompt(mood, words);
      written = await Future.any<String?>([
        widget.reflectWithCancel?.call(system, prompt, cancel) ??
            widget.reflect?.call(system, prompt) ??
            NeuraAiService.instance.offlineNote(
              system,
              prompt,
              cancellation: cancel,
            ),
        cancel.whenCancelled.then<String?>((_) => null),
      ]);
    } catch (_) {
      cancel.cancel();
    } finally {
      timer.cancel();
      if (identical(_pending, cancel)) _pending = null;
    }
    if (!mounted || epoch != _epoch) return;
    final text = cancel.isCancelled ? '' : (written?.trim() ?? '');
    setState(() {
      _crisis = false;
      _fromNeura = text.isNotEmpty;
      _reflection = text.isNotEmpty
          ? text
          : GuidedCheckIn.fallbackReflection(mood, words);
      _step = _Step.done;
    });
  }

  WellnessPractice? _practice() {
    final id = GuidedCheckIn.practiceFor(_mood, _words);
    for (final group in wellnessPracticeGroups) {
      for (final practice in group.practices) {
        if (practice.id == id) return practice;
      }
    }
    return null;
  }

  void _openPractice(WellnessPractice practice) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: widget.practiceBuilder?.call(practice.id) ?? practice.builder,
      settings: RouteSettings(name: '/practices/${practice.id}'),
    ));
  }

  void _save() {
    final mood = _mood;
    final note = _words;
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) =>
          widget.saveBuilder?.call(mood, note) ??
          MoodCheckInScreen(initialMood: mood, initialNote: note),
      settings: const RouteSettings(name: '/care/mood-check-in'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Check in with Neura')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: switch (_step) {
                _Step.mood => _moodStep(context),
                _Step.followUp => _followUpStep(context),
                _Step.reflecting => _reflectingStep(context),
                _Step.done => _doneStep(context),
              },
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _moodStep(BuildContext context) => <Widget>[
        Text(GuidedCheckIn.firstQuestion,
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text('$_mood out of 10 (0 very low, 10 very good)'),
        Slider(
          key: const ValueKey<String>('guided-check-in-mood'),
          value: _mood.toDouble(),
          min: 0,
          max: 10,
          divisions: 10,
          label: 'Mood $_mood out of 10',
          onChanged: (value) => setState(() => _mood = value.round()),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => setState(() => _step = _Step.followUp),
          child: const Text('Next'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Nothing is saved unless you choose to save at the end.',
          textAlign: TextAlign.center,
        ),
      ];

  List<Widget> _followUpStep(BuildContext context) => <Widget>[
        Text(GuidedCheckIn.followUpQuestion(_mood),
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey<String>('guided-check-in-answer'),
          controller: _answer,
          maxLines: 4,
          maxLength: GuidedCheckIn.maxAnswerLength,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'A few words (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _reflect, child: const Text('Next')),
        TextButton(
          onPressed: () => setState(() => _step = _Step.mood),
          child: const Text('Back'),
        ),
      ];

  List<Widget> _reflectingStep(BuildContext context) => const <Widget>[
        SizedBox(height: 40),
        Center(child: CircularProgressIndicator()),
        SizedBox(height: 16),
        Text('Neura is thinking about what you said…',
            textAlign: TextAlign.center),
      ];

  List<Widget> _doneStep(BuildContext context) {
    final theme = Theme.of(context);
    final practice = _practice();
    return <Widget>[
      Semantics(
        liveRegion: true,
        child: Text(
          _reflection,
          key: const ValueKey<String>('guided-check-in-reflection'),
          style: theme.textTheme.titleLarge,
        ),
      ),
      if (_fromNeura) ...<Widget>[
        const SizedBox(height: 4),
        Text('Written by Neura’s AI on this device.',
            style: theme.textTheme.bodySmall),
      ],
      if (_crisis) ...<Widget>[
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => openUrgentHumanSupport(context),
          icon: const Icon(Icons.support_agent),
          label: const Text('Get help now'),
        ),
      ],
      if (practice != null) ...<Widget>[
        const SizedBox(height: 20),
        Text('One thing you could try', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          key: ValueKey<String>('guided-check-in-practice-${practice.id}'),
          child: ListTile(
            leading: Icon(practice.icon),
            title: Text(practice.title),
            subtitle: Text('${practice.detail} · ${practice.minutes}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openPractice(practice),
          ),
        ),
      ],
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: _save,
        icon: const Icon(Icons.save_outlined),
        label: const Text('Save this check-in'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done without saving'),
      ),
    ];
  }
}
