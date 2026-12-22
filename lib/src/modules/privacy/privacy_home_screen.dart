import '../../../core/neura_offline_only.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../../../screens/ambient_recordings_screen.dart';
import '../../../screens/local_owner_password_screen.dart';
import '../../../services/local_owner_login.dart';
import '../../../services/neura_chat_history.dart';
import '../../../services/ambient_listening_prefs.dart';
import '../../../services/app_lock_prefs.dart';
import '../../../services/wake_word_prefs.dart';
import '../../../services/wake_word_listener_service.dart';
import 'data_controls_screen.dart';
import 'legal_text_screen.dart';
import 'privacy_texts.dart';

class PrivacyHomeScreen extends StatelessWidget {
  const PrivacyHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy & Safety')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(child: _DeviceLockToggle()),
          Card(
              child: ListTile(
            leading: const Icon(Icons.password),
            title: const Text('Owner password'),
            subtitle: const Text(
                'Set up or remove your Neura startup password on this device.'),
            onTap: () async {
              try {
                final remembered = await LocalOwnerLogin.instance.remembered();
                if (!context.mounted) return;
                await Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (context) => LocalOwnerPasswordScreen(
                        creating: remembered == null,
                        removing: remembered != null,
                        onSuccess: () => Navigator.of(context).pop())));
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'Could not check the owner login. Please try again.')));
                }
              }
            },
          )),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                const _AmbientListeningToggle(),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.mic_none_outlined),
                  title: const Text('View recorded clips'),
                  subtitle: const Text(
                      'Play back or delete what Neura has recorded.'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const AmbientRecordingsScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Card(child: _WakeWordToggle()),
          const Card(child: ChatHistoryToggle()),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Privacy Policy'),
                  subtitle: const Text('How your data is stored and shared.'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LegalTextScreen(
                        title: 'Privacy Policy',
                        text: PrivacyTexts.privacyPolicy,
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Terms of Service'),
                  subtitle: const Text('Rules, limits, and responsibilities.'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LegalTextScreen(
                        title: 'Terms of Service',
                        text: PrivacyTexts.termsOfService,
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.health_and_safety_outlined),
                  title: const Text('Safety Disclaimer'),
                  subtitle: const Text('Important health and crisis guidance.'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LegalTextScreen(
                        title: 'Safety Disclaimer',
                        text: PrivacyTexts.disclaimer,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text('Data Controls'),
              subtitle:
                  const Text('Export, import, or delete your local data.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DataControlsScreen()),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Pro tip: Legacy Vault lives on-device unless you export it.\n'
              'If you uninstall the app or lose the device, you can lose those capsules unless you keep an export somewhere safe.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        ],
      ),
    );
  }
}

/// "Require device authentication to open Neura" toggle.
///
/// Only allows enabling once [LocalAuthentication.isDeviceSupported]
/// confirms the device actually has a usable auth method (biometrics or
/// PIN/password) — otherwise a user could lock themselves out with no way
/// back in short of clearing app data.
class _DeviceLockToggle extends StatefulWidget {
  const _DeviceLockToggle();

  @override
  State<_DeviceLockToggle> createState() => _DeviceLockToggleState();
}

class _DeviceLockToggleState extends State<_DeviceLockToggle> {
  final _auth = LocalAuthentication();
  bool? _deviceSupported;

  @override
  void initState() {
    super.initState();
    _auth.isDeviceSupported().then((supported) {
      if (mounted) setState(() => _deviceSupported = supported);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppLockPrefsController.instance.enabled,
      builder: (context, enabled, _) {
        final checking = _deviceSupported == null;
        final supported = _deviceSupported ?? false;
        return SwitchListTile(
          value: enabled,
          onChanged: checking || !supported
              ? null
              : (v) => AppLockPrefsController.instance.setEnabled(v),
          secondary: const Icon(Icons.lock_person_outlined),
          title: const Text('Require device lock to open Neura'),
          subtitle: Text(
            checking
                ? 'Checking device support…'
                : supported
                    ? 'Uses your Windows PIN/password or biometrics. Off by default.'
                    : 'Not available — this device has no PIN, password, or biometrics set up.',
          ),
        );
      },
    );
  }
}

/// "Listen for speech and record short clips" toggle.
///
/// Off by default. When on, Neura's mic activates only when it hears
/// speech (not continuously/indiscriminately) and saves a short encrypted
/// clip; a visible indicator shows whenever a clip is actively being
/// recorded (see AmbientRecordingBadge), and turning this off immediately
/// stops it.
class _AmbientListeningToggle extends StatelessWidget {
  const _AmbientListeningToggle();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AmbientListeningPrefsController.instance.enabled,
      builder: (context, enabled, _) {
        return SwitchListTile(
          value: enabled,
          onChanged: (v) =>
              AmbientListeningPrefsController.instance.setEnabled(v),
          secondary: const Icon(Icons.hearing_outlined),
          title: const Text('Listen for speech and record clips'),
          subtitle: const Text(
            'Records short encrypted clips when it hears you talking. Off by default. '
            'A visible indicator shows whenever it\'s actively recording.',
          ),
        );
      },
    );
  }
}

/// "Hey Neura" hands-free wake phrase toggle.
///
/// Off by default. When on, Neura continuously transcribes speech (a
/// different privacy model from the raw-audio clip recording above) and,
/// once she hears "Hey Neura", sends whatever follows to the AI and speaks
/// the reply -- a full chat turn, hands-free.
class _WakeWordToggle extends StatelessWidget {
  const _WakeWordToggle();

  @override
  Widget build(BuildContext context) {
    // The wake phrase needs Windows' online dictation.
    if (NeuraOfflineOnly.enforced) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: WakeWordPrefsController.instance.enabled,
      builder: (context, enabled, _) {
        return SwitchListTile(
          value: enabled,
          onChanged: (v) async {
            await WakeWordPrefsController.instance.setEnabled(v);
            if (v) {
              await WakeWordListenerService.instance.start();
            } else {
              await WakeWordListenerService.instance.stop();
            }
          },
          secondary: const Icon(Icons.record_voice_over_outlined),
          title: const Text('"Hey Neura" hands-free wake phrase'),
          subtitle: const Text(
            'Continuously listens for "Hey Neura" and starts a spoken conversation '
            'when she hears it. Off by default.',
          ),
        );
      },
    );
  }
}

/// "Save chats on this PC" toggle.
///
/// On by default; can be turned off. When on, finished chat messages are
/// saved encrypted on this device for 30 days and shown when chat opens.
/// They are never sent to a model as context or copied into companion
/// memory. Turning it off deletes what was saved.
class ChatHistoryToggle extends StatefulWidget {
  const ChatHistoryToggle({super.key, NeuraChatHistory? history})
      : _history = history;

  final NeuraChatHistory? _history;

  @override
  State<ChatHistoryToggle> createState() => _ChatHistoryToggleState();
}

class _ChatHistoryToggleState extends State<ChatHistoryToggle> {
  NeuraChatHistory get _history => widget._history ?? NeuraChatHistory.instance;
  bool _working = false;
  String? _notice;

  Future<bool> _confirm(String title, String message, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _working = true;
      _notice = null;
    });
    String notice;
    try {
      await action();
      notice = done;
    } catch (_) {
      notice = 'That could not be confirmed, so nothing is reported as '
          'deleted. Try again.';
    }
    if (mounted) {
      setState(() {
        _working = false;
        _notice = notice;
      });
    }
  }

  Future<void> _toggle(bool on) async {
    if (!on &&
        !await _confirm(
          'Turn off and delete saved chats?',
          'Neura will stop saving chats and delete every chat saved on this '
              'PC.',
          'Turn off and delete',
        )) {
      return;
    }
    await _run(() => _history.setEnabled(on),
        on ? 'Chats will be saved on this PC.' : 'Saved chats were deleted.');
  }

  Future<void> _deleteAll() async {
    if (!await _confirm(
      'Delete saved chats?',
      'Every chat saved on this PC will be deleted. Saving stays on.',
      'Delete',
    )) {
      return;
    }
    await _run(_history.deleteAll, 'Saved chats were deleted.');
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _history.enabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          value: enabled,
          onChanged: _working ? null : _toggle,
          secondary: const Icon(Icons.history_outlined),
          title: const Text('Save chats on this PC'),
          subtitle: const Text(
            'Keeps your chats encrypted on this computer for 30 days and '
            'shows them when chat opens. Never sent to Neura as context or '
            'added to her memory. Off by default; turning it off deletes them.',
          ),
        ),
        if (enabled)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 4),
              child: TextButton.icon(
                onPressed: _working ? null : _deleteAll,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete saved chats'),
              ),
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(_notice!, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}
