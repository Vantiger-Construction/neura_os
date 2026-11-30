import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../modules/chat/neura_chat_screen.dart';
import '../modules/memory/memory_screen.dart';
import '../planning/neura_daily_plan_screen.dart';
import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../teaching/teach_neura_screen.dart';
import 'companion_care_models.dart';
import 'companion_locale.dart';
import 'companion_followup_notifications.dart';
import 'companion_privacy.dart';
import 'companion_tools_service.dart';

class CompanionCareSelection {
  const CompanionCareSelection(
      {this.style,
      this.understandFirst = false,
      this.lowDemand = false,
      this.context,
      this.draft = '',
      this.localOnly = false});
  final CompanionSupportStyle? style;
  final bool understandFirst, lowDemand, localOnly;
  final CompanionCareContext? context;
  final String draft;
}

class CompanionCareScreen extends StatefulWidget {
  const CompanionCareScreen(
      {super.key,
      this.service,
      this.returnToChat = false,
      this.followupProposal,
      this.initial = const CompanionCareSelection()});
  final CompanionToolsService? service;
  final bool returnToChat;
  final CompanionFollowup? followupProposal;
  final CompanionCareSelection initial;
  @override
  State<CompanionCareScreen> createState() => _CompanionCareScreenState();
}

class _CompanionCareScreenState extends State<CompanionCareScreen>
    with WidgetsBindingObserver {
  late final CompanionToolsService _service;
  final _chapter = TextEditingController(),
      _circumstance = TextEditingController();
  final _topic = TextEditingController(),
      _situation = TextEditingController(),
      _approach = TextEditingController();
  final _facts = TextEditingController(),
      _assumptions = TextEditingController(),
      _needs = TextEditingController(),
      _influence = TextEditingController();
  CompanionSupportStyle? _style;
  bool _understand = false, _lowDemand = false, _foreground = true;
  CompanionHelpfulness _result = CompanionHelpfulness.helped;
  DateTime _review = DateTime.now().add(const Duration(days: 30));
  DateTime _due = DateTime.now().add(const Duration(days: 1));
  String? _chapterId, _approachId, _notice, _reflection, _editingChapter;
  Route<dynamic>? _route;
  bool _choosingDate = false, _notify = false, _quiet = true;
  int _epoch = 0;
  Timer? _timer;
  bool get _allowed =>
      mounted && _foreground && _route?.isCurrent == true && _service.available;
  List<TextEditingController> get _editors => [
        _chapter,
        _circumstance,
        _topic,
        _situation,
        _approach,
        _facts,
        _assumptions,
        _needs,
        _influence
      ];
  @override
  void initState() {
    super.initState();
    _service = widget.service ?? CompanionToolsService.instance;
    final proposal = widget.followupProposal;
    if (proposal != null) {
      _topic.text = proposal.topic;
      _due = proposal.dueAt;
      _notice =
          'Review this follow-up topic and time before saving. Nothing is scheduled yet.';
    }
    _style = widget.initial.style;
    _understand = widget.initial.understandFirst;
    _lowDemand = widget.initial.lowDemand;
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _service.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    teachNeuraRouteObserver.addListener(_top);
    CompanionPrivacy.active.addListener(_boundary);
    SafeBoot.instance.safeMode.addListener(_boundary);
    SafeBoot.instance.restartRequired.addListener(_boundary);
    LocalProfileService.instance.addListener(_boundary);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_allowed && _service.loaded) setState(() {});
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

  void _clear() {
    _epoch++;
    for (final c in _editors) {
      c.clear();
    }
    _chapterId = _approachId = _reflection = _notice = _editingChapter = null;
    _style = null;
    _understand = _lowDemand = _notify = false;
  }

  void _top(Route<dynamic> top) {
    if (_choosingDate && top is PopupRoute) return;
    if (_route != null && !identical(_route, top)) {
      _clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
    }
  }

  void _boundary() {
    if (!_service.available) _clear();
    _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _clear();
    _changed();
  }

  Future<void> _load() async {
    final epoch = _epoch;
    try {
      await _service.load(current: () => _allowed && epoch == _epoch);
    } catch (_) {
      if (_allowed && epoch == _epoch) {
        setState(() => _notice =
            'Saved tools could not be reviewed. Nothing was replaced.');
      }
    }
  }

  Future<void> _save(Future<void> Function(CompanionToolsPermit) action) async {
    if (!_allowed || !_service.loaded || _service.busy) return;
    final epoch = _epoch;
    try {
      await action(_service.beginChange(
          directUserGesture: true, current: () => _allowed && epoch == _epoch));
      if (_allowed && epoch == _epoch) {
        setState(() {
          _notice = 'Saved, encrypted on this device.';
          _chapterId = _approachId = null;
        });
      }
    } catch (_) {
      if (_allowed && epoch == _epoch) {
        setState(() => _notice =
            'The save was not confirmed. Review saved tools before retrying.');
      }
    }
  }

  Future<void> _date(bool chapter) async {
    if (!_allowed) return;
    final epoch = _epoch, now = DateTime.now();
    final original = chapter ? _review : _due;
    _choosingDate = true;
    try {
      final day = await showDatePicker(
          context: context,
          builder: (_, child) => CompanionLanguageScope(child: child!),
          initialDate: original.isBefore(now) ? now : original,
          firstDate: now,
          lastDate: now.add(const Duration(days: 366)));
      if (day == null || !mounted || epoch != _epoch) return;
      final time = chapter
          ? null
          : await showTimePicker(
              context: context,
              builder: (_, child) => CompanionLanguageScope(child: child!),
              initialTime: TimeOfDay.fromDateTime(original));
      if (!_allowed || epoch != _epoch || (!chapter && time == null)) return;
      final date = DateTime(
          day.year, day.month, day.day, time?.hour ?? 23, time?.minute ?? 59);
      if (!date.isAfter(DateTime.now())) {
        setState(() => _notice = 'Choose a future date and time.');
        return;
      }
      setState(() {
        if (chapter) {
          _review = date;
        } else {
          _due = date;
        }
      });
    } finally {
      _choosingDate = false;
    }
  }

  Widget _field(TextEditingController c, String label, int max) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
          key: ValueKey('$label-$_epoch'),
          controller: c,
          maxLength: max,
          maxLines: 2,
          enabled: _allowed && !_service.busy,
          enableIMEPersonalizedLearning: false,
          onChanged: (_) => setState(() => _reflection = null),
          decoration: InputDecoration(
              labelText: ct(label), border: const OutlineInputBorder())));
  Widget _button(String label, VoidCallback action, {bool saved = false}) =>
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: FilledButton(
              onPressed:
                  _allowed && !_service.busy && (!saved || _service.loaded)
                      ? action
                      : null,
              child: Text(ct(label))));
  Widget _section(String title, List<Widget> children) => Card(
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ct(title), style: Theme.of(context).textTheme.titleLarge),
                ...children
              ])));
  void _start({bool context = false, String draft = ''}) {
    if (!_allowed) return;
    try {
      final grant = context
          ? _service.selectCareContext(
              chapterId: _chapterId,
              approachId: _approachId,
              directUserGesture: true)
          : null;
      final selection = CompanionCareSelection(
          style: _style,
          understandFirst: _understand,
          lowDemand: _lowDemand,
          context: grant,
          draft: draft,
          localOnly: context);
      if (widget.returnToChat) {
        Navigator.pop(this.context, selection);
      } else {
        unawaited(Navigator.of(this.context).push(MaterialPageRoute<void>(
            builder: (_) => NeuraChatScreen(initialCare: selection))));
      }
    } catch (_) {
      setState(() => _notice = 'Select less context and review its dates.');
    }
  }

  List<Widget> _chapters() => [
        Text(ct(
            'Save a temporary circumstance and choose when to review it. Nothing is recalled automatically.')),
        for (final v in _service.data.chapters)
          ListTile(
              title: Text(v.title),
              subtitle: Text(ct("{p0}\n{p1}", {
                "p0": v.context,
                "p1": ct(
                    v.usable(DateTime.now())
                        ? 'Current until {date}'
                        : 'Review needed — excluded from replies',
                    {'date': CompanionLocale.date(v.reviewAt)})
              })),
              leading: Checkbox(
                  value: _chapterId == v.id,
                  onChanged: v.usable(DateTime.now())
                      ? (yes) =>
                          setState(() => _chapterId = yes == true ? v.id : null)
                      : null),
              trailing: PopupMenuButton<String>(
                  onSelected: (action) {
                    if (action == 'edit') {
                      setState(() {
                        _editingChapter = v.id;
                        _chapter.text = v.title;
                        _circumstance.text = v.context;
                        _review = v.reviewAt;
                      });
                    } else {
                      unawaited(
                          _save((p) => _service.remove(p, 'chapter', v.id)));
                    }
                  },
                  itemBuilder: (_) => [
                        PopupMenuItem(value: 'edit', child: Text(ct('Edit'))),
                        PopupMenuItem(
                            value: 'delete', child: Text(ct('Delete')))
                      ])),
        _field(_chapter, 'Chapter title', 80),
        _field(_circumstance, 'What is happening in my life', 500),
        Text(ct("{p0}: {p1}",
            {"p0": ct('Review date'), "p1": CompanionLocale.date(_review)})),
        _button('Choose review date', () => unawaited(_date(true))),
        _button(
            'Save reviewed chapter',
            () => unawaited(_save((p) => _service.saveChapter(
                p,
                CompanionChapter(
                    id: _editingChapter ?? const Uuid().v4(),
                    title: _chapter.text,
                    context: _circumstance.text,
                    reviewAt: _review)))),
            saved: true),
      ];
  void _postpone(CompanionFollowup followup) {
    final now = DateTime.now(), due = followup.dueAt.toLocal();
    final next =
        DateTime(now.year, now.month, now.day + 1, due.hour, due.minute);
    unawaited(
        _save((p) => _service.saveFollowup(p, followup.change(dueAt: next))));
  }

  DateTime get _scheduledDue {
    if (!_quiet || (_due.hour >= 8 && _due.hour < 22)) return _due;
    return DateTime(
        _due.year, _due.month, _due.day + (_due.hour >= 22 ? 1 : 0), 8);
  }

  List<Widget> _followups() => [
        Text(ct(
            'Choose an exact topic and time. Due follow-ups appear here after you review saved tools. Nothing is sent to another person.')),
        for (final v in _service.data.followups.where((x) => !x.done))
          Card(
              child: Column(children: [
            ListTile(
                title: Text(v.topic),
                subtitle: Text(ct("{p0} {p1}", {
                  "p0": CompanionLocale.date(v.dueAt),
                  "p1": CompanionLocale.time(v.dueAt)
                })),
                leading: Icon(v.dueAt.isAfter(DateTime.now())
                    ? Icons.schedule
                    : Icons.chat_outlined)),
            if (v.notify)
              Text(ct(v.deliveryConfirmed
                  ? 'Device reminder scheduled; delivery depends on the OS.'
                  : 'Device reminder setup is not confirmed. Review and reschedule or turn it off.')),
            if (!v.dueAt.isAfter(DateTime.now()))
              Text(ct(
                  'How did it go? You can talk, postpone, or leave this topic.')),
            Wrap(spacing: 8, children: [
              TextButton(
                  onPressed: () => _start(
                      draft: ct(
                          'I want to talk about: {topic}', {'topic': v.topic})),
                  child: Text(ct('Talk about it'))),
              if (v.notify && !v.deliveryConfirmed)
                TextButton(
                    onPressed: () =>
                        unawaited(_save((p) => _service.saveFollowup(p, v))),
                    child: Text(ct('Retry device reminder'))),
              if (v.notify)
                TextButton(
                    onPressed: () => unawaited(_save((p) =>
                        _service.saveFollowup(p, v.change(notify: false)))),
                    child: Text(ct('Turn device reminder off'))),
              TextButton(
                  onPressed: () => _postpone(v),
                  child: Text(ct('Postpone one day'))),
              TextButton(
                  onPressed: () => unawaited(_save(
                      (p) => _service.saveFollowup(p, v.change(done: true)))),
                  child: Text(ct('Done'))),
              TextButton(
                  onPressed: () => unawaited(
                      _save((p) => _service.remove(p, 'followup', v.id))),
                  child: Text(ct('Stop this topic'))),
            ])
          ])),
        if (_service.data.followups.any((v) => v.done))
          ExpansionTile(title: Text(ct('Completed follow-ups')), children: [
            for (final v in _service.data.followups.where((v) => v.done))
              ListTile(
                  title: Text(v.topic),
                  trailing: IconButton(
                      tooltip: ct('Delete'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => unawaited(
                          _save((p) => _service.remove(p, 'followup', v.id)))))
          ]),
        _field(_topic, 'Follow-up topic', 240),
        Text(ct("{p0}: {p1} {p2}", {
          "p0": ct('Follow-up time'),
          "p1": CompanionLocale.date(_due),
          "p2": CompanionLocale.time(_due)
        })),
        _button('Choose follow-up time', () => unawaited(_date(false))),
        if (CompanionFollowupNotifications.instance.supported)
          SwitchListTile(
              title: Text(ct('Also remind me on this device')),
              subtitle: Text(ct(
                  'Optional generic notification; your topic stays private. Android delivery can be delayed by battery settings.')),
              value: _notify,
              onChanged: (v) => setState(() => _notify = v)),
        SwitchListTile(
            title: Text(ct('Avoid nighttime reminders (10 pm–8 am)')),
            value: _quiet,
            onChanged: (v) => setState(() => _quiet = v)),
        Text(ct('Scheduled for {date}', {
          'date':
              '${CompanionLocale.date(_scheduledDue)} ${CompanionLocale.time(_scheduledDue)}'
        })),
        _button('Save this follow-up', () {
          if (!_due.isAfter(DateTime.now())) {
            setState(() => _notice = 'Choose a future date and time.');
            return;
          }
          unawaited(_save((p) => _service.saveFollowup(
              p,
              CompanionFollowup(
                  id: const Uuid().v4(),
                  topic: _topic.text,
                  dueAt: _scheduledDue,
                  notify: _notify))));
        }, saved: true),
      ];
  List<Widget> _approaches() => [
        Text(ct(
            'Record your experience, including what did not help. Feedback is not proof of cause. You choose what to share in a reply.')),
        for (final v in _service.data.approaches)
          ListTile(
              title: Text(v.approach),
              subtitle: Text(ct(
                  "{p0} · {p1}", {"p0": v.situation, "p1": ct(v.result.name)})),
              leading: Checkbox(
                  value: _approachId == v.id,
                  onChanged: (yes) =>
                      setState(() => _approachId = yes == true ? v.id : null)),
              trailing: IconButton(
                  tooltip: ct('Delete'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(
                      _save((p) => _service.remove(p, 'approach', v.id))))),
        _field(_situation, 'What was happening', 160),
        _field(_approach, 'What I tried', 240),
        Wrap(spacing: 8, children: [
          for (final v in CompanionHelpfulness.values)
            ChoiceChip(
                label: Text(ct(v.name)),
                selected: _result == v,
                onSelected: (_) => setState(() => _result = v))
        ]),
        _button(
            'Save my feedback',
            () => unawaited(_save((p) => _service.saveApproach(
                p,
                CompanionHelpfulApproach(
                    id: const Uuid().v4(),
                    situation: _situation.text,
                    approach: _approach.text,
                    result: _result,
                    recordedAt: DateTime.now())))),
            saved: true),
      ];
  List<Widget> _untangle() => [
        Text(ct(
            'Separate what you know from possibilities. You can leave any question unanswered. This writing stays in this session.')),
        _field(_facts, 'What happened — facts I know', 500),
        _field(_assumptions, 'What I am assuming or wondering', 500),
        _field(_needs, 'What I need', 500),
        _field(_influence, 'One thing I can influence', 500),
        _button(
            'Review my reflection',
            () => setState(() => _reflection = [
                  '${ct('What happened — facts I know')}: ${_facts.text.trim()}',
                  '${ct('What I am assuming or wondering')}: ${_assumptions.text.trim()}',
                  '${ct('What I need')}: ${_needs.text.trim()}',
                  '${ct('One thing I can influence')}: ${_influence.text.trim()}',
                ].join('\n'))),
        if (_reflection != null) ...[
          SelectableText(_reflection!),
          _button(
              'Open as an unsent chat draft', () => _start(draft: _reflection!))
        ],
      ];
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: CompanionLocale.changes,
      builder: (_, __) => Scaffold(
          appBar: AppBar(
              title: Text(ct('Everyday Companion')),
              actions: const [CompanionLanguagePicker()]),
          body: !_allowed
              ? Center(child: Text(ct('Companion tools are paused.')))
              : ListView(padding: const EdgeInsets.all(12), children: [
                  if (_notice != null) Text(ct(_notice!)),
                  if (_service.busy) const LinearProgressIndicator(),
                  _section('How can I support you?', [
                    Wrap(spacing: 8, children: [
                      for (final v in CompanionSupportStyle.values)
                        ChoiceChip(
                            label: Text(ct(v.name)),
                            selected: _style == v,
                            onSelected: (yes) =>
                                setState(() => _style = yes ? v : null))
                    ]),
                    SwitchListTile(
                        title: Text(ct('Understand Me First')),
                        subtitle:
                            Text(ct('Check my meaning before giving advice.')),
                        value: _understand,
                        onChanged: (v) => setState(() => _understand = v)),
                    SwitchListTile(
                        title: Text(ct('Low-demand companion mode')),
                        subtitle: Text(ct(
                            'Short replies, one question, captions and optional speech.')),
                        value: _lowDemand,
                        onChanged: (v) => setState(() => _lowDemand = v)),
                    _button(
                        widget.returnToChat
                            ? 'Use these conversation controls'
                            : 'Start a conversation',
                        () => _start()),
                  ]),
                  _button('Review saved tools on this device',
                      () => unawaited(_load())),
                  _section('Life Chapters', _chapters()),
                  _section('Follow up on what matters', _followups()),
                  _section('What actually helps me', _approaches()),
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.windows)
                    _button('Use selected context for one local reply',
                        () => _start(context: true),
                        saved: true),
                  Text(ct(
                      'Selected context expires after two minutes and one use. It never goes to cloud chat.')),
                  _section('Untangle this with me', _untangle()),
                  _button(
                      'Plan for my energy',
                      () => unawaited(Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const NeuraDailyPlanScreen())))),
                  _button(
                      'Resolve conflicting memories',
                      () => unawaited(Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const MemoryScreen())))),
                ])));
  @override
  void dispose() {
    _timer?.cancel();
    _epoch++;
    for (final c in _editors) {
      c.dispose();
    }
    _service.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    teachNeuraRouteObserver.removeListener(_top);
    CompanionPrivacy.active.removeListener(_boundary);
    SafeBoot.instance.safeMode.removeListener(_boundary);
    SafeBoot.instance.restartRequired.removeListener(_boundary);
    LocalProfileService.instance.removeListener(_boundary);
    super.dispose();
  }
}
