import 'companion_home_scene_editor.dart';
import 'companion_care_screen.dart';
import 'companion_locale.dart';
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../modules/chat/neura_chat_screen.dart';
import '../modules/chat/neura_rehearsal_screen.dart';
import '../modules/memory/memory_screen.dart';
import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../services/neura_ai_service.dart';
import '../services/neura_companion_presence.dart';
import '../services/neura_generation_cancel.dart';
import '../services/neura_selected_context.dart';
import '../teaching/teach_neura_screen.dart';
import 'companion_performance.dart';
import 'companion_privacy.dart';
import 'companion_tools_models.dart';
import 'companion_tools_service.dart';

enum CompanionTool {
  routines,
  hearing,
  practice,
  paperwork,
  decisions,
  bookmarks,
  memory,
  privacy,
  home,
  performance
}

extension CompanionToolLabel on CompanionTool {
  String get title => ct(switch (this) {
        CompanionTool.routines => 'Teach Neura My Way',
        CompanionTool.hearing => 'Hear Me Right',
        CompanionTool.practice => 'Practice Room',
        CompanionTool.paperwork => 'Paperwork Companion',
        CompanionTool.decisions => 'Decision Desk',
        CompanionTool.bookmarks => 'Pick Up Where We Left Off',
        CompanionTool.memory => 'Why Do You Remember That?',
        CompanionTool.privacy => 'Someone’s Here Mode',
        CompanionTool.home => 'Home Scene Rehearsal',
        CompanionTool.performance => 'Smooth on My Device',
      });
  String get description => ct(switch (this) {
        CompanionTool.routines =>
          'Write, edit and follow your own step-by-step routines.',
        CompanionTool.hearing =>
          'Correct what she heard without saying it all again.',
        CompanionTool.practice =>
          'Practise an interview, appointment or difficult conversation locally.',
        CompanionTool.paperwork =>
          'Read selected text, check source lines and make a checklist.',
        CompanionTool.decisions =>
          'Compare choices using your priorities and unknowns.',
        CompanionTool.bookmarks =>
          'Save a reviewed next step and resume it after restarting.',
        CompanionTool.memory =>
          'See sources and dates; correct, retire or forget a note.',
        CompanionTool.privacy =>
          'Hide personal content and pause voice with one tap.',
        CompanionTool.home =>
          'Try lighting, curtains and a temperature target virtually.',
        CompanionTool.performance =>
          'Keep decorative animation light during busy work.',
      });
  IconData get icon => switch (this) {
        CompanionTool.routines => Icons.school_outlined,
        CompanionTool.hearing => Icons.hearing,
        CompanionTool.practice => Icons.record_voice_over_outlined,
        CompanionTool.paperwork => Icons.description_outlined,
        CompanionTool.decisions => Icons.balance,
        CompanionTool.bookmarks => Icons.bookmarks_outlined,
        CompanionTool.memory => Icons.history,
        CompanionTool.privacy => Icons.privacy_tip_outlined,
        CompanionTool.home => Icons.home_outlined,
        CompanionTool.performance => Icons.speed,
      };
}

/// All tools are reachable from the dashboard and chat. Persisted content is
/// authored/reviewed explicitly; transient documents never enter the store.
class CompanionToolsScreen extends StatefulWidget {
  const CompanionToolsScreen(
      {super.key,
      this.tool,
      this.service,
      this.aiService,
      this.draftProgress,
      this.routine,
      this.routineProposal,
      this.linkedHomeAction});
  final CompanionTool? tool;
  final CompanionToolsService? service;
  final NeuraAiService? aiService;
  final String? draftProgress, linkedHomeAction;
  final CompanionRoutine? routine, routineProposal;
  @override
  State<CompanionToolsScreen> createState() => _CompanionToolsScreenState();
}

class _CompanionToolsScreenState extends State<CompanionToolsScreen>
    with WidgetsBindingObserver {
  late final CompanionToolsService _service;
  final _name = TextEditingController(), _phrase = TextEditingController();
  final _body = TextEditingController(), _next = TextEditingController();
  final _other = TextEditingController(), _unknowns = TextEditingController();
  String? _editingId, _notice, _explanation;
  CompanionRoutine? _running;
  int _step = 0, _epoch = 0;
  CompanionDocument? _document;
  CompanionDecision? _decision;
  final _checkedLines = <int>{};
  bool _working = false, _foreground = true;
  NeuraGenerationCancel? _cancel;
  Route<dynamic>? _route;
  NeuraAiService get _ai => widget.aiService ?? NeuraAiService.instance;
  bool get _allowed =>
      mounted &&
      _foreground &&
      _route?.isCurrent == true &&
      !LocalProfileService.instance.enabled &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !CompanionPrivacy.active.value;
  bool get _savedTool => {
        CompanionTool.routines,
        CompanionTool.bookmarks,
        CompanionTool.decisions
      }.contains(widget.tool);

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _service = widget.service ?? CompanionToolsService.instance;
    _service.addListener(_changed);
    CompanionLocale.changes.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_safetyChanged);
    SafeBoot.instance.restartRequired.addListener(_safetyChanged);
    LocalProfileService.instance.addListener(_safetyChanged);
    CompanionPrivacy.active.addListener(_safetyChanged);
    teachNeuraRouteObserver.addListener(_topChanged);
    _body.text = widget.draftProgress ?? '';
    _running = widget.routine;
    final proposal = widget.routineProposal;
    if (proposal != null) {
      _name.text = proposal.name;
      _phrase.text = proposal.phrase;
      _body.text = proposal.steps.join('\n');
      _notice =
          'Draft from your teaching request. Review and edit each step, then choose Save to keep it.';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_savedTool && _allowed) unawaited(_load());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _clearDrafts() {
    _epoch++;
    _cancel?.cancel();
    _cancel = null;
    for (final c in [_name, _phrase, _body, _next, _other, _unknowns]) {
      c.clear();
    }
    _editingId = _explanation = null;
    _running = null;
    _document = null;
    _decision = null;
    _checkedLines.clear();
    _working = false;
  }

  void _topChanged(Route<dynamic> top) {
    if (_route == null || identical(_route, top)) return;
    _clearDrafts();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _safetyChanged() {
    if (!_allowed) _clearDrafts();
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _clearDrafts();
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    if (!_allowed || _service.busy) return;
    final epoch = _epoch;
    try {
      await _service.load(current: () => _allowed && epoch == _epoch);
      if (_allowed && epoch == _epoch && widget.routineProposal == null) {
        setState(() => _notice = null);
      }
    } catch (_) {
      if (_allowed) {
        setState(() => _notice =
            'Saved tools could not be reviewed. Nothing was replaced.');
      }
    }
  }

  Future<void> _save(Future<void> Function(CompanionToolsPermit) action) async {
    if (!_allowed || _service.busy || !_service.loaded) return;
    final epoch = _epoch;
    try {
      final p = _service.beginChange(
          directUserGesture: true, current: () => _allowed && epoch == _epoch);
      await action(p);
      if (_allowed && epoch == _epoch) {
        setState(() {
          _notice = 'Saved, encrypted on this device.';
          _editingId = null;
        });
      }
    } on FormatException catch (error) {
      if (_allowed) setState(() => _notice = error.message);
    } catch (_) {
      if (_allowed) {
        setState(() => _notice =
            'The save was not confirmed. Review saved tools before retrying.');
      }
    }
  }

  Future<void> _remove(String kind, String id) =>
      _save((p) => _service.remove(p, kind, id));

  void _open(CompanionTool tool) {
    final Widget screen = switch (tool) {
      CompanionTool.practice =>
        NeuraRehearsalScreen(localOllama: true, aiService: widget.aiService),
      CompanionTool.memory => const MemoryScreen(),
      _ => CompanionToolsScreen(
          tool: tool, service: _service, aiService: widget.aiService),
    };
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        settings: RouteSettings(name: '/companion-tools/${tool.name}'),
        builder: (_) => screen)));
  }

  Widget _field(TextEditingController controller, String label,
          {int max = 1000, int lines = 1}) =>
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
              key: ValueKey('tool-editor-$label-$_epoch'),
              controller: controller,
              enabled: _allowed && !_working && !_service.busy,
              maxLength: max,
              minLines: lines,
              maxLines: lines == 1 ? 1 : lines + 2,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(
                  labelText: ct(label), border: const OutlineInputBorder())));
  Widget _button(String label, VoidCallback action, {bool saved = false}) =>
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: FilledButton(
              onPressed: _allowed &&
                      !_working &&
                      (!saved || (_service.loaded && !_service.busy))
                  ? action
                  : null,
              child: Text(ct(label))));

  List<Widget> _routines() => [
        Text(ct(
            "Write a routine here, or say in chat: Neura, when I say help me wind down, guide me through put the book away then choose tomorrow’s first task. Review the draft before saving. Steps guide you; device changes need separate approval.")),
        for (final routine in _service.data.routines)
          Card(
              child: Column(children: [
            ListTile(
                title: Text(routine.name),
                subtitle: Text(ct("“Neura, {p0}”", {"p0": routine.phrase})),
                onTap: () => setState(() {
                      _running = routine;
                      _step = 0;
                    })),
            Wrap(spacing: 8, children: [
              TextButton(
                  onPressed: () => setState(() {
                        _editingId = routine.id;
                        _name.text = routine.name;
                        _phrase.text = routine.phrase;
                        _body.text = routine.steps.join('\n');
                      }),
                  child: Text(ct("Edit routine"))),
              TextButton(
                  onPressed: () => unawaited(_remove('routine', routine.id)),
                  child: Text(ct("Delete routine"))),
            ]),
          ])),
        if (_running case final routine?)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Text(routine.name,
                        style: Theme.of(context).textTheme.titleLarge),
                    Text(ct("Step {p0} of {p1}",
                        {"p0": _step + 1, "p1": routine.steps.length})),
                    const SizedBox(height: 12),
                    Text(routine.steps[_step]),
                    Wrap(spacing: 8, children: [
                      if (_step > 0)
                        TextButton(
                            onPressed: () => setState(() => _step--),
                            child: Text(ct("Previous step"))),
                      FilledButton(
                          onPressed: () => setState(() {
                                if (_step + 1 == routine.steps.length) {
                                  _running = null;
                                  _notice = 'Routine finished. Nice work.';
                                } else {
                                  _step++;
                                }
                              }),
                          child: Text(_step + 1 == routine.steps.length
                              ? ct("Finish routine")
                              : ct("Next step"))),
                      TextButton(
                          onPressed: () => setState(() => _running = null),
                          child: Text(ct("Stop routine"))),
                    ]),
                  ]))),
        _field(_name, 'Routine name', max: 80),
        _field(_phrase, 'Phrase after “Neura,”', max: 100),
        _field(_body, 'Steps — one per line, up to 12', max: 3600, lines: 4),
        _button(
            _editingId == null
                ? 'Save routine on this device'
                : 'Save reviewed routine changes',
            () => unawaited(_save((p) => _service.saveRoutine(
                p,
                CompanionRoutine(
                    id: _editingId ?? const Uuid().v4(),
                    name: _name.text,
                    phrase: _phrase.text,
                    steps: _body.text
                        .split('\n')
                        .where((s) => s.trim().isNotEmpty)
                        .toList(),
                    updatedAt: DateTime.now())))),
            saved: true),
        Text(ct(
            "Opening this list reviews saved routines. While that review remains available, an exact addressed phrase in chat opens the steps. No action is executed from a routine phrase.")),
      ];

  List<Widget> _hearing() => [
        Text(ct(
            "In chat, tap “That’s not what I meant” to stop the reply and restore the last spoken sentence for editing. Sending the correction starts a new turn; it never repeats a device action.")),
        _field(_body, 'What Neura heard', lines: 3),
        _field(_next, 'What I meant', lines: 3),
        _button(
            'Compare the correction',
            () => setState(() => _explanation = ct(
                'Heard: {heard}\nCorrected: {corrected}',
                {'heard': _body.text.trim(), 'corrected': _next.text.trim()}))),
        if (_explanation != null) SelectableText(_explanation!),
        _button('Use corrected draft in chat', () {
          final text = _next.text.trim();
          if (text.isEmpty) return;
          unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => NeuraChatScreen(initialDraft: text))));
        }),
        Text(ct(
            "You review and send the draft yourself. Chat can separately offer to remember a short corrected phrase after you send it.")),
      ];

  Future<void> _pickDocument() async {
    try {
      final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: NeuraSelectedContext.extensions);
      if (file == null || !_allowed) return;
      final epoch = _epoch;
      final bytes = <int>[];
      await for (final chunk in file.readAsByteStream()) {
        if (!_allowed || epoch != _epoch) return;
        if (bytes.length + chunk.length > NeuraSelectedContext.maxBytes) {
          throw const FormatException('Use a text document up to 32 KB.');
        }
        bytes.addAll(chunk);
      }
      final selected = NeuraSelectedContext.fromBytes(file.name, bytes);
      if (!_allowed || epoch != _epoch) return;
      setState(() {
        _name.text = selected.name;
        _body.text = selected.text;
        _reviewDocument();
      });
    } catch (_) {
      if (_allowed) {
        setState(() => _notice =
            'Could not read that file. Choose UTF-8 TXT, MD, CSV or JSON up to 32 KB.');
      }
    }
  }

  void _reviewDocument() {
    try {
      final document = CompanionDocument(_body.text,
          name: _name.text.trim().isEmpty ? 'Pasted document' : _name.text);
      setState(() {
        _document = document;
        _checkedLines.clear();
        _explanation = null;
        _notice = null;
      });
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
    }
  }

  Future<void> _explainDocument() async {
    final document = _document;
    if (!_allowed || _working || document == null) return;
    if (utf8.encode(document.localPrompt).length > 6000) {
      setState(() => _notice =
          'Select a shorter excerpt for the local model. The full source and checklist remain available.');
      return;
    }
    final cancel = NeuraGenerationCancel(const Uuid().v4());
    final epoch = _epoch;
    _cancel = cancel;
    setState(() => _working = true);
    try {
      final result = await _ai.rehearsalTurn(
          system:
              'You are Neura. Explain selected text cautiously. No tools, actions, memories or cloud access. Reply in ${CompanionLocale.language.englishName}.',
          messages: [
            {'role': 'user', 'content': document.localPrompt}
          ],
          localOllama: true,
          cancellation: cancel);
      if (_allowed && epoch == _epoch && !cancel.isCancelled) {
        setState(() => _explanation = result.text);
      }
    } catch (_) {
      if (_allowed && epoch == _epoch && !cancel.isCancelled) {
        setState(() => _notice =
            'The installed local model is unavailable. Source review and checklists still work. No cloud request was made.');
      }
    } finally {
      if (identical(_cancel, cancel)) {
        _cancel = null;
        if (mounted && epoch == _epoch) setState(() => _working = false);
      }
    }
  }

  List<Widget> _paperwork() => [
        Text(ct(
            "Open a text document or paste a letter, bill or form. Source content stays in this session. PDF/image files need their text copied here first.")),
        _button('Choose a text document', () => unawaited(_pickDocument())),
        _field(_name, 'Document name', max: 160),
        _field(_body, 'Document text', max: 32768, lines: 6),
        _button('Review source and build checklist', _reviewDocument),
        if (_document case final document?) ...[
          Text(ct("Dates and amounts found in {p0}", {"p0": document.name}),
              style: Theme.of(context).textTheme.titleMedium),
          Text(ct(
              "These are source matches, not verified deadlines. Date order and currency remain as written.")),
          if (document.datesAndAmounts.isEmpty)
            Text(ct("No dates or amounts matched.")),
          for (final line in document.datesAndAmounts)
            SelectableText(
                ct("[L{p0}] {p1}", {"p0": line.number, "p1": line.text})),
          const SizedBox(height: 12),
          Text(ct("Review these suggested checklist items")),
          for (final line in document.suggestedChecks)
            CheckboxListTile(
                title: Text(line.text),
                subtitle: Text(ct("Source line {p0}", {"p0": line.number})),
                value: _checkedLines.contains(line.number),
                onChanged: (value) => setState(() {
                      if (value == true) {
                        _checkedLines.add(line.number);
                      } else {
                        _checkedLines.remove(line.number);
                      }
                    })),
          ExpansionTile(
              title: Text(ct("Show original source with line numbers")),
              children: [
                for (final line in document.lines)
                  SelectableText(
                      ct("[L{p0}] {p1}", {"p0": line.number, "p1": line.text})),
              ]),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            _button('Explain with my installed local model',
                () => unawaited(_explainDocument())),
          if (_working)
            TextButton(
                onPressed: () {
                  _cancel?.cancel();
                  setState(() => _working = false);
                },
                child: Text(ct("Stop explanation"))),
          if (_explanation != null) ...[
            Text(ct(
                "Generated explanation — check every statement against the source.")),
            SelectableText(_explanation!),
          ],
          _button(
              'Discard document and checklist',
              () => setState(() {
                    _body.clear();
                    _name.clear();
                    _document = null;
                    _explanation = null;
                    _checkedLines.clear();
                  })),
        ],
      ];

  void _buildDecision() {
    try {
      final options =
          _body.text.split('\n').where((s) => s.trim().isNotEmpty).toList();
      final criteria = _other.text
          .split('\n')
          .where((s) => s.trim().isNotEmpty)
          .map((s) => CompanionCriterion(s, 3))
          .toList();
      setState(() {
        _decision = CompanionDecision(
            id: _editingId ?? const Uuid().v4(),
            question: _name.text,
            options: options,
            criteria: criteria,
            ratings: [
              for (final _ in options) List<int?>.filled(criteria.length, null)
            ],
            unknowns: _unknowns.text);
        _notice = null;
      });
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
    }
  }

  void _rate(int option, int criterion, int? rating) {
    final d = _decision!;
    final ratings = [
      for (final row in d.ratings) [...row]
    ];
    ratings[option][criterion] = rating;
    setState(() => _decision = CompanionDecision(
        id: d.id,
        question: d.question,
        options: d.options,
        criteria: d.criteria,
        ratings: ratings,
        unknowns: _unknowns.text));
  }

  void _weight(int criterion, int weight) {
    final d = _decision!;
    final criteria = [...d.criteria];
    criteria[criterion] = CompanionCriterion(criteria[criterion].label, weight);
    setState(() => _decision = CompanionDecision(
        id: d.id,
        question: d.question,
        options: d.options,
        criteria: criteria,
        ratings: d.ratings,
        unknowns: _unknowns.text));
  }

  Widget _ratingMenu(CompanionDecision decision, int option, int criterion) {
    final epoch = _epoch;
    void choose(int? value) {
      if (!_allowed ||
          _working ||
          _service.busy ||
          epoch != _epoch ||
          !identical(_decision, decision)) {
        return;
      }
      _rate(option, criterion, value);
    }

    return Semantics(
        label:
            '${decision.options[option]}, ${decision.criteria[criterion].label}',
        child: MenuAnchor(
            consumeOutsideTap: true,
            builder: (context, controller, child) => OutlinedButton(
                onPressed: !_allowed || _working || _service.busy
                    ? null
                    : () {
                        if (controller.isOpen) {
                          controller.close();
                        } else {
                          controller.open();
                        }
                      },
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(decision.ratings[option][criterion] == null
                      ? ct('Unknown')
                      : ct('{p0} / 5',
                          {'p0': decision.ratings[option][criterion]})),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ])),
            menuChildren: [
              MenuItemButton(
                  onPressed: () => choose(null), child: Text(ct('Unknown'))),
              for (var n = 0; n <= 5; n++)
                MenuItemButton(
                    onPressed: () => choose(n),
                    child: Text(ct('{p0} / 5', {'p0': n}))),
            ]));
  }

  List<Widget> _decisions() => [
        Text(ct(
            "Your ratings drive this comparison. Higher means a better fit. Unknown ratings stay unknown; scores are not predictions.")),
        for (final d in _service.data.decisions)
          ListTile(
              title: Text(d.question),
              onTap: () => setState(() {
                    _decision = d;
                    _editingId = d.id;
                    _name.text = d.question;
                    _body.text = d.options.join('\n');
                    _other.text = d.criteria.map((c) => c.label).join('\n');
                    _unknowns.text = d.unknowns;
                  }),
              trailing: IconButton(
                  tooltip: ct("Delete decision"),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(_remove('decision', d.id)))),
        _field(_name, 'What am I deciding?', max: 300),
        _field(_body, 'Options — 2 to 4, one per line', max: 324, lines: 3),
        _field(_other, 'Priorities — 1 to 5, one per line', max: 305, lines: 3),
        _field(_unknowns, 'Questions I still need answered', lines: 2),
        _button('Build comparison', _buildDecision),
        if (_decision case final d?) ...[
          for (var c = 0; c < d.criteria.length; c++)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ct("{p0} — importance {p1}/5",
                  {"p0": d.criteria[c].label, "p1": d.criteria[c].weight})),
              Slider(
                  value: d.criteria[c].weight.toDouble(),
                  min: 1,
                  max: 5,
                  divisions: 4,
                  onChanged: (v) => _weight(c, v.round())),
            ]),
          for (var o = 0; o < d.options.length; o++)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      Text(d.options[o],
                          style: Theme.of(context).textTheme.titleMedium),
                      for (var c = 0; c < d.criteria.length; c++)
                        Row(children: [
                          Expanded(child: Text(d.criteria[c].label)),
                          _ratingMenu(d, o, c),
                        ]),
                      Text(d.score(o) == null
                          ? ct("Fill every rating to compare fairly.")
                          : ct("Weighted fit: {p0} / 5",
                              {"p0": CompanionLocale.number(d.score(o)!)})),
                    ]))),
          Text(ct(
              "Change a priority above to see how the comparison changes. You choose the outcome.")),
          _button(
              'Save this reviewed comparison',
              () => unawaited(_save((p) => _service.saveDecision(
                  p,
                  CompanionDecision(
                      id: d.id,
                      question: d.question,
                      options: d.options,
                      criteria: d.criteria,
                      ratings: d.ratings,
                      unknowns: _unknowns.text)))),
              saved: true),
        ],
      ];

  List<Widget> _bookmarks() => [
        Text(ct(
            "Save only the summary and next step you review here. Resuming opens a draft; it does not send a message, start listening or run an action.")),
        for (final b in _service.data.bookmarks)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(b.title,
                            style: Theme.of(context).textTheme.titleMedium),
                        Text(b.progress),
                        Text(ct("Next: {p0}", {"p0": b.nextStep})),
                        Text(ct("Saved {p0}",
                            {"p0": CompanionLocale.date(b.updatedAt)})),
                        Wrap(spacing: 8, children: [
                          TextButton(
                              onPressed: () => unawaited(Navigator.of(context)
                                  .push(MaterialPageRoute<void>(
                                      builder: (_) => NeuraChatScreen(
                                              initialDraft: ct(
                                                  'Continue working on: {title}\nWhere I left off: {progress}\nNext step: {next}',
                                                  {
                                                'title': b.title,
                                                'progress': b.progress,
                                                'next': b.nextStep
                                              }))))),
                              child: Text(ct("Resume as a draft"))),
                          TextButton(
                              onPressed: () => setState(() {
                                    _editingId = b.id;
                                    _name.text = b.title;
                                    _body.text = b.progress;
                                    _next.text = b.nextStep;
                                  }),
                              child: Text(ct("Edit bookmark"))),
                          TextButton(
                              onPressed: () =>
                                  unawaited(_remove('bookmark', b.id)),
                              child: Text(ct("Delete bookmark"))),
                        ]),
                      ]))),
        _field(_name, 'Task or conversation title', max: 80),
        _field(_body, 'Where I left off — review before saving', lines: 3),
        _field(_next, 'Next step', max: 500, lines: 2),
        _button(
            'Save bookmark on this device',
            () => unawaited(_save((p) => _service.saveBookmark(
                p,
                CompanionBookmark(
                    id: _editingId ?? const Uuid().v4(),
                    title: _name.text,
                    progress: _body.text,
                    nextStep: _next.text,
                    updatedAt: DateTime.now())))),
            saved: true),
      ];

  List<Widget> _home() => [
        CompanionHomeSceneEditor(
            key: ValueKey(_epoch), actionLabel: widget.linkedHomeAction)
      ];

  List<Widget> _performance() => [
        Text(ct(
            "Choose a local performance policy. Economy holds decorative avatar motion still. Automatic does that during listening/thinking or repeated slow frames.")),
        ListenableBuilder(
            listenable: CompanionPerformance.instance,
            builder: (_, __) => Column(children: [
                  Wrap(spacing: 8, children: [
                    for (final mode in CompanionPerformanceMode.values)
                      ChoiceChip(
                          label: Text(ct(switch (mode) {
                            CompanionPerformanceMode.balanced => 'Balanced',
                            CompanionPerformanceMode.automatic => 'Automatic',
                            CompanionPerformanceMode.economy => 'Economy',
                          })),
                          selected: CompanionPerformance.instance.mode == mode,
                          onSelected: (_) async {
                            if (!_allowed) return;
                            try {
                              await CompanionPerformance.instance.select(mode);
                            } catch (_) {
                              if (mounted) {
                                setState(() => _notice =
                                    'Performance choice was not saved.');
                              }
                            }
                          }),
                  ]),
                  Text(ct(CompanionPerformance.instance.reason)),
                ])),
        ValueListenableBuilder<NeuraPresenceSnapshot>(
            valueListenable: NeuraCompanionPresence.instance.state,
            builder: (_, state, __) =>
                Text(ct("Current activity: {p0}", {"p0": ct(state.label)}))),
        Text(ct(
            "This policy changes animation, not your selected model or voice. Existing memory admission and bounded speech queues remain active. Physical RAM, battery and response-time measurements are still needed on each device.")),
      ];

  @override
  Widget build(BuildContext context) {
    final tool = widget.tool;
    return Scaffold(
        appBar: AppBar(
            title: Text(tool?.title ?? ct('Companion Tools')),
            actions: const [CompanionLanguagePicker()]),
        body: SafeArea(
            child: !_allowed
                ? Center(
                    child: Text(ct(
                        "Companion tools are paused. Return in the foreground outside Safe Mode, recovery and profile sessions.")))
                : ListView(padding: const EdgeInsets.all(16), children: [
                    if (_notice != null)
                      Semantics(liveRegion: true, child: Text(ct(_notice!))),
                    if (_service.busy || _working)
                      const LinearProgressIndicator(),
                    if (_savedTool && !_service.loaded)
                      _button('Review saved tools on this device',
                          () => unawaited(_load())),
                    ...switch (tool) {
                      null => [
                          Card(
                              child: ListTile(
                                  leading: const Icon(Icons.favorite_outline),
                                  title: Text(ct('Everyday Companion')),
                                  subtitle: Text(ct(
                                      'Understanding, life chapters, follow-ups and reflection.')),
                                  onTap: () => unawaited(Navigator.of(context)
                                      .push(MaterialPageRoute<void>(
                                          builder: (_) => CompanionCareScreen(
                                              service: _service)))))),
                          for (final feature in CompanionTool.values)
                            Card(
                                child: ListTile(
                                    leading: Icon(feature.icon),
                                    title: Text(feature.title),
                                    subtitle: Text(feature.description),
                                    onTap: () => _open(feature)))
                        ],
                      CompanionTool.routines => _routines(),
                      CompanionTool.hearing => _hearing(),
                      CompanionTool.paperwork => _paperwork(),
                      CompanionTool.decisions => _decisions(),
                      CompanionTool.bookmarks => _bookmarks(),
                      CompanionTool.home => _home(),
                      CompanionTool.privacy => [
                          Text(ct(
                              "Hide the entire workspace and pause active voice. Showing it again never restarts listening.")),
                          _button('Someone’s here — hide now',
                              CompanionPrivacy.hide)
                        ],
                      CompanionTool.performance => _performance(),
                      CompanionTool.memory => [
                          _button('Review memory sources',
                              () => _open(CompanionTool.memory))
                        ],
                      CompanionTool.practice => [
                          _button('Open local practice',
                              () => _open(CompanionTool.practice))
                        ],
                    },
                  ])));
  }

  @override
  void dispose() {
    _epoch++;
    _cancel?.cancel();
    _service.removeListener(_changed);
    CompanionLocale.changes.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_safetyChanged);
    SafeBoot.instance.restartRequired.removeListener(_safetyChanged);
    LocalProfileService.instance.removeListener(_safetyChanged);
    CompanionPrivacy.active.removeListener(_safetyChanged);
    teachNeuraRouteObserver.removeListener(_topChanged);
    for (final c in [_name, _phrase, _body, _next, _other, _unknowns]) {
      c.dispose();
    }
    super.dispose();
  }
}
