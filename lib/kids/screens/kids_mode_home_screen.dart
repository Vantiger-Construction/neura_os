import '../../core/memory/record_migration_revocation.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/local_owner_login.dart';
import '../services/kids_game_library_service.dart';
import 'breathing_game_screen.dart';
import 'gratitude_stars_screen.dart';
import 'kids_neura_chat_screen.dart';

class KidsModeHomeScreen extends StatefulWidget {
  const KidsModeHomeScreen({super.key, this.games, this.ownerLogin});

  final KidsGameLibraryService? games;
  final LocalOwnerLogin? ownerLogin;

  @override
  State<KidsModeHomeScreen> createState() => _KidsModeHomeScreenState();
}

class _KidsModeHomeScreenState extends State<KidsModeHomeScreen> {
  late final _games = widget.games ?? KidsGameLibraryService.instance;
  late final _owner = widget.ownerLogin ?? LocalOwnerLogin.instance;

  bool _kidLock = true;
  late final void Function() _leaveMigrationChildScope;

  @override
  void initState() {
    super.initState();
    _leaveMigrationChildScope = RecordMigrationRevocation.enterChild();
    unawaited(_loadGames());
  }

  Future<void> _loadGames() async {
    try {
      await _games.load();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// A child can flip the edit switch, so changing games needs the owner
  /// password every time.
  Future<bool> _parentApproves() async {
    bool configured;
    try {
      configured = await _owner.isConfigured();
    } catch (_) {
      configured = false;
    }
    if (!configured) {
      _say('Adding games needs a Neura owner password. Set one in '
          'Privacy → Owner password.');
      return false;
    }
    if (!mounted) return false;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _ParentPasswordDialog(),
    );
    if (password == null || password.isEmpty) return false;
    bool ok;
    try {
      ok = await _owner.verify(password);
    } catch (_) {
      ok = false;
    }
    if (!ok) _say('That password did not match.');
    return ok;
  }

  Future<void> _addGame() async {
    if (!await _parentApproves() || !mounted) return;
    final added = await showDialog<({String name, String url})>(
      context: context,
      builder: (_) => const _AddGameDialog(),
    );
    if (added == null) return;
    final newName = added.name;
    final newUrl = added.url;
    try {
      await _games.addLink(newName, newUrl);
      if (mounted) setState(() {});
      _say('Added "${newName.trim()}".');
    } on ArgumentError catch (error) {
      _say('${error.message}');
    } catch (_) {
      _say('That game could not be saved on this device.');
    }
  }

  Future<void> _removeGame(String name) async {
    if (!await _parentApproves()) return;
    try {
      await _games.removeLink(name);
      if (mounted) setState(() {});
      _say('Removed "$name".');
    } catch (_) {
      _say('That game could not be removed.');
    }
  }

  @override
  void dispose() {
    _leaveMigrationChildScope();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final games = _games.games;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Neura Kids Mode'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.child_care),
                const SizedBox(width: 8),
                const Text(
                  'Parent Controls',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                Text(_kidLock ? 'Kids locked' : 'Edit mode'),
                Switch(
                  value: !_kidLock,
                  onChanged: (v) {
                    setState(() {
                      _kidLock = !v;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Kids Mode is for gentle, age-appropriate interactions.\n'
              'Neura avoids heavy topics, hard language, and adult content here.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 16),
            // Always available regardless of _kidLock -- that toggle guards
            // access to Parent Controls/edit mode, not core kid-safe
            // features. Chat's real safety gate is inside the screen itself
            // (forces the global audience to `child` for its lifetime).
            Card(
              child: ListTile(
                leading: const Icon(Icons.chat_bubble_outline),
                title: const Text('Talk to Neura'),
                subtitle: const Text('A safe, kid-friendly chat.'),
                trailing: const Icon(Icons.play_arrow),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const KidsNeuraChatScreen()),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Games & Activities',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (!_kidLock)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _addGame,
                  icon: const Icon(Icons.add_link),
                  label: const Text('Add a game link'),
                ),
              ),
            if (games.isEmpty) const Text('No games configured yet.'),
            if (games.isNotEmpty)
              Expanded(
                child: ListView.builder(
                  itemCount: games.length,
                  itemBuilder: (ctx, i) {
                    final name = games[i];
                    final added = _games.isParentAdded(name);
                    return Card(
                      child: ListTile(
                        title: Text(name),
                        subtitle: Text(
                            added ? 'Opens in the browser.' : 'Tap to open.'),
                        trailing: added && !_kidLock
                            ? IconButton(
                                tooltip: 'Remove',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _removeGame(name),
                              )
                            : const Icon(Icons.play_arrow),
                        onTap: () async {
                          final ok = await _games.launchGame(name);
                          if (!ctx.mounted) return;
                          if (!ok) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'That game could not be opened.',
                                ),
                              ),
                            );
                          } else {
                            // Route internal neura:// mini-games.
                            final target = _games.getLaunchTarget(name);
                            if (!ctx.mounted) return;
                            if (target == 'neura://kids/breathing') {
                              unawaited(
                                  Navigator.of(ctx).push(MaterialPageRoute(
                                builder: (_) => const BreathingGameScreen(),
                              )));
                            } else if (target == 'neura://kids/gratitude') {
                              unawaited(
                                  Navigator.of(ctx).push(MaterialPageRoute(
                                builder: (_) => const GratitudeStarsScreen(),
                              )));
                            }
                          }
                        },
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'Note: Parents should still supervise device use. Neura Kids Mode '
              'does not replace parental guidance.',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

/// Owns its text controller, so closing the dialog cannot use a disposed one.
class _ParentPasswordDialog extends StatefulWidget {
  const _ParentPasswordDialog();

  @override
  State<_ParentPasswordDialog> createState() => _ParentPasswordDialogState();
}

class _ParentPasswordDialogState extends State<_ParentPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Parent check'),
      content: TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'Owner password'),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _password.text),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _AddGameDialog extends StatefulWidget {
  const _AddGameDialog();

  @override
  State<_AddGameDialog> createState() => _AddGameDialogState();
}

class _AddGameDialogState extends State<_AddGameDialog> {
  final _name = TextEditingController();
  final _url = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a web game'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            maxLength: KidsGameLibraryService.maxNameLength,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Web address',
              hintText: 'https://',
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'It opens in the browser, outside Kids Mode. Only add sites you '
            'have checked yourself.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (name: _name.text, url: _url.text)),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
