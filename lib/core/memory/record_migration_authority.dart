import 'package:flutter/material.dart';

import '../../dreams/services/dream_service.dart';
import '../../dreams/services/dream_theme_service.dart';
import '../../persona/services/neura_audience_service.dart';
import '../../profiles/local_profile_service.dart';
import '../../reliability/safe_boot.dart';
import '../../services/app_lock_prefs.dart';
import '../../services/local_journal_store.dart';
import '../../services/local_owner_login.dart';
import '../../startup/journal_dream_migration.dart';
import '../../startup/neura_prefs_cache.dart';
import '../../startup/startup_access_gate.dart';
import '../../widgets/auth_guard.dart';
import 'memory_crypto.dart';
import 'record_migration_revocation.dart';

final class RecordMigrationDenied extends StateError {
  RecordMigrationDenied() : super('Owner migration authorization expired.');
}

/// Only the private owner screen can construct a grant; it never returns one.
final class RecordMigrationGrant {
  RecordMigrationGrant._(this._valid);
  final bool Function() _valid;
  bool _started = false;
  bool _closed = false;
  static const _keys = {
    LocalJournalStore.storageKey,
    DreamService.storageKey,
    DreamThemeService.storageKey,
  };

  void beginAttempt() {
    if (_closed || _started || !_valid()) throw RecordMigrationDenied();
    _started = true;
  }

  void requireCurrentFor(String key) {
    if (_closed || !_started || !_keys.contains(key) || !_valid()) {
      throw RecordMigrationDenied();
    }
  }

  void close() => _closed = true;
}

/// Invalidate grants synchronously on navigation, even transient overlays.
class RecordMigrationRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      RecordMigrationRevocation.revoke(invalidateCaches: false);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      RecordMigrationRevocation.revoke(invalidateCaches: false);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      RecordMigrationRevocation.revoke(invalidateCaches: false);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      RecordMigrationRevocation.revoke(invalidateCaches: false);
}

/// Startup-only interstitial, inside the actual authenticated owner route.
/// No dashboard child mounts until the owner completes or defers this step.
/// The owner can defer without deleting or exposing any legacy records.
class OwnerRecordMigrationGate extends StatefulWidget {
  const OwnerRecordMigrationGate({super.key, required this.child});
  final Widget child;

  @override
  State<OwnerRecordMigrationGate> createState() =>
      _OwnerRecordMigrationGateState();
}

class _OwnerRecordMigrationGateState extends State<OwnerRecordMigrationGate>
    with WidgetsBindingObserver {
  // Across remounts: a revoked attempt retains this latch until its native
  // operations settle. Revocation alone cannot admit a second attempt.
  static Object? _inFlight;
  final _password = TextEditingController();
  ModalRoute<dynamic>? _route;
  late final int _lockRevision;
  bool _checking = true;
  bool _done = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _lockRevision = AppLockPrefsController.instance.migrationRevision;
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_revoke);
    SafeBoot.instance.restartRequired.addListener(_revoke);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prepare();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _revoke() => RecordMigrationRevocation.revoke();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _revoke();
  }

  bool get _baseEligible {
    if (!mounted ||
        _done ||
        _route?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        RecordMigrationRevocation.restricted ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        NeuraPrefsCache.prefsOrNull == null ||
        LocalProfileService.instance.enabled ||
        LocalProfileService.instance.busy) {
      return false;
    }
    final lock = AppLockPrefsController.instance;
    return StartupAccessGate.authenticatedOwnerOf(context) &&
        lock.migrationReady &&
        lock.migrationRevision == _lockRevision &&
        AuthGuard.migrationUnlockedOf(context,
            lockRequired: lock.enabled.value);
  }

  bool get _eligible =>
      _baseEligible && NeuraAudienceService.instance.migrationAdultResolved;

  Future<void> _prepare() async {
    try {
      if (!_baseEligible) {
        if (mounted) setState(() => _done = true);
        return;
      }
      // Audience initialization is read-only. No legacy records or keys are
      // accessed here. Unresolved or restricted workspaces are ineligible.
      await NeuraAudienceService.instance.load();
      if (!_eligible) {
        if (mounted) setState(() => _done = true);
        return;
      }
      final epoch = RecordMigrationRevocation.epoch;
      final pending = await LocalJournalStore.hasPendingMigration() ||
          await DreamService.instance.hasPendingMigration() ||
          await DreamThemeService.instance.hasPendingMigration();
      if (!mounted) return;
      if (!_eligible || epoch != RecordMigrationRevocation.epoch) {
        setState(() => _done = true);
        return;
      }
      if (!pending) setState(() => _done = true);
    } catch (_) {
      if (mounted) {
        setState(() => _message =
            'Migration status unavailable. Your records have not been migrated.');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _authorize() async {
    if (!_eligible || _busy || _inFlight != null || _password.text.isEmpty) {
      if (mounted) {
        setState(() => _message = 'Migration is unavailable in this session.');
      }
      return;
    }
    final attempt = Object();
    _inFlight = attempt;
    final epoch = RecordMigrationRevocation.epoch;
    final profileEpoch = LocalProfileService.instance.epoch;
    final keyGeneration = MemoryCrypto.generation;
    bool valid() =>
        _eligible &&
        identical(_inFlight, attempt) &&
        epoch == RecordMigrationRevocation.epoch &&
        profileEpoch == LocalProfileService.instance.epoch &&
        keyGeneration == MemoryCrypto.generation;
    final password = _password.text;
    _password.clear();
    setState(() {
      _busy = true;
      _message = null;
    });
    RecordMigrationGrant? grant;
    try {
      // The labeled action is the explicit approval; fresh read-only password
      // verification is independent of remembered device authentication.
      if (!valid() ||
          !await LocalOwnerLogin.instance.verifyForMigration(password) ||
          !valid()) {
        throw RecordMigrationDenied();
      }
      grant = RecordMigrationGrant._(valid);
      await migrateJournalAndDreamRecords(grant);
      if (!valid()) throw RecordMigrationDenied();
      if (mounted) setState(() => _done = true);
    } catch (_) {
      if (mounted) {
        setState(() => _message =
            'Migration did not complete. Records were not discarded without a verified encrypted copy. Retry or defer.');
      }
    } finally {
      grant?.close();
      if (identical(_inFlight, attempt)) _inFlight = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _defer() {
    _revoke();
    _password.clear();
    setState(() => _done = true);
  }

  @override
  void dispose() {
    _revoke();
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_revoke);
    SafeBoot.instance.restartRequired.removeListener(_revoke);
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: const Text('Protect older records')),
        body: SafeArea(
            child: Center(
                child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Text(
                    'Convert older journal, dream journal and dream theme records to local encrypted storage. A plain-text copy is removed only after the encrypted copy is verified. No cloud transfer. You may defer; pending records will remain unavailable until migration succeeds.'),
                TextField(
                    key: const Key('migration-password'),
                    controller: _password,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    enabled: !_busy,
                    decoration:
                        const InputDecoration(labelText: 'Owner password')),
                if (_message != null) Text(_message!, semanticsLabel: _message),
                FilledButton(
                    onPressed: _busy ? null : _authorize,
                    child: const Text('Authorize local migration')),
                OutlinedButton(
                    onPressed: _busy ? null : _defer,
                    child: const Text('Defer migration')),
                if (_busy)
                  TextButton(
                      onPressed: _revoke,
                      child: const Text('Cancel authorization')),
              ]),
        ))),
      ),
    );
  }
}
