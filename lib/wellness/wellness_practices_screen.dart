import 'package:flutter/material.dart';

import '../modules/human/two_minute_rescue_screen.dart';
import '../modules/pay_it_forward/pay_it_forward_screen.dart';
import '../modules/quests/quest_mode_screen.dart';
import '../modules/support/guided_support_activity.dart';
import '../modules/support/guided_support_screen.dart';
import '../modules/support/human_support_screen.dart';
import '../modules/support/support_page_shortcuts.dart';
import '../modules/therapy/therapy_path_screen.dart';
import '../planning/neura_daily_plan_screen.dart';
import '../screens/journal_prompt_screen.dart';
import '../screens/voice_journal_screen.dart';

/// One self-care practice on the Practices screen.
@immutable
class WellnessPractice {
  const WellnessPractice({
    required this.id,
    required this.title,
    required this.detail,
    required this.icon,
    required this.minutes,
    required this.builder,
  });

  final String id;
  final String title;
  final String detail;
  final IconData icon;

  /// A rough length, shown so people can pick what fits their moment.
  final String minutes;
  final WidgetBuilder builder;
}

@immutable
class WellnessPracticeGroup {
  const WellnessPracticeGroup(this.title, this.subtitle, this.practices);

  final String title;
  final String subtitle;
  final List<WellnessPractice> practices;
}

/// Every practice lives in an existing, already-reviewed screen. This screen
/// only gathers them in one place; it opens no storage and no model.
final List<WellnessPracticeGroup> wellnessPracticeGroups =
    <WellnessPracticeGroup>[
  WellnessPracticeGroup(
      'Settle', 'When you feel tense, wired or overwhelmed', <WellnessPractice>[
    WellnessPractice(
      id: 'gentle-breathing',
      title: GuidedSupportActivity.gentleBreathing.label,
      detail: GuidedSupportActivity.gentleBreathing.description,
      icon: Icons.air,
      minutes: '2 min',
      builder: (_) => const GuidedSupportScreen(
          initialActivity: GuidedSupportActivity.gentleBreathing),
    ),
    WellnessPractice(
      id: 'grounding',
      title: GuidedSupportActivity.grounding.label,
      detail: GuidedSupportActivity.grounding.description,
      icon: Icons.spa_outlined,
      minutes: '3 min',
      builder: (_) => const GuidedSupportScreen(
          initialActivity: GuidedSupportActivity.grounding),
    ),
    WellnessPractice(
      id: 'two-minute-rescue',
      title: 'Two-minute reset',
      detail: 'A short, guided reset for a hard moment.',
      icon: Icons.timer_outlined,
      minutes: '2 min',
      builder: (_) => const TwoMinuteRescueScreen(),
    ),
  ]),
  WellnessPracticeGroup(
      'Reflect', 'Make sense of what is on your mind', <WellnessPractice>[
    WellnessPractice(
      id: 'quiet-writing',
      title: GuidedSupportActivity.quietWriting.label,
      detail: 'Write it out. Nothing is saved when you leave.',
      icon: Icons.edit_outlined,
      minutes: '5 min',
      builder: (_) => const GuidedSupportScreen(
          initialActivity: GuidedSupportActivity.quietWriting),
    ),
    WellnessPractice(
      id: 'journal-prompt',
      title: 'Journal prompt',
      detail: 'A time-aware prompt for your private journal.',
      icon: Icons.edit_note,
      minutes: '5 min',
      builder: (_) => const JournalPromptScreen(),
    ),
    WellnessPractice(
      id: 'therapy-journal',
      title: 'Guided reflection',
      detail: 'CBT, DBT and ACT-style prompts to untangle a thought.',
      icon: Icons.self_improvement_outlined,
      minutes: '10 min',
      builder: (_) => const TherapyPathScreen(),
    ),
    WellnessPractice(
      id: 'voice-journal',
      title: 'Voice journal',
      detail: 'Say it out loud instead of typing.',
      icon: Icons.mic_none,
      minutes: '3 min',
      builder: (_) => const VoiceJournalScreen(),
    ),
  ]),
  WellnessPracticeGroup(
      'Build momentum', 'Small steps that add up', <WellnessPractice>[
    WellnessPractice(
      id: 'small-plan',
      title: GuidedSupportActivity.smallPlan.label,
      detail: GuidedSupportActivity.smallPlan.description,
      icon: Icons.flag_outlined,
      minutes: '3 min',
      builder: (_) => const GuidedSupportScreen(
          initialActivity: GuidedSupportActivity.smallPlan),
    ),
    WellnessPractice(
      id: 'daily-plan',
      title: 'Plan a gentle day',
      detail: 'A short private checklist you can tick off.',
      icon: Icons.checklist,
      minutes: '5 min',
      builder: (_) => const NeuraDailyPlanScreen(),
    ),
    WellnessPractice(
      id: 'quests',
      title: 'Tiny quests',
      detail: 'Small missions to get moving again.',
      icon: Icons.emoji_events_outlined,
      minutes: '5 min',
      builder: (_) => const QuestModeScreen(),
    ),
    WellnessPractice(
      id: 'kindness',
      title: 'Acts of kindness',
      detail: 'Track kind things you do. Kindness lifts mood too.',
      icon: Icons.volunteer_activism_outlined,
      minutes: '1 min',
      builder: (_) => const PayItForwardScreen(),
    ),
  ]),
  WellnessPracticeGroup(
      'Connect', 'You do not have to do this alone', <WellnessPractice>[
    WellnessPractice(
      id: 'reach-someone',
      title: 'Reach someone',
      detail: 'Draft a message or find people and services to talk to.',
      icon: Icons.people_outline,
      minutes: '2 min',
      builder: (_) => const HumanSupportScreen(),
    ),
  ]),
];

/// The Practices screen: short, guided things to do for yourself.
class WellnessPracticesScreen extends StatelessWidget {
  const WellnessPracticesScreen({super.key, this.groups, this.urgentBuilder});

  /// Test hook; defaults to [wellnessPracticeGroups].
  final List<WellnessPracticeGroup>? groups;
  final WidgetBuilder? urgentBuilder;

  void _open(BuildContext context, String id, WidgetBuilder builder) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => SupportPageShortcuts(child: builder(context)),
      settings: RouteSettings(name: '/practices/$id'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = this.groups ?? wellnessPracticeGroups;
    return Scaffold(
      appBar: AppBar(title: const Text('Practices')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Text(
            'Pick whatever fits how you feel. Every practice is optional: '
            'skip a step, stop at any time, or come back later.',
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey<String>('practices-urgent-help'),
              onPressed: () => _open(
                context,
                'urgent-help',
                urgentBuilder ??
                    (_) => const HumanSupportScreen(urgentOnly: true),
              ),
              icon: const Icon(Icons.support_agent),
              label: const Text('In crisis? Urgent help and crisis contacts'),
            ),
          ),
          for (final group in groups) ...<Widget>[
            const SizedBox(height: 12),
            Text(group.title, style: theme.textTheme.titleLarge),
            Text(group.subtitle, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                for (final practice in group.practices)
                  _PracticeCard(
                    practice: practice,
                    onTap: () => _open(context, practice.id, practice.builder),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'Neura offers everyday self-care support for adults. It does not '
            'diagnose, provide emergency monitoring, or replace professional '
            'care.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _PracticeCard extends StatelessWidget {
  const _PracticeCard({required this.practice, required this.onTap});

  final WellnessPractice practice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 240,
      child: Card(
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerHighest,
        child: InkWell(
          key: ValueKey<String>('practice-${practice.id}'),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 120),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(practice.icon, color: scheme.primary),
                      const Spacer(),
                      Text(
                        practice.minutes,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    practice.title,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(practice.detail),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
