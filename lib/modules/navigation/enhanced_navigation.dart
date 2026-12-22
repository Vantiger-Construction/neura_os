import '../../companion_tools/companion_privacy.dart';
import '../../day_companion/day_companion_screen.dart';
import '../../companion_tools/companion_tools_screen.dart';
import '../../planning/neura_daily_plan_screen.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/supabase_config.dart';
import '../../neura_shell/app_map/neura_app_map.dart';
import '../../neura_shell/neura_shell.dart';
import '../../neura_shell/neura_shell_state.dart';
import '../../neura_shell/models/neura_room.dart';
import '../../services/ambient_listening_prefs.dart';
import '../../services/auth_service.dart';
import '../../services/neura_companion_presence.dart';
import '../../services/update_check_service.dart';
import '../../services/wake_word_prefs.dart';
import '../../avatar/neura_avatar_runtime_bridge.dart';
import '../../avatar/presence_relay/neura_presence_relay.dart';
import '../../src/shell/shell_prefs.dart';

import '../../care/screens/neura_care_loop_screen.dart';
import '../../dreams/screens/dream_show2_screen.dart';
import '../../insights/screens/weekly_snapshot_screen.dart';
import '../../modules/humor/joke_screen.dart';
import '../../modules/money/money_manager_screen.dart';
import '../../modules/therapy/therapy_path_screen.dart';
import '../../modules/mood/mood_checkin_screen.dart';
import '../../modules/mood/mood_history_screen.dart';
import '../../modules/pay_it_forward/pay_it_forward_screen.dart';
import '../../modules/quests/quest_mode_screen.dart';
import '../../modules/support/support_center_screen.dart';
import '../../modules/support/wellbeing_home_card.dart';
import '../../modules/support/human_support_screen.dart';
import '../../modules/timeline/life_timeline_screen.dart';
import '../../modules/vault/memory_vault_screen.dart';
import '../../os_shell/screens/os_shell_home_screen.dart';
import '../review/weekly_review_screen.dart';
import '../../screens/dream_journal_calendar_screen.dart';
import '../../screens/monthly_dream_show_screen.dart';
import '../../screens/dream_visualizer_screen.dart';
import '../../screens/journal_prompt_screen.dart';
import '../../screens/voice_journal_screen.dart';
import '../../adaptive_intent/neura_live_signal_adapter.dart';
import '../../dashboard/widgets/proactive_banner_card.dart';
import '../../intelligence/intelligence_center_screen.dart';
import '../../living_intelligence/decision_path_screen.dart';
import '../../living_intelligence/trusted_devices_screen.dart';
import '../../insights/services/weekly_summarist_service.dart';
import '../../notifications/neura_notifications_prefs.dart';
import '../../notifications/neura_notifications_service.dart';
import '../../reliability/safe_boot.dart';
import '../../services/ambient_listening_service.dart';
import '../../services/wake_word_listener_service.dart';
import '../../services/neura_startup_voice_prefs.dart';
import '../../services/neura_startup_voice_setup.dart';
import '../../src/modules/legacy/legacy_deadman_service.dart';
import '../../widgets/ambient_recording_badge.dart';
import '../../src/modules/legacy/legacy_home_screen.dart';
import '../../src/modules/settings/settings.dart';
import '../chat/neura_chat_screen.dart';
import '../diagnostics/diagnostics_screen.dart';
import 'presence_navigation_shell.dart';
import '../camera_hawk/camera_hawk_screen.dart';

class EnhancedNavigation extends StatefulWidget {
  const EnhancedNavigation({super.key});

  @override
  State<EnhancedNavigation> createState() => _EnhancedNavigationState();
}

class _EnhancedNavigationState extends State<EnhancedNavigation> {
  static bool _startupVoiceOpened = false;
  Timer? _voiceStartupTimer;
  static const List<Widget> _destinationPages = <Widget>[
    SizedBox.shrink(),
    OsShellHomeScreen(),
    NeuraCareLoopScreen(),
    _MemoryHub(),
    SettingsScreen(),
  ];

  int _index = 0;
  NeuraShellState? _shellState;
  bool _avatarDocked = false;
  Stream<dynamic>? _authStateChanges;
  late final List<PresenceCommand> _commandCatalog;

  bool get _optionalHooksAllowed =>
      !SafeBoot.instance.safeMode.value && !CompanionPrivacy.active.value;

  @override
  void initState() {
    super.initState();
    _commandCatalog = _buildCommandCatalog();
    NeuraCompanionPresence.instance.state.addListener(_publishAvatarState);
    ShellPrefsController.instance.prefs.addListener(_publishAvatarState);
    // Legacy Guard (dead-man's-switch) can be enabled from Legacy Vault ->
    // Legacy Guard; this is the startup check that actually detects an
    // overdue check-in and offers to release capsules. No-ops if disabled.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_optionalHooksAllowed) return;
      unawaited(LegacyDeadmanService.instance.maybePromptOnStartup(context));
    });

    // Safe Mode deliberately avoids optional native, network, and proactive
    // work. Startup already suppresses these services; keep the dashboard's
    // post-boot hooks from silently starting them again after navigation.
    if (!_optionalHooksAllowed) return;

    // After the dashboard settles, a saved startup-voice opt-in opens the
    // foreground voice route. Other optional capture preferences stay separate.
    _voiceStartupTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted || !_optionalHooksAllowed) return;
      if (NeuraStartupVoicePrefs.instance.enabled.value) {
        if (_startupVoiceOpened ||
            SafeBoot.instance.restartRequired.value ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            !(ModalRoute.of(context)?.isCurrent ?? true)) {
          return;
        }
        _startupVoiceOpened = true;
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const NeuraChatScreen(startWithVoice: true),
          settings: const RouteSettings(name: '/startup-voice'),
        ));
        return;
      }
      unawaited(AmbientListeningService.instance.greetAndStartListening());
      // Same "let the window/engine settle first" reasoning as the greeting
      // above -- this is also a native voice subsystem starting for the
      // first time. Opt-in and off by default; start() itself checks the
      // pref and no-ops if the user hasn't enabled it.
      unawaited(WakeWordListenerService.instance.start());
    });
    // Cadence-gated, at most once per week -- see WeeklySummaristService's
    // doc comment for why this is the right (and only reasonable) place to
    // fire it. No BuildContext needed: it only writes to prefs, never shows
    // UI itself.
    unawaited(_generateWeeklySummaryThenMaybeNotify());
    unawaited(_maybeNotifyLegacyOverdue());
    unawaited(_reconfirmDailyMoodNudgeSchedule());
    unawaited(_checkForUpdate());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = NeuraShell.of(context);
    if (identical(_shellState, shell)) return;
    final previous = _shellState;
    if (_avatarDocked && previous != null) {
      unawaited(previous.setAvatarDockedInApp(false));
    }
    previous?.removeListener(_publishAvatarState);
    _shellState = shell;
    shell.addListener(_publishAvatarState);
    _avatarDocked = true;
    unawaited(shell.setAvatarDockedInApp(true));
    _publishAvatarState();
    // Opt-in: connects only when launched by Start-NeuraPresenceBridge.ps1.
    NeuraPresenceRelayPublisher.startFromEnvironment();
  }

  @override
  void dispose() {
    _voiceStartupTimer?.cancel();
    final shell = _shellState;
    shell?.removeListener(_publishAvatarState);
    NeuraCompanionPresence.instance.state.removeListener(_publishAvatarState);
    ShellPrefsController.instance.prefs.removeListener(_publishAvatarState);
    if (_avatarDocked && shell != null) {
      unawaited(shell.setAvatarDockedInApp(false));
    }
    super.dispose();
  }

  void _publishAvatarState() {
    final shell = _shellState;
    if (shell == null) return;
    NeuraAvatarRuntimeBridge.instance.publish(
      room: shell.room,
      phase: NeuraCompanionPresence.instance.state.value.phase,
      preferences: ShellPrefsController.instance.prefs.value,
    );
  }

  /// Wraps WeeklySummaristService's own app-open hook so a notification can
  /// fire right after a *fresh* generation -- checks freshness after, rather
  /// than threading a callback through the existing service, so this stays
  /// purely additive to it.
  Future<void> _generateWeeklySummaryThenMaybeNotify() async {
    if (!_optionalHooksAllowed) return;
    await WeeklySummaristService.instance.maybeGenerateOnAppOpen();
    if (!_optionalHooksAllowed) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.weeklyReviewReadyEnabled) {
      return;
    }
    final fresh = await WeeklySummaristService.instance.currentIfFresh();
    if (fresh == null) return;
    if (DateTime.now().difference(fresh.generatedAt) >
        const Duration(minutes: 1)) {
      return;
    }
    if (!_optionalHooksAllowed) return;
    await NeuraNotificationsService.instance
        .showWeeklyReviewReadyNotification();
  }

  Future<void> _maybeNotifyLegacyOverdue() async {
    if (!_optionalHooksAllowed) return;
    if (!NeuraNotificationsPrefsController
        .instance.prefs.value.legacyOverdueEnabled) {
      return;
    }
    final overdue = await LegacyDeadmanService.instance.isOverdue();
    if (!overdue || !_optionalHooksAllowed) return;
    await NeuraNotificationsService.instance.showLegacyOverdueNotification();
  }

  /// Windows' own notification platform keeps a daily-repeating scheduled
  /// toast alive across app restarts once scheduled, but re-asserting it on
  /// every app open is cheap and guards against it having been lost (e.g.
  /// after a rebuild/reinstall).
  Future<void> _reconfirmDailyMoodNudgeSchedule() async {
    if (!_optionalHooksAllowed) return;
    final prefs = NeuraNotificationsPrefsController.instance.prefs.value;
    if (!prefs.dailyMoodNudgeEnabled) return;
    await NeuraNotificationsService.instance.scheduleDailyMoodNudge(
      TimeOfDay(
        hour: prefs.dailyMoodNudgeHour,
        minute: prefs.dailyMoodNudgeMinute,
      ),
    );
  }

  Future<void> _checkForUpdate() async {
    if (!_optionalHooksAllowed) return;
    final update = await UpdateCheckService.instance.checkForUpdate();
    if (update == null || !mounted || !_optionalHooksAllowed) return;
    ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        content: Text(
          'Neura ${update.tag} is available - you\'re on an older build.',
        ),
        actions: [
          TextButton(
            onPressed: () => launchUrl(
              Uri.parse(update.htmlUrl),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('View'),
          ),
          TextButton(
            onPressed: () =>
                ScaffoldMessenger.of(context).hideCurrentMaterialBanner(),
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }

  void _openChat() {
    _openRoute('/chat', (_) => const NeuraChatScreen());
  }

  /// One tap from Neura's corner: the chat opens already listening.
  void _openVoice() {
    if (SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      return;
    }
    _openRoute(
      '/chat-voice',
      (_) => const NeuraChatScreen(listenNow: true),
    );
  }

  Future<void> _setListenOnOpen(bool value) async {
    try {
      await NeuraStartupVoiceSetup.setEnabled(
        value,
        stillWanted: () => mounted,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(error is StateError
            ? error.message.toString()
            : 'Could not change the listening setting. You can still type.'),
      ));
    }
  }

  void _openDiagnostics() {
    _openRoute('/diagnostics', (_) => const DiagnosticsScreen());
  }

  void _openRoute(String routeName, WidgetBuilder builder, {NeuraRoom? room}) {
    final shell = _shellState;
    if (room != null && shell != null && shell.isLoaded) {
      unawaited(shell.setRoom(room));
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: builder,
        settings: RouteSettings(name: routeName),
      ),
    );
  }

  void _onTab(int i) {
    NeuraAdaptiveActivityTracker.instance.recordSurfaceVisit('primary_tab_$i');
    if (_index != i) setState(() => _index = i);

    // Optional magic: sync rooms to tabs, so the OS "moves" with you.
    final shell = _shellState ?? NeuraShell.of(context);
    if (!shell.isLoaded) return;
    if (shell.autoRoomSync) {
      unawaited(shell.setRoom(_roomForIndex(i)));
    }
  }

  NeuraRoom _roomForIndex(int i) {
    switch (i) {
      case 0:
        return NeuraRoom.penthouse;
      case 1:
        return NeuraRoom.penthouse;
      case 2:
        return NeuraRoom.moodDen;
      case 3:
        return NeuraRoom.reflectionBay;
      case 4:
        return NeuraRoom.moodDen;
      default:
        return NeuraRoom.penthouse;
    }
  }

  PresenceShellStatus _presenceStatus() {
    final safeMode = SafeBoot.instance.safeMode.value;
    final presence = NeuraCompanionPresence.instance.state.value;
    final voiceOptedIn = NeuraStartupVoicePrefs.instance.enabled.value ||
        AmbientListeningPrefsController.instance.enabled.value ||
        WakeWordPrefsController.instance.enabled.value;
    final voiceLabel = switch (presence.phase) {
      NeuraPresencePhase.listening when !safeMode => 'Listening locally',
      NeuraPresencePhase.speaking when !safeMode => 'Speaking locally',
      _ when safeMode => 'Voice off',
      _ when voiceOptedIn => 'Voice ready',
      _ => 'Voice off',
    };
    final cloudReady = !safeMode &&
        SupabaseConfig.isConfigured &&
        AuthService.isAvailable &&
        AuthService.currentUser != null;

    return PresenceShellStatus(
      safeMode: safeMode,
      cloudLabel: safeMode
          ? 'Cloud blocked'
          : cloudReady
              ? 'Cloud gated'
              : 'Local only',
      voiceLabel: voiceLabel,
      presenceLabel: presence.label,
      phase: presence.phase,
    );
  }

  List<PresenceCommand> _buildCommandCatalog() => buildNeuraPaletteCommands(
        openRoute: _openRoute,
        openTab: (tab) => _onTab(tab.index),
        openChat: _openChat,
        openVoice: _openVoice,
        openDiagnostics: _openDiagnostics,
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        SafeBoot.instance.safeMode,
        AmbientListeningPrefsController.instance.enabled,
        WakeWordPrefsController.instance.enabled,
        NeuraStartupVoicePrefs.instance.enabled,
        NeuraCompanionPresence.instance.state,
        ShellPrefsController.instance.prefs,
      ]),
      builder: (context, _) => StreamBuilder<dynamic>(
        // Safe Mode never subscribes to the optional cloud auth stream. The
        // local shell and its status remain fully usable without touching a
        // cloud-backed singleton.
        stream: SafeBoot.instance.safeMode.value
            ? null
            : (_authStateChanges ??= AuthService.onAuthStateChanged),
        builder: (context, _) => Scaffold(
          body: Stack(
            children: <Widget>[
              PresenceNavigationShell(
                currentIndex: _index,
                onDestinationSelected: _onTab,
                destinationPages: _destinationPages,
                commands: _commandCatalog,
                status: _presenceStatus(),
                now: const ProactiveBannerCard(),
                support: const WellbeingHomeCard(),
                onOpenNeura: _openChat,
                onListen: _openVoice,
                listenOnOpen: NeuraStartupVoiceSetup.supported
                    ? NeuraStartupVoicePrefs.instance.enabled
                    : null,
                onListenOnOpenChanged: NeuraStartupVoiceSetup.supported
                    ? (value) => unawaited(_setListenOnOpen(value))
                    : null,
                onOpenDiagnostics: _openDiagnostics,
                room: (_shellState ?? NeuraShell.of(context)).room,
                preferences: ShellPrefsController.instance.prefs.value,
              ),
              const AmbientRecordingBadge(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens [builder] pushed under [route], optionally moving to [room] first.
typedef NeuraPaletteRouteOpener = void Function(
  String route,
  WidgetBuilder builder, {
  NeuraRoom? room,
});

/// The command palette, in [NeuraAppMap.palette] order. Titles, subtitles,
/// keywords and routes come from the app map; this only adds the icon, the
/// pinned flag and the widget each command opens. Neura's own screen
/// opener reuses the same widgets (see neura_screen_targets.dart).
List<PresenceCommand> buildNeuraPaletteCommands({
  required NeuraPaletteRouteOpener openRoute,
  required void Function(NeuraAppTab tab) openTab,
  required VoidCallback openChat,
  required VoidCallback openVoice,
  required VoidCallback openDiagnostics,
}) {
  PresenceCommand command(
    String id,
    IconData icon,
    VoidCallback onSelected, {
    bool pinned = false,
  }) {
    final screen = NeuraAppMap.byId(id);
    return PresenceCommand(
      id: screen.id,
      title: screen.title,
      subtitle: screen.purpose,
      icon: icon,
      keywords: screen.keywords,
      pinned: pinned,
      onSelected: onSelected,
    );
  }

  VoidCallback route(String id, WidgetBuilder builder, {NeuraRoom? room}) =>
      () => openRoute(NeuraAppMap.byId(id).route!, builder, room: room);

  return <PresenceCommand>[
    command(
      'companion-tools',
      Icons.handyman_outlined,
      route('companion-tools', (_) => const CompanionToolsScreen()),
      pinned: true,
    ),
    command(
      'camera-hawk',
      Icons.videocam_outlined,
      route('camera-hawk', (_) => const CameraHawkScreen()),
    ),
    command(
      'day-companion',
      Icons.hearing,
      route('day-companion', (_) => const DayCompanionScreen()),
    ),
    command('talk', Icons.chat_bubble_outline, openChat),
    command('talk-voice', Icons.mic_none_rounded, openVoice),
    command(
      'care-loop',
      Icons.spa_outlined,
      () => openTab(NeuraAppTab.care),
      pinned: true,
    ),
    command(
      'journal-prompt',
      Icons.edit_note,
      route(
        'journal-prompt',
        (_) => JournalPromptScreen(),
        room: NeuraRoom.reflectionBay,
      ),
      pinned: true,
    ),
    command(
      'mood-check-in',
      Icons.favorite_border,
      route(
        'mood-check-in',
        (_) => const MoodCheckInScreen(),
        room: NeuraRoom.moodDen,
      ),
      pinned: true,
    ),
    command(
      'rooms',
      Icons.holiday_village_outlined,
      () => openTab(NeuraAppTab.spaces),
      pinned: true,
    ),
    command(
      'daily-plan',
      Icons.checklist,
      route('daily-plan', (_) => const NeuraDailyPlanScreen()),
      pinned: true,
    ),
    command(
      'intelligence',
      Icons.hub_outlined,
      route('intelligence', (_) => const NeuraIntelligenceCenterScreen()),
    ),
    command(
      'mood-history',
      Icons.timeline,
      route('mood-history', (_) => const MoodHistoryScreen()),
    ),
    command(
      'weekly-snapshot',
      Icons.insights,
      route('weekly-snapshot', (_) => const WeeklySnapshotScreen()),
    ),
    command(
      'weekly-review',
      Icons.auto_awesome_outlined,
      route('weekly-review', (_) => const WeeklyReviewScreen()),
    ),
    command(
      'voice-journal',
      Icons.mic_none,
      route(
        'voice-journal',
        (_) => const VoiceJournalScreen(),
        room: NeuraRoom.reflectionBay,
      ),
    ),
    command(
      'dreams',
      Icons.auto_awesome,
      route('dreams', (_) => const _DreamHub(), room: NeuraRoom.dreamAtrium),
    ),
    command(
      'legacy',
      Icons.auto_stories,
      route(
        'legacy',
        (_) => const LegacyHomeScreen(),
        room: NeuraRoom.legacyVault,
      ),
    ),
    command(
      'memory-vault',
      Icons.lock_outline,
      route('memory-vault', (_) => const MemoryVaultScreen()),
    ),
    command(
      'timeline',
      Icons.history_edu_outlined,
      route('timeline', (_) => const LifeTimelineScreen()),
    ),
    command(
      'support',
      Icons.health_and_safety_outlined,
      route('support', (_) => const SupportCenterScreen()),
    ),
    command(
      'wellbeing',
      Icons.spa_outlined,
      route(
        'wellbeing',
        (_) => Scaffold(
          appBar: AppBar(title: const Text('Everyday wellbeing support')),
          body: const SafeArea(
            child: SingleChildScrollView(child: WellbeingHomeCard()),
          ),
        ),
      ),
    ),
    command(
      'urgent-human-support',
      Icons.support_agent,
      route(
        'urgent-human-support',
        (_) => const HumanSupportScreen(urgentOnly: true),
      ),
    ),
    command(
      'pay-it-forward',
      Icons.volunteer_activism_outlined,
      route('pay-it-forward', (_) => const PayItForwardScreen()),
    ),
    command(
      'quests',
      Icons.flag_outlined,
      route('quests', (_) => const QuestModeScreen()),
    ),
    command(
      'jokes',
      Icons.mood_outlined,
      route('jokes', (_) => const JokeScreen()),
    ),
    command(
      'therapy-journal',
      Icons.self_improvement_outlined,
      route('therapy-journal', (_) => const TherapyPathScreen()),
    ),
    command(
      'money',
      Icons.account_balance_wallet_outlined,
      route('money', (_) => const MoneyManagerScreen()),
    ),
    command(
      'decision-path',
      Icons.route_outlined,
      route('decision-path', (_) => const DecisionPathScreen()),
    ),
    command(
      'trusted-devices',
      Icons.verified_user_outlined,
      route('trusted-devices', (_) => const TrustedDevicesScreen()),
    ),
    command('diagnostics', Icons.monitor_heart_outlined, openDiagnostics),
    command(
      'controls',
      Icons.tune_outlined,
      () => openTab(NeuraAppTab.controls),
    ),
  ];
}

class _MemoryHub extends StatelessWidget {
  const _MemoryHub();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Memory')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Text(
            'Your journal and encrypted memories stay local-first. Choose what '
            'to record, review, export, or preserve.',
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.edit_note),
              title: const Text('Get a prompt'),
              subtitle: const Text('Write privately with a time-aware prompt.'),
              onTap: () {
                final shell = NeuraShell.of(context);
                if (shell.isLoaded) shell.setRoom(NeuraRoom.reflectionBay);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => JournalPromptScreen()),
                );
              },
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.mic_none),
              title: const Text('Voice journal'),
              subtitle: const Text(
                'Record only after opening the visible microphone screen.',
              ),
              onTap: () {
                final shell = NeuraShell.of(context);
                if (shell.isLoaded) shell.setRoom(NeuraRoom.reflectionBay);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VoiceJournalScreen()),
                );
              },
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.favorite_border),
              title: const Text('Mood check‑in'),
              subtitle: const Text('Quick emotional snapshot.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MoodCheckInScreen()),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Memory Vault'),
              subtitle: const Text('Encrypted notes for what matters.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MemoryVaultScreen(),
                  settings: const RouteSettings(name: '/memory/vault'),
                ),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history_edu_outlined),
              title: const Text('Life Timeline'),
              subtitle: const Text('Your life, one event at a time.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const LifeTimelineScreen(),
                  settings: const RouteSettings(name: '/memory/timeline'),
                ),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('Legacy Vault'),
              subtitle: const Text('Messages and memories for future-you.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const LegacyHomeScreen(),
                  settings: const RouteSettings(name: '/memory/legacy'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DreamHub extends StatelessWidget {
  const _DreamHub();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Dreams')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Dream hub: visualizer, calendar, and monthly "show" compilation.',
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.auto_awesome),
              title: const Text('Dream Visualizer'),
              subtitle: const Text('Timeline of dream scenes.'),
              onTap: () {
                final shell = NeuraShell.of(context);
                if (shell.isLoaded) shell.setRoom(NeuraRoom.dreamAtrium);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => DreamVisualizerScreen()),
                );
              },
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.calendar_month),
              title: const Text('Dream Calendar'),
              subtitle: const Text('Browse dreams by date.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => DreamJournalCalendarScreen()),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.movie_filter_outlined),
              title: const Text('Monthly Dream Show'),
              subtitle: const Text('Auto-compiled highlight reel.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => MonthlyDreamShowScreen()),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.category_outlined),
              title: const Text('Dream Themes'),
              subtitle: const Text('Recurring themes across your dream log.'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DreamShow2Screen()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
