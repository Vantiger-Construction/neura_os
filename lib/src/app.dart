import '../core/memory/record_migration_authority.dart';
import '../teaching/teach_neura_screen.dart';
import '../companion_tools/companion_privacy_shell.dart';
import 'package:flutter/material.dart';
import '../profiles/local_profile_gate.dart';
import '../profiles/local_profile_service.dart';

import '../avatar/avatar_route_observer.dart';
import '../care/services/clinic_contact_route_observer.dart';
import '../core/neura_event_bus.dart';
import '../wearables/wearable_route_observer.dart';
import '../modules/core/error_handler.dart';
import '../modules/vault/vault_restore_route_observer.dart';
import '../modules/human/human_prefs.dart';
import '../modules/human/human_prefs_controller.dart';
import '../modules/human/human_media_query.dart';
import '../startup/neura_boot_screen.dart';
import '../startup/startup_access_gate.dart';
import '../theme/app_theme.dart';
import 'shell/neura_shell.dart';
import '../neura_shell/neura_shell_root.dart';

class NeuroCompanionApp extends StatelessWidget {
  const NeuroCompanionApp({super.key});

  /// NeuraShellOverlay wraps MaterialApp's Navigator from outside (via
  /// MaterialApp.builder), so any context captured inside NeuraShellOverlay
  /// can never resolve Navigator.of(context) — the Navigator is a descendant,
  /// not an ancestor, of that context. This key gives call sites like
  /// NeuraRoomSelectorSheet a context that's actually inside the Navigator.
  static final navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => StartupAccessGate(
        ownerBuilder: (hasPassword) => _OwnerApp(hasPassword: hasPassword),
      );
}

class _OwnerApp extends StatelessWidget {
  const _OwnerApp({required this.hasPassword});
  final bool hasPassword;

  static ThemeMode _themeModeFor(NeuraThemePref pref) {
    switch (pref) {
      case NeuraThemePref.dark:
        return ThemeMode.dark;
      case NeuraThemePref.light:
        return ThemeMode.light;
      case NeuraThemePref.system:
        return ThemeMode.system;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HumanPrefs>(
      valueListenable: HumanPrefsController.instance.prefs,
      builder: (context, prefs, _) {
        final highContrast = prefs.highContrast ||
            (MediaQuery.maybeOf(context)?.highContrast ?? false);
        return MaterialApp(
          navigatorKey: NeuroCompanionApp.navigatorKey,
          navigatorObservers: [
            RecordMigrationRouteObserver(),
            AvatarRouteObserver(NeuraEventBus.I),
            clinicContactRouteObserver,
            wearableRouteObserver,
            vaultRestoreRouteObserver,
            teachNeuraRouteObserver,
          ],
          title: 'Neura OS',
          themeMode: _themeModeFor(prefs.theme),
          theme: AppTheme.light(
            highContrast: highContrast,
            accent: prefs.accent,
          ),
          darkTheme: AppTheme.dark(
            highContrast: highContrast,
            accent: prefs.accent,
          ),
          highContrastTheme:
              AppTheme.light(highContrast: true, accent: prefs.accent),
          highContrastDarkTheme:
              AppTheme.dark(highContrast: true, accent: prefs.accent),
          scaffoldMessengerKey: ErrorHandler.scaffoldMessengerKey,
          builder: (context, child) {
            final mediaQuery = applyHumanAccessibilityPreferences(
              MediaQuery.of(context),
              prefs,
            );
            return CompanionPrivacyShell(
                child: NeuraShellRoot(
              child: MediaQuery(
                data: mediaQuery,
                child: ListenableBuilder(
                    listenable: LocalProfileService.instance,
                    builder: (_, __) => LocalProfileGate(
                            child: NeuraAmbientShell(
                          child: child ?? const SizedBox.shrink(),
                        ))),
              ),
            ));
          },
          // NeuraBootScreen owns startup sequencing and fades into EnhancedNavigation.
          home: NeuraBootScreen(hasOwnerPassword: hasPassword),
        );
      },
    );
  }
}
