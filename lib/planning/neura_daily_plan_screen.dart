import '../companion_tools/companion_care_models.dart';
import '../companion_tools/companion_locale.dart';
import '../companion_tools/companion_privacy.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../reliability/safe_boot.dart';
import '../teaching/neura_teaching_preferences.dart';
import '../teaching/neura_teaching_service.dart';
import '../teaching/teach_neura_screen.dart';
import 'neura_daily_plan.dart';
import 'neura_plan_templates.dart';
import 'neura_starter_steps.dart';
import 'neura_task_transfer.dart';
import 'neura_task_transfer_screen.dart';

class NeuraDailyPlanScreen extends StatefulWidget {
  const NeuraDailyPlanScreen({
    super.key,
    this.teachingService,
    this.initialGoal,
    this.initialSteps,
  });

  final NeuraTeachingService? teachingService;

  /// A plan Neura suggested. It starts in the editor only; nothing is
  /// previewed or saved until the person acts.
  final String? initialGoal;
  final List<String>? initialSteps;

  @override
  State<NeuraDailyPlanScreen> createState() => _NeuraDailyPlanScreenState();
}

class _NeuraDailyPlanScreenState extends State<NeuraDailyPlanScreen>
    with WidgetsBindingObserver {
  final _plan = NeuraDailyPlan();
  final _goal = TextEditingController();
  final _steps = TextEditingController();
  String? _error;
  int _epoch = 0;
  int _suggestionRevision = 0;
  Route<dynamic>? _route;
  Object? _transferRequest;
  TextEditingController? _adjustment;
  bool _focusNext = false;
  CompanionEnergyPreview? _energyPreview;
  late final NeuraTeachingService _teaching;

  bool get _allowed =>
      mounted &&
      ModalRoute.of(context)?.isCurrent != false &&
      !CompanionPrivacy.active.value &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  @override
  void initState() {
    super.initState();
    CompanionLocale.changes.addListener(_onTeaching);
    _plan.addListener(_invalidateSuggestions);
    teachNeuraRouteObserver.addListener(_onRouteChanged);
    _teaching = widget.teachingService ?? NeuraTeachingService.instance;
    final goal = widget.initialGoal;
    if (goal != null) _goal.text = goal;
    final steps = widget.initialSteps;
    if (steps != null) _steps.text = steps.join('\n');
    _teaching.addListener(_onTeaching);
    unawaited(_loadTeaching());
    WidgetsBinding.instance.addObserver(this);
    CompanionPrivacy.active.addListener(_onSafety);
    SafeBoot.instance.safeMode.addListener(_onSafety);
    SafeBoot.instance.restartRequired.addListener(_onSafety);
  }

  Future<void> _loadTeaching() async {
    if (!_teaching.available) return;
    try {
      await _teaching.load();
    } catch (_) {
      // Use the original three-step starter; show unconfirmed settings below.
      // Never overwrite unreadable settings or an existing plan.
    }
  }

  void _onTeaching() {
    if (mounted) setState(() {});
  }

  // A newer approval, progress change or navigation supersedes a suggestion,
  // even when the editor text has not changed.
  void _invalidateSuggestions() => _suggestionRevision++;

  void _onRouteChanged(Route<dynamic> topRoute) {
    if (_route != null && !identical(_route, topRoute)) {
      _invalidateSuggestions();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_route?.isCurrent == false) _invalidateSuggestions();
  }

  Future<void> _suggestStarterSteps() async {
    if (!_allowed) return;
    final epoch = _epoch;
    final suggestionRevision = _suggestionRevision;
    final goal = _goal.text;
    final steps = _steps.text;
    await _loadTeaching();
    if (!_allowed ||
        epoch != _epoch ||
        suggestionRevision != _suggestionRevision ||
        goal != _goal.text ||
        steps != _steps.text) {
      return;
    }
    _steps.text =
        neuraStarterSteps(_teaching.current.planSize).map(ct).join('\n');
    _plan.clear();
  }

  void _clear({bool preserveTransfer = false}) {
    _epoch++;
    _energyPreview = null;
    if (!preserveTransfer) _transferRequest = null;
    _adjustment?.clear();
    _goal.clear();
    _steps.clear();
    _plan.clear();
    if (mounted) {
      setState(() {
        _error = null;
        _focusNext = false;
      });
    }
  }

  void _onSafety() {
    if (CompanionPrivacy.active.value ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      _clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      // The child owns picker/read/decryption revocation. Clear the old plan,
      // but allow its newly reviewed import to return after the picker resumes.
      _clear(preserveTransfer: state != AppLifecycleState.detached);
    }
  }

  @override
  void dispose() {
    _teaching.removeListener(_onTeaching);
    _transferRequest = null;
    WidgetsBinding.instance.removeObserver(this);
    CompanionPrivacy.active.removeListener(_onSafety);
    SafeBoot.instance.safeMode.removeListener(_onSafety);
    SafeBoot.instance.restartRequired.removeListener(_onSafety);
    _plan.removeListener(_invalidateSuggestions);
    teachNeuraRouteObserver.removeListener(_onRouteChanged);
    _plan.dispose();
    _goal.dispose();
    _steps.dispose();
    CompanionLocale.changes.removeListener(_onTeaching);
    super.dispose();
  }

  void _preview() {
    if (!_allowed) return;
    try {
      _plan.preview(_goal.text, _steps.text.split('\n'));
      setState(() => _error = null);
    } on ArgumentError {
      setState(
        () => _error = 'Add a goal and 1–8 steps, up to 160 characters each.',
      );
    }
  }

  void _editPlan(VoidCallback edit) {
    if (!_allowed) return;
    try {
      edit();
      _steps.text = _plan.steps.join('\n');
      setState(() {
        _error = null;
        _focusNext = false;
      });
    } on ArgumentError {
      setState(() => _error = 'Keep 1–8 steps, up to 160 characters each.');
    }
  }

  Future<void> _chooseTemplate(NeuraPlanTemplate template) async {
    if (!_allowed) return;
    final epoch = _epoch;
    if (_goal.text.isNotEmpty || _steps.text.isNotEmpty) {
      final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  title: Text(ct("Replace this plan?")),
                  content: Text(
                      ct("The template replaces this draft and its progress.")),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(ct("Keep my plan"))),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(ct("Use template"))),
                  ]));
      if (replace != true || !_allowed || epoch != _epoch) return;
    }
    _clear();
    _goal.text = ct(template.goal);
    _steps.text = template.steps.map(ct).join('\n');
  }

  Future<void> _editStep(int? index) async {
    if (!_allowed || _adjustment != null) return;
    if (index != null && (index < 0 || index >= _plan.steps.length)) return;
    final epoch = _epoch;
    final controller =
        TextEditingController(text: index == null ? '' : _plan.steps[index]);
    _adjustment = controller;
    final route = DialogRoute<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(index == null ? ct("Add a step") : ct("Edit step")),
              content: TextField(
                  controller: controller,
                  maxLength: 160,
                  autofocus: true,
                  decoration: InputDecoration(labelText: ct("Step"))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(ct("Cancel"))),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(ct("Preview change"))),
              ],
            ));
    final accepted = await Navigator.of(context).push(route);
    await route.completed;
    final text = controller.text;
    _adjustment = null;
    controller.dispose();
    if (!_allowed || epoch != _epoch || accepted != true) return;
    _editPlan(() =>
        index == null ? _plan.addStep(text) : _plan.editStep(index, text));
  }

  Future<void> _smallerStep() async {
    if (!_allowed || _adjustment != null) return;
    final epoch = _epoch;
    final controller = TextEditingController();
    _adjustment = controller;
    final route = DialogRoute<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(ct("Make the next step easier")),
                content: TextField(
                    controller: controller,
                    maxLength: 160,
                    decoration: InputDecoration(
                        labelText: ct("A smaller step"),
                        hintText:
                            ct("Something you can start in two minutes"))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(ct("Cancel"))),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(ct("Preview smaller step")))
                ]));
    final accepted = await Navigator.of(context).push(route);
    await route.completed;
    final text = controller.text;
    _adjustment = null;
    controller.dispose();
    if (!_allowed || epoch != _epoch || accepted != true) return;
    try {
      _plan.makeCurrentStepSmaller(text);
      _steps.text = _plan.steps.join('\n');
    } on ArgumentError {
      setState(() => _error = 'Enter one smaller step.');
    }
  }

  Future<void> _transfer() async {
    if (_transferRequest != null ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      return;
    }
    final request = Object();
    _transferRequest = request;
    final snapshot = _plan.approved
        ? NeuraTaskSnapshot(goal: _plan.goal, steps: [
            ..._plan.steps,
            ..._plan.postponed
          ], completed: {
            for (var i = 0; i < _plan.steps.length; i++)
              if (_plan.isComplete(i)) i
          })
        : null;
    final result = await Navigator.push<NeuraTaskSnapshot>(
        context,
        MaterialPageRoute(
            builder: (_) => NeuraTaskTransferScreen(snapshot: snapshot)));
    final current = identical(request, _transferRequest);
    if (current) _transferRequest = null;
    if (!mounted ||
        !current ||
        result == null ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        (WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed)) {
      return;
    }
    _goal.text = result.goal;
    _steps.text = result.steps.join('\n');
    _plan.previewTransferred(result.goal, result.steps, result.completed);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(ct("Plan my day")), actions: [
          const CompanionLanguagePicker(),
          if (_teaching.available)
            IconButton(
                tooltip: ct("Teach Neura"),
                onPressed: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => NeuraTeachScreen(service: _teaching)));
                },
                icon: const Icon(Icons.school_outlined)),
          IconButton(
              tooltip: ct("Continue on another device"),
              onPressed: _transfer,
              icon: const Icon(Icons.devices)),
        ]),
        body: AnimatedBuilder(
          animation: _plan,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                ct("Choose one goal and a few manageable steps. This checklist stays in RAM and clears when you leave the app, close this screen, or enter Safe Mode. Nothing runs automatically."),
              ),
              const SizedBox(height: 16),
              PopupMenuButton<NeuraPlanTemplate>(
                tooltip: ct("Choose a plan template"),
                onSelected: _chooseTemplate,
                itemBuilder: (_) => [
                  for (final template in NeuraPlanTemplate.values)
                    PopupMenuItem(
                        value: template, child: Text(ct(template.name)))
                ],
                child: ListTile(
                    leading: Icon(Icons.list_alt),
                    title: Text(ct("Choose a plan template")),
                    trailing: Icon(Icons.arrow_drop_down)),
              ),
              TextField(
                controller: _goal,
                maxLength: 200,
                decoration: InputDecoration(labelText: ct("My goal")),
                onChanged: (_) {
                  _plan.clear();
                  setState(() => _focusNext = false);
                },
              ),
              TextButton.icon(
                onPressed: () => unawaited(_suggestStarterSteps()),
                icon: const Icon(Icons.lightbulb_outline),
                label: Text(ct("Suggest starter steps")),
              ),
              if (_teaching.current.planSize != null)
                Text(ct('Starter preference: {size} ({scope}). {notice}', {
                  'size': ct(_teaching.current.planSize!.label),
                  'scope':
                      ct(_teaching.planIsTemporary ? 'just today' : 'saved'),
                  'notice': ct('Your existing plan is unchanged.'),
                })),
              if (_teaching.error != null)
                Text(ct(
                    "Saved preferences are not confirmed. Starter suggestions use the three-step default.")),
              TextField(
                controller: _steps,
                minLines: 3,
                maxLines: 8,
                maxLength: 1287,
                decoration: InputDecoration(
                  labelText: ct("Small steps, one per line"),
                  hintText: ct(
                      "Choose a first step that takes five minutes\nTake a short break\nReview what helped"),
                ),
                onChanged: (_) {
                  _plan.clear();
                  setState(() => _focusNext = false);
                },
              ),
              if (_error != null)
                Text(
                  ct(_error!),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton(
                onPressed: _preview,
                child: Text(ct("Preview my plan")),
              ),
              if (_plan.steps.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(ct('Plans that match my energy'),
                    style: Theme.of(context).textTheme.titleMedium),
                Text(ct(
                    'Choose your energy. Completed work is kept; postponed steps remain available. Rest is a valid choice.')),
                Wrap(spacing: 8, children: [
                  for (final energy in CompanionEnergy.values)
                    OutlinedButton(
                        onPressed: () => setState(
                            () => _energyPreview = _plan.previewEnergy(energy)),
                        child: Text(ct(energy.name)))
                ]),
                if (_energyPreview case final proposal?) ...[
                  Text(ct('Keep now')),
                  for (final step in proposal.keep) Text(step),
                  Text(ct('Postpone')),
                  for (final step in proposal.postpone) Text(step),
                  FilledButton(
                      onPressed: () {
                        _plan.applyEnergy(proposal.energy);
                        _steps.text = _plan.steps.join('\n');
                        setState(() => _energyPreview = null);
                      },
                      child: Text(ct('Apply this version'))),
                ],
                if (_plan.postponed.isNotEmpty)
                  Text(ct('Deferred steps transfer as unfinished steps.')),
                if (_plan.postponed.isNotEmpty)
                  ExpansionTile(title: Text(ct('Postponed steps')), children: [
                    for (final step in _plan.postponed)
                      ListTile(title: Text(step))
                  ]),
                Text(_plan.goal, style: Theme.of(context).textTheme.titleLarge),
                Text(
                  ct("{p0} of {p1} steps complete",
                      {"p0": _plan.completedCount, "p1": _plan.steps.length}),
                ),
                LinearProgressIndicator(
                  value: _plan.completedCount / _plan.steps.length,
                  semanticsLabel: 'Plan progress',
                ),
                Wrap(spacing: 8, children: [
                  TextButton.icon(
                      onPressed:
                          _plan.canAddStep ? () => _editStep(null) : null,
                      icon: const Icon(Icons.add),
                      label: Text(ct("Add a step"))),
                  TextButton.icon(
                      onPressed: _plan.canUndo
                          ? () => _editPlan(_plan.undoEdit)
                          : null,
                      icon: const Icon(Icons.undo),
                      label: Text(ct("Undo last edit"))),
                ]),
                if (_plan.approved)
                  SwitchListTile(
                      title: Text(ct("Focus on next step")),
                      subtitle: Text(ct("Show one unfinished step at a time.")),
                      value: _focusNext,
                      onChanged: (value) => setState(() => _focusNext = value)),
                if (_plan.approved)
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_plan.paused
                                    ? ct("Take your time. Your plan is paused.")
                                    : _plan.nextStepIndex == null
                                        ? ct(
                                            "You completed your plan. Notice what helped.")
                                        : ct("Next: {p0}", {
                                            "p0": _plan
                                                .steps[_plan.nextStepIndex!]
                                          })),
                                if (_plan.nextStepIndex != null) ...[
                                  Text(ct(
                                      "Try a few minutes, then choose whether to continue. You decide when it is done.")),
                                  Wrap(spacing: 8, children: [
                                    TextButton(
                                        onPressed: () =>
                                            _plan.pause(!_plan.paused),
                                        child: Text(_plan.paused
                                            ? ct("Resume plan")
                                            : ct("Pause plan"))),
                                    TextButton(
                                        onPressed: _smallerStep,
                                        child: Text(ct("This feels too big"))),
                                  ]),
                                ],
                              ]))),
                for (var index = 0; index < _plan.steps.length; index++)
                  if (!_focusNext ||
                      !_plan.approved ||
                      index == _plan.nextStepIndex)
                    CheckboxListTile(
                      title: Text(_plan.steps[index]),
                      secondary: PopupMenuButton<String>(
                        tooltip: ct("Options for step {p0}", {"p0": index + 1}),
                        onSelected: (action) {
                          switch (action) {
                            case 'edit':
                              unawaited(_editStep(index));
                            case 'up':
                              _editPlan(() => _plan.moveStep(index, index - 1));
                            case 'down':
                              _editPlan(() => _plan.moveStep(index, index + 1));
                            case 'remove':
                              _editPlan(() => _plan.removeStep(index));
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'edit', child: Text(ct("Edit step"))),
                          if (index > 0)
                            PopupMenuItem(
                                value: 'up', child: Text(ct("Move up"))),
                          if (index + 1 < _plan.steps.length)
                            PopupMenuItem(
                                value: 'down', child: Text(ct("Move down"))),
                          if (_plan.steps.length > 1)
                            PopupMenuItem(
                                value: 'remove',
                                child: Text(ct("Remove step"))),
                        ],
                      ),
                      value: _plan.isComplete(index),
                      onChanged: _plan.approved && !_plan.paused
                          ? (value) => _plan.complete(index, value ?? false)
                          : null,
                    ),
                if (!_plan.approved)
                  FilledButton(
                    onPressed: _plan.approve,
                    child: Text(ct("Use this plan")),
                  ),
              ],
              TextButton(onPressed: _clear, child: Text(ct("Clear plan"))),
            ],
          ),
        ),
      );
}
