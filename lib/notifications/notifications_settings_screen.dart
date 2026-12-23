import 'package:flutter/material.dart';

import '../planner/neura_planner_store.dart';
import '../relationships/services/promise_service.dart';
import 'neura_notifications_prefs.dart';
import 'neura_notifications_service.dart';

class NotificationsSettingsScreen extends StatelessWidget {
  const NotificationsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final supported = NeuraNotificationsService.instance.platformSupported;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ValueListenableBuilder<NeuraNotificationsPrefs>(
        valueListenable: NeuraNotificationsPrefsController.instance.prefs,
        builder: (context, prefs, _) {
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Text(
                  supported
                      ? 'Off by default. These use Windows toast notifications, so they can '
                          'reach you even when Neura isn\'t focused.'
                      : 'Notifications are currently available only on Windows.',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
              SwitchListTile(
                value: prefs.weeklyReviewReadyEnabled,
                onChanged: !supported
                    ? null
                    : (v) => NeuraNotificationsPrefsController.instance
                        .update(prefs.copyWith(weeklyReviewReadyEnabled: v)),
                secondary: const Icon(Icons.insights_outlined),
                title: const Text('Weekly review ready'),
                subtitle: const Text(
                    'A nudge once your weekly reflection has been drafted.'),
              ),
              SwitchListTile(
                value: prefs.legacyOverdueEnabled,
                onChanged: !supported
                    ? null
                    : (v) => NeuraNotificationsPrefsController.instance
                        .update(prefs.copyWith(legacyOverdueEnabled: v)),
                secondary: const Icon(Icons.auto_stories_outlined),
                title: const Text('Legacy Guard check-in overdue'),
                subtitle: const Text(
                    'Only applies if Legacy Guard is enabled under Legacy Vault.'),
              ),
              SwitchListTile(
                value: prefs.dailyMoodNudgeEnabled,
                onChanged: !supported
                    ? null
                    : (v) async {
                        final next = prefs.copyWith(dailyMoodNudgeEnabled: v);
                        await NeuraNotificationsPrefsController.instance
                            .update(next);
                        if (v) {
                          await NeuraNotificationsService.instance
                              .scheduleDailyMoodNudge(
                            TimeOfDay(
                                hour: next.dailyMoodNudgeHour,
                                minute: next.dailyMoodNudgeMinute),
                          );
                        } else {
                          await NeuraNotificationsService.instance
                              .cancelDailyMoodNudge();
                        }
                      },
                secondary: const Icon(Icons.favorite_outline),
                title: const Text('Daily mood check-in nudge'),
                subtitle: Text(
                  'Every day at ${TimeOfDay(hour: prefs.dailyMoodNudgeHour, minute: prefs.dailyMoodNudgeMinute).format(context)}.',
                ),
              ),
              if (supported && prefs.dailyMoodNudgeEnabled)
                ListTile(
                  leading: const SizedBox(width: 24),
                  title: const Text('Change reminder time'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(
                        hour: prefs.dailyMoodNudgeHour,
                        minute: prefs.dailyMoodNudgeMinute,
                      ),
                    );
                    if (picked == null) return;
                    final next = prefs.copyWith(
                      dailyMoodNudgeHour: picked.hour,
                      dailyMoodNudgeMinute: picked.minute,
                    );
                    await NeuraNotificationsPrefsController.instance
                        .update(next);
                    await NeuraNotificationsService.instance
                        .scheduleDailyMoodNudge(picked);
                  },
                ),
              SwitchListTile(
                value: prefs.promiseReminderEnabled,
                onChanged: !supported
                    ? null
                    : (v) async {
                        await NeuraNotificationsPrefsController.instance
                            .update(prefs.copyWith(promiseReminderEnabled: v));
                        await PromiseService.instance.syncAllReminders();
                      },
                secondary: const Icon(Icons.handshake_outlined),
                title: const Text('Promise reminders'),
                subtitle:
                    const Text('A reminder when a promise you made is due.'),
              ),
              SwitchListTile(
                value: prefs.plannerReminderEnabled,
                onChanged: !supported
                    ? null
                    : (v) async {
                        await NeuraNotificationsPrefsController.instance
                            .update(prefs.copyWith(plannerReminderEnabled: v));
                        await NeuraPlannerStore.instance.syncAllReminders();
                      },
                secondary: const Icon(Icons.event_note_outlined),
                title: const Text('Planner reminders'),
                subtitle: const Text(
                    'Appointments, bills and events you asked to be reminded of.'),
              ),
            ],
          );
        },
      ),
    );
  }
}
