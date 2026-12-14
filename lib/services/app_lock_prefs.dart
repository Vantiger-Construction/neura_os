import '../core/memory/record_migration_revocation.dart';
import 'package:flutter/foundation.dart';

import '../modules/core/app_log.dart';
import '../startup/neura_prefs_cache.dart';

/// Whether Neura should require device authentication (biometrics or
/// PIN/password) before showing the dashboard.
///
/// Off by default — this is opt-in so existing local-only installs never
/// get locked out by a change they didn't ask for. This device choice is
/// independent of optional cloud account configuration and sign-in.
class AppLockPrefsController {
  AppLockPrefsController._();

  static final AppLockPrefsController instance = AppLockPrefsController._();

  static const _prefsKey = 'neura.security.applock.v1';

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  bool _migrationReady = false;
  int _migrationRevision = 0;
  bool get migrationReady => _migrationReady;
  int get migrationRevision => _migrationRevision;

  Future<void> init() async {
    RecordMigrationRevocation.revoke();
    _migrationReady = false;
    final revision = ++_migrationRevision;
    try {
      final sp = NeuraPrefsCache.prefs;
      await sp.reload();
      if (revision != _migrationRevision) return;
      enabled.value = sp.getBool(_prefsKey) ?? false;
      _migrationReady = true;
    } catch (e, st) {
      await AppLog.instance.caught('app_lock_prefs_init_failed', e, st);
    }
  }

  Future<void> setEnabled(bool value) async {
    RecordMigrationRevocation.revoke();
    _migrationReady = false; // Require a fresh startup lock resolution.
    ++_migrationRevision;
    enabled.value = value;
    try {
      final sp = NeuraPrefsCache.prefs;
      await sp.setBool(_prefsKey, value);
    } catch (e, st) {
      await AppLog.instance.caught('app_lock_prefs_update_failed', e, st);
    }
  }

  void resetAfterDataWipe() {
    RecordMigrationRevocation.revoke();
    _migrationReady = false;
    ++_migrationRevision;
    enabled.value = false;
  }
}
