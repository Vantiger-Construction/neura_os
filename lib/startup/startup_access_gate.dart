import 'dart:async';

import 'package:flutter/material.dart';

import '../core/memory/record_migration_revocation.dart';
import '../modules/support/wellbeing_session_screen.dart';
import '../screens/local_owner_password_screen.dart';
import '../services/local_owner_login.dart';
import '../theme/app_theme.dart';
import 'neura_startup_avatar.dart';

/// The production shell, its Navigator, profiles and startup services are
/// mounted only after any saved lock opens.
///
/// Without a saved password there is nothing to unlock, so the owner path
/// opens directly. With one, or if that cannot be confirmed, the person
/// chooses between unlocking and an isolated guest session.
class StartupAccessGate extends StatefulWidget {
  const StartupAccessGate({super.key, required this.ownerBuilder, this.login});
  final Widget Function(bool hasPassword) ownerBuilder;
  final LocalOwnerLogin? login;

  /// This is a read-only proof from the actual owner gate, not a role flag.
  static bool authenticatedOwnerOf(BuildContext context) =>
      context
          .findAncestorStateOfType<_StartupAccessGateState>()
          ?._ownerHasPassword ==
      true;

  @override
  State<StartupAccessGate> createState() => _StartupAccessGateState();
}

class _StartupAccessGateState extends State<StartupAccessGate> {
  bool? _ownerHasPassword;
  bool _loading = false;
  bool _checking = true;
  String? _error;

  static const _checkTimeout = Duration(seconds: 5);
  static const _checkFailed = 'Could not check the owner login. Try again.';
  // Recovery can remount this widget after production services have run.
  // A new guest session must always start from a fresh process.
  static bool _ownerStarted = false;

  @override
  void initState() {
    super.initState();
    unawaited(_openIfNoPassword());
  }

  Future<void> _openIfNoPassword() async {
    String? error;
    try {
      final remembered = await (widget.login ?? LocalOwnerLogin.instance)
          .remembered()
          .timeout(_checkTimeout);
      if (!mounted) return;
      if (remembered == null) {
        _openOwner(false);
        return;
      }
    } catch (_) {
      // Fail closed: an unreadable lock may still be a lock.
      error = _checkFailed;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _error = error;
    });
  }

  void _openOwner(bool hasPassword) => setState(() {
        RecordMigrationRevocation.revoke();
        _ownerStarted = true;
        _ownerHasPassword = hasPassword;
      });

  Future<void> _owner(BuildContext context) async {
    if (_loading) return;
    RecordMigrationRevocation.revoke();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final remembered =
          await (widget.login ?? LocalOwnerLogin.instance).remembered();
      if (!context.mounted) return;
      if (remembered == null) {
        _openOwner(false);
        return;
      }
      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (context) => LocalOwnerPasswordScreen(
              creating: false,
              remembered: remembered,
              login: widget.login,
              onSuccess: () => Navigator.of(context).pop(true))));
      if (mounted && ok == true) _openOwner(true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = _checkFailed);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    RecordMigrationRevocation.revoke();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasPassword = _ownerHasPassword;
    if (hasPassword != null) return widget.ownerBuilder(hasPassword);
    if (_checking) {
      // Matches the first startup frame, so nothing flashes by.
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Color(0xFF0D0D1A),
          body: Center(child: NeuraStartupAvatar(animate: false)),
        ),
      );
    }
    return MaterialApp(
      title: 'Neura',
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: Builder(
          builder: (context) => Scaffold(
                  body: SafeArea(
                      child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(24),
                      children: [
                        Text('Welcome to Neura',
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 24),
                        FilledButton(
                            onPressed: _loading ? null : () => _owner(context),
                            child: const Text('Open my Neura')),
                        if (!_ownerStarted)
                          OutlinedButton(
                              onPressed: _loading
                                  ? null
                                  : () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                          builder: (_) => const _GuestHome())),
                              child: const Text('Continue as guest')),
                        if (_error != null) Text(_error!),
                      ]),
                ),
              )))),
    );
  }
}

class _GuestHome extends StatelessWidget {
  const _GuestHome();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Guest session')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(24), children: [
          const Text(
              'Try a small step or a gentle reminder. Your work disappears when you leave.'),
          ListTile(
              title: const Text('Plan a small step'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const WellbeingSessionScreen()))),
          ListTile(
              title: const Text('Try a gentle reminder'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      const WellbeingSessionScreen(reminder: true)))),
          OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('End guest session')),
        ])),
      );
}
