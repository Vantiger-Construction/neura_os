import '../../guardrails/support_audience.dart';
import 'package:flutter/material.dart';

import '../../guardrails/support_resources.dart';
import '../../modules/support/get_help_frame.dart';
import '../models/personal_safety_plan.dart';
import '../services/personal_safety_plan_store.dart';

/// The person's own safety plan: what to notice, what helps, and who to
/// reach, written ahead of a hard moment and kept on this device.
///
/// Each change saves straight away, so nothing is lost if the screen
/// closes. Neura never writes in it and never reads it to the AI model.
class PersonalSafetyPlanScreen extends StatefulWidget {
  const PersonalSafetyPlanScreen({
    super.key,
    this.store,
    this.localeName,
    this.youth,
  });

  /// Defaults to [PersonalSafetyPlanStore.instance].
  final PersonalSafetyPlanStore? store;

  /// Defaults to the device locale, for the crisis line shown at the top.
  final String? localeName;

  /// Defaults to [neuraSupportIsYoung].
  final bool? youth;

  @override
  State<PersonalSafetyPlanScreen> createState() =>
      _PersonalSafetyPlanScreenState();
}

class _PersonalSafetyPlanScreenState extends State<PersonalSafetyPlanScreen> {
  PersonalSafetyPlanStore get _store =>
      widget.store ?? PersonalSafetyPlanStore.instance;

  PersonalSafetyPlan? _plan;
  String? _status;
  bool _saving = false;
  final Map<SafetyPlanSection, TextEditingController> _drafts =
      <SafetyPlanSection, TextEditingController>{
    for (final section in SafetyPlanSection.values)
      section: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final plan = await _store.load();
    if (mounted) setState(() => _plan = plan);
  }

  @override
  void dispose() {
    for (final controller in _drafts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _change(SafetyPlanSection section, List<String> items) async {
    final plan = _plan;
    if (plan == null || _saving) return;
    final next = plan.withItems(section, items);
    setState(() {
      _plan = next;
      _saving = true;
      _status = null;
    });
    try {
      final saved = await _store.save(next);
      if (!mounted) return;
      setState(() {
        _plan = saved;
        _status = 'Saved on this device.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _status = 'Could not save that change. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _add(SafetyPlanSection section) async {
    final controller = _drafts[section]!;
    final text = controller.text.trim();
    final plan = _plan;
    if (text.isEmpty || plan == null) return;
    if (plan[section].length >= PersonalSafetyPlan.maxItemsPerSection) {
      setState(() => _status = 'This part is full. Remove one to add more.');
      return;
    }
    controller.clear();
    await _change(section, <String>[...plan[section], text]);
  }

  Future<void> _remove(SafetyPlanSection section, int index) async {
    final plan = _plan;
    if (plan == null) return;
    final items = <String>[...plan[section]]..removeAt(index);
    await _change(section, items);
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final locale = widget.localeName ??
        WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('My safety plan')),
      body: plan == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                const Text(
                  'Write this when you feel steady, so it’s ready on a hard '
                  'day. Work down the list until you feel safer. It stays on '
                  'this device, encrypted, and Neura never reads it.',
                ),
                const SizedBox(height: 12),
                Card(
                  color: scheme.errorContainer,
                  child: ListTile(
                    leading: Icon(
                      Icons.support_agent,
                      color: scheme.onErrorContainer,
                    ),
                    title: Text(
                      SupportResources.forLocale(
                        locale,
                        youth: widget.youth ?? neuraSupportIsYoung(),
                      ),
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                    trailing: TextButton(
                      onPressed: () => openUrgentHumanSupport(context),
                      child: const Text('Get help now'),
                    ),
                  ),
                ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(_status!, style: textTheme.bodySmall),
                    ),
                  ),
                for (final (index, section)
                    in SafetyPlanSection.values.indexed) ...<Widget>[
                  const SizedBox(height: 16),
                  _SectionCard(
                    key: ValueKey<String>('safety-plan-${section.name}'),
                    step: index + 1,
                    section: section,
                    items: plan[section],
                    draft: _drafts[section]!,
                    enabled: !_saving,
                    onAdd: () => _add(section),
                    onRemove: (i) => _remove(section, i),
                  ),
                ],
              ],
            ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    super.key,
    required this.step,
    required this.section,
    required this.items,
    required this.draft,
    required this.enabled,
    required this.onAdd,
    required this.onRemove,
  });

  final int step;
  final SafetyPlanSection section;
  final List<String> items;
  final TextEditingController draft;
  final bool enabled;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              header: true,
              child:
                  Text('$step. ${section.title}', style: textTheme.titleMedium),
            ),
            const SizedBox(height: 4),
            Text(section.hint, style: textTheme.bodySmall),
            for (final (index, item) in items.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.circle, size: 8),
                minLeadingWidth: 12,
                title: Text(item),
                trailing: IconButton(
                  tooltip: 'Remove “$item”',
                  onPressed: enabled ? () => onRemove(index) : null,
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: draft,
                    enabled: enabled,
                    maxLength: PersonalSafetyPlan.maxItemLength,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => onAdd(),
                    decoration: InputDecoration(
                      labelText: 'Add to “${section.title}”',
                      counterText: '',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Add',
                  onPressed: enabled ? onAdd : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
