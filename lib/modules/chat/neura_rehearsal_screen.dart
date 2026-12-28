import '../../companion_tools/companion_locale.dart';
import 'dart:async';
import '../../companion_tools/companion_privacy.dart';
import '../../profiles/local_profile_service.dart';
import '../../reliability/safe_boot.dart';
import '../../services/neura_generation_cancel.dart';
import '../../teaching/teach_neura_screen.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../relationships/services/crisis_text_scan.dart';
import '../../services/neura_ai_service.dart';
import '../../services/neura_rehearsal.dart';
import '../../widgets/neura_cloud_request_preview.dart';

/// Practise a hard conversation: Neura plays the other person, then steps
/// out of the role with gentle feedback. Nothing here is saved; closing the
/// screen forgets the practice.
class NeuraRehearsalScreen extends StatefulWidget {
  const NeuraRehearsalScreen({
    super.key,
    required this.localOllama,
    this.aiService,
  });

  /// Practise on this computer (Ollama) instead of the cloud provider.
  final bool localOllama;
  final NeuraAiService? aiService;

  @override
  State<NeuraRehearsalScreen> createState() => _NeuraRehearsalScreenState();
}

class _NeuraRehearsalScreenState extends State<NeuraRehearsalScreen>
    with WidgetsBindingObserver {
  final _who = TextEditingController();
  final _goal = TextEditingController();
  final _message = TextEditingController();
  final _scroll = ScrollController();
  var _reaction = NeuraRehearsalReaction.guarded;
  NeuraRehearsal? _rehearsal;
  final _lines = <NeuraRehearsalLine>[];
  String? _feedback;
  bool _busy = false;
  bool _stopped = false;
  bool _guided = false;
  bool _choosingSetup = false;
  static const _scenarios = {
    'Job interview': (
      'An interviewer',
      'Explain my experience and ask about the role.'
    ),
    'Appointment': (
      'The person at my appointment',
      'Explain my questions clearly and ask what happens next.'
    ),
    'Difficult conversation': (
      'Someone I know',
      'Say what I need clearly and listen to their perspective.'
    ),
  };
  bool get _localModelSupported =>
      widget.aiService != null ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);
  int _epoch = 0;
  bool _foreground = true;
  Route<dynamic>? _route;
  NeuraGenerationCancel? _cancel;
  bool get _allowed =>
      mounted &&
      _foreground &&
      _route?.isCurrent == true &&
      !CompanionPrivacy.active.value &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !LocalProfileService.instance.enabled;

  void _localeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    CompanionLocale.changes.addListener(_localeChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _guided = widget.localOllama && !_localModelSupported;
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_boundary);
    SafeBoot.instance.restartRequired.addListener(_boundary);
    LocalProfileService.instance.addListener(_boundary);
    CompanionPrivacy.active.addListener(_boundary);
    teachNeuraRouteObserver.addListener(_topChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _topChanged(Route<dynamic> top) {
    if (_choosingSetup && top is PopupRoute && _rehearsal == null) return;
    if (_route != null && !identical(_route, top)) _clearPrivatePractice();
  }

  void _boundary() {
    if (!_allowed) {
      _clearPrivatePractice();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _clearPrivatePractice() {
    _epoch++;
    _cancel?.cancel();
    _lines.clear();
    _who.clear();
    _goal.clear();
    _message.clear();
    _rehearsal = null;
    _feedback = null;
    _busy = false;
    _stopped = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _clearPrivatePractice();
    if (mounted) setState(() {});
  }

  void _stop() {
    _epoch++;
    _cancel?.cancel();
    setState(() {
      _busy = false;
      _stopped = true;
    });
  }

  NeuraAiService get _ai => widget.aiService ?? NeuraAiService.instance;

  @override
  void dispose() {
    _epoch++;
    _cancel?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_boundary);
    SafeBoot.instance.restartRequired.removeListener(_boundary);
    LocalProfileService.instance.removeListener(_boundary);
    CompanionPrivacy.active.removeListener(_boundary);
    teachNeuraRouteObserver.removeListener(_topChanged);
    _who.dispose();
    _goal.dispose();
    _message.dispose();
    _scroll.dispose();
    CompanionLocale.changes.removeListener(_localeChanged);
    super.dispose();
  }

  int _turnSerial = 0;

  int get _userTurns => _lines.where((line) => line.fromUser).length;

  void _start() {
    if (!_allowed) return;
    try {
      setState(() {
        _rehearsal = NeuraRehearsal(
          who: _who.text,
          goal: _goal.text,
          reaction: _reaction,
        );
      });
    } on ArgumentError catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ct("{p0}", {"p0": error.message}))));
    }
  }

  Future<NeuraRehearsalTurn?> _turn(
    String system,
    List<Map<String, String>> messages,
  ) async {
    if (!_allowed) return null;
    if (_guided) {
      if (CrisisTextScan.of(messages.last['content'] ?? '').crisis) {
        return NeuraRehearsalTurn(
            ct('Let’s pause the practice. You can open guided support from chat if that would help.'),
            blocked: true);
      }
      if (system.startsWith('You are Neura')) {
        return NeuraRehearsalTurn(ct(
            'Use these self-review questions: Did I say what I need clearly? Did I make room for a question? What one sentence would I change before the real conversation?'));
      }
      const prompts = [
        'What would you like the other person to understand?',
        'What might they ask you next? Practise answering that question.',
        'Try stating one concrete next step you could agree on.'
      ];
      return NeuraRehearsalTurn(ct(prompts[(_userTurns - 1) % prompts.length]));
    }
    final cancel = NeuraGenerationCancel('practice-${++_turnSerial}');
    _cancel = cancel;
    try {
      return await _ai.rehearsalTurn(
        system: '$system\nReply in ${CompanionLocale.language.englishName}.',
        messages: messages,
        localOllama: widget.localOllama,
        cancellation: cancel,
        requestCloudApproval: (preview) => mounted
            ? showNeuraCloudRequestPreview(context, preview)
            : Future.value(false),
      );
    } catch (error) {
      if (_allowed && !cancel.isCancelled) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(widget.localOllama
              ? ct(
                  "Offline practice is unavailable. Check that Ollama is open.")
              : ct("Practice reply unavailable: {p0}", {"p0": error})),
        ));
      }
      return null;
    }
  }

  Future<void> _say() async {
    final rehearsal = _rehearsal;
    final text = _message.text.trim();
    if (!_allowed || rehearsal == null || text.isEmpty || _busy || _stopped) {
      return;
    }
    final epoch = _epoch;
    setState(() {
      _lines.add(NeuraRehearsalLine(fromUser: true, text: text));
      _message.clear();
      _busy = true;
    });
    _scrollToEnd();
    // Real distress is not something to rehearse past.
    if (CrisisTextScan.of(text).crisis) {
      setState(() => _stopped = true);
    }
    final turn = await _turn(
      rehearsal.characterPrompt,
      rehearsal.characterMessages(_lines),
    );
    if (!_allowed || epoch != _epoch) return;
    setState(() {
      _busy = false;
      if (turn == null) return;
      _lines.add(NeuraRehearsalLine(fromUser: false, text: turn.text));
      if (turn.blocked) _stopped = true;
    });
    _scrollToEnd();
  }

  Future<void> _finish() async {
    final rehearsal = _rehearsal;
    if (!_allowed || rehearsal == null || _busy || _userTurns == 0) return;
    final epoch = _epoch;
    setState(() => _busy = true);
    final turn = await _turn(
      'You are Neura, a warm and encouraging companion.',
      [
        {'role': 'user', 'content': rehearsal.feedbackPrompt(_lines)},
      ],
    );
    if (!_allowed || epoch != _epoch) return;
    setState(() {
      _busy = false;
      if (turn != null) {
        _feedback = turn.text;
        _stopped = true;
      }
    });
    _scrollToEnd();
  }

  void _restart() => setState(() {
        _epoch++;
        _cancel?.cancel();
        _lines.clear();
        _feedback = null;
        _stopped = false;
      });

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rehearsal = _rehearsal;
    return Scaffold(
      appBar: AppBar(
        title: Text(ct("Practice Room")),
        actions: [
          const CompanionLanguagePicker(),
          if (rehearsal == null)
            PopupMenuButton<String>(
                tooltip: ct("Practice scenario"),
                icon: const Icon(Icons.assignment_ind_outlined),
                onOpened: () => _choosingSetup = true,
                onCanceled: () => _choosingSetup = false,
                onSelected: (name) {
                  _choosingSetup = false;
                  final scenario = _scenarios[name]!;
                  setState(() {
                    _who.text = ct(scenario.$1);
                    _goal.text = ct(scenario.$2);
                  });
                },
                itemBuilder: (_) => [
                      for (final name in _scenarios.keys)
                        PopupMenuItem(value: name, child: Text(ct(name)))
                    ]),
          if (rehearsal == null && widget.localOllama)
            PopupMenuButton<bool>(
                tooltip: ct("Practice engine"),
                icon: const Icon(Icons.offline_bolt_outlined),
                onOpened: () => _choosingSetup = true,
                onCanceled: () => _choosingSetup = false,
                onSelected: (guided) {
                  _choosingSetup = false;
                  setState(() => _guided = guided);
                },
                itemBuilder: (_) => [
                      PopupMenuItem(
                          value: true,
                          child: Text(ct("Guided prompts — no model"))),
                      PopupMenuItem(
                          value: false,
                          enabled: _localModelSupported,
                          child: Text(ct("Installed local model"))),
                    ]),
          if (_busy || (rehearsal != null && !_stopped))
            IconButton(
                tooltip: ct("Stop practice immediately"),
                onPressed: _stop,
                icon: const Icon(Icons.stop_circle_outlined)),
          if (rehearsal != null)
            TextButton(
              onPressed: _busy || _userTurns == 0 || _feedback != null
                  ? null
                  : _finish,
              child: Text(ct("How did I do?")),
            ),
        ],
      ),
      body: SafeArea(
        child: !_allowed
            ? Center(
                child: Text(ct(
                    "Practice is paused. Return outside Safe Mode and profile sessions.")))
            : rehearsal == null
                ? KeyedSubtree(key: ValueKey(_epoch), child: _setup(context))
                : _practice(rehearsal),
      ),
    );
  }

  Widget _setup(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            ct("Practise what you want to say. I'll play the other person, then tell you what went well. Nothing here is saved."),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('rehearsal-who'),
            controller: _who,
            maxLength: NeuraRehearsal.maxWhoLength,
            decoration: InputDecoration(
              labelText: ct("Who is the talk with?"),
              hintText: ct("My manager, my brother, my landlord…"),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('rehearsal-goal'),
            controller: _goal,
            maxLength: NeuraRehearsal.maxGoalLength,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: ct("What do you want to say or ask?"),
              hintText: ct("I need to ask for a day off for my mental health."),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Text(ct("How might they react?"),
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<NeuraRehearsalReaction>(
            segments: [
              for (final reaction in NeuraRehearsalReaction.values)
                ButtonSegment(value: reaction, label: Text(ct(reaction.label))),
            ],
            selected: {_reaction},
            onSelectionChanged: (value) =>
                setState(() => _reaction = value.single),
          ),
          const SizedBox(height: 8),
          Text(
            _guided
                ? ct(
                    "Guided prompts — no model. Practise with questions and self-review on this device.")
                : widget.localOllama
                    ? ct("Runs on this computer with Ollama.")
                    : ct("Uses your cloud provider; each request asks first."),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('rehearsal-start'),
            onPressed: _start,
            icon: const Icon(Icons.record_voice_over_outlined),
            label: Text(ct("Start practising")),
          ),
        ],
      );

  Widget _practice(NeuraRehearsal rehearsal) {
    final theme = Theme.of(context);
    final atLimit = _userTurns >= NeuraRehearsal.maxTurns;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            ct("Practising with {p0}. Start whenever you are ready.",
                {"p0": rehearsal.who}),
            style: theme.textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            children: [
              for (final line in _lines)
                Align(
                  alignment: line.fromUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints(maxWidth: 520),
                    decoration: BoxDecoration(
                      color: line.fromUser
                          ? theme.colorScheme.primaryContainer
                          : theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          line.fromUser
                              ? ct("You")
                              : _guided
                                  ? ct("Practice prompt")
                                  : rehearsal.who,
                          style: theme.textTheme.labelSmall,
                        ),
                        const SizedBox(height: 2),
                        SelectableText(line.text),
                      ],
                    ),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_feedback != null)
                Card(
                  margin: const EdgeInsets.only(top: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            _guided
                                ? ct("Self-review prompts")
                                : ct("From Neura"),
                            style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        SelectableText(_feedback!),
                      ],
                    ),
                  ),
                ),
              if (_stopped)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(spacing: 8, children: [
                    OutlinedButton(
                      onPressed: _busy ? null : _restart,
                      child: Text(ct("Practise again")),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _rehearsal = null),
                      child: Text(ct("Change the setup")),
                    ),
                  ]),
                ),
            ],
          ),
        ),
        if (!_stopped)
          Padding(
            padding: const EdgeInsets.all(12),
            child: atLimit
                ? FilledButton(
                    onPressed: _busy ? null : _finish,
                    child: Text(ct("That was a good practice. How did I do?")),
                  )
                : Row(children: [
                    Expanded(
                      child: TextField(
                        key: const Key('rehearsal-message'),
                        controller: _message,
                        enabled: !_busy,
                        onSubmitted: (_) => _say(),
                        decoration: InputDecoration(
                          hintText:
                              ct("Say it to {p0}…", {"p0": rehearsal.who}),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _busy ? null : _say,
                      icon: const Icon(Icons.send),
                      tooltip: ct("Send"),
                    ),
                  ]),
          ),
      ],
    );
  }
}
