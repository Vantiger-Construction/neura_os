// lib/neura_shell/app_map/neura_app_map.dart
//
// Neura's map of her own app: one entry for every screen a person can reach
// from the command palette, a home tab or a voice command.
//
// The command palette takes its titles, subtitles, keywords and routes from
// here, and tests check that voice destinations only name routes listed
// here, so the lists cannot drift apart. Later, the same entries tell the
// AI model what each screen is for and whether Neura may open it herself.
//
// The map holds reviewed descriptions only. It never holds a person's data,
// and it grants nothing: tool policy is still checked when an action runs.

/// The home tabs, in the order the navigation shell shows them.
enum NeuraAppTab {
  today('Today'),
  talk('Talk'),
  journal('Journal'),
  insights('Insights'),
  you('You');

  const NeuraAppTab(this.label);

  final String label;
}

/// The part of a person's wellbeing a screen serves.
enum NeuraAppArea {
  talk('Talk'),
  care('Care'),
  reflect('Reflect'),
  plan('Plan'),
  joy('Joy'),
  memory('Memory'),
  safety('Safety'),
  settings('Settings');

  const NeuraAppArea(this.label);

  final String label;
}

/// What Neura may do with a screen on a person's behalf.
enum NeuraScreenAccess {
  /// Neura may explain it and, once that tool exists, open it herself.
  open,

  /// Neura may explain it and give directions, but the person opens it.
  /// Used for screens that change settings, devices, money, consent or the
  /// microphone, or that hold diagnostics.
  guideOnly,
}

/// One screen of the app.
class NeuraAppScreen {
  const NeuraAppScreen({
    required this.id,
    required this.title,
    required this.purpose,
    required this.area,
    required this.access,
    this.route,
    this.tab,
    this.voicePhrase,
    this.keywords = const <String>[],
    this.private = false,
    this.inPalette = true,
  }) : assert(route != null || tab != null, 'A screen must be reachable.');

  /// Stable id. Matches the command palette id where there is one.
  final String id;
  final String title;

  /// One plain sentence on what the screen is for. Shown as the palette
  /// subtitle.
  final String purpose;
  final NeuraAppArea area;
  final NeuraScreenAccess access;

  /// The route name the screen is pushed under, if it is pushed.
  final String? route;

  /// The home tab that shows the screen, if it lives in a tab.
  final NeuraAppTab? tab;

  /// The chat voice command that opens the screen, if there is one.
  final String? voicePhrase;
  final List<String> keywords;

  /// Whether the screen shows a person's own entries (journal, moods,
  /// money, memories). Opening it never shares them with the AI model.
  final bool private;

  /// Whether the command palette lists the screen.
  final bool inPalette;
}

abstract final class NeuraAppMap {
  /// Every screen, in command palette order, then the screens that only
  /// voice commands or other screens reach.
  static const List<NeuraAppScreen> screens = <NeuraAppScreen>[
    NeuraAppScreen(
      id: 'talk',
      title: 'Talk to Neura',
      purpose: 'Plan, reflect, or reset with Neura.',
      area: NeuraAppArea.talk,
      access: NeuraScreenAccess.open,
      route: '/chat',
      keywords: <String>['chat', 'companion', 'assistant'],
    ),
    NeuraAppScreen(
      id: 'talk-voice',
      title: 'Speak to Neura',
      purpose: 'Opens with the microphone already listening.',
      area: NeuraAppArea.talk,
      access: NeuraScreenAccess.guideOnly,
      route: '/chat-voice',
      keywords: <String>['voice', 'mic', 'microphone', 'speak'],
    ),
    NeuraAppScreen(
      id: 'care-loop',
      title: 'Neura Care Loop',
      purpose: 'Notice, steady, and choose one next step.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/care/loop',
      keywords: <String>['care', 'grounding', 'wellbeing'],
    ),
    NeuraAppScreen(
      id: 'mood-check-in',
      title: 'Mood Check-In',
      purpose: 'Save a private emotional snapshot.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/care/mood-check-in',
      voicePhrase: 'open mood check-in',
      keywords: <String>['mood', 'feeling', 'check in'],
    ),
    NeuraAppScreen(
      id: 'journal-prompt',
      title: 'Journal Prompt',
      purpose: 'Write privately with a time-aware prompt.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/memory/journal-prompt',
      voicePhrase: 'open journal',
      keywords: <String>['journal', 'write', 'reflection'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'daily-plan',
      title: 'Plan my day',
      purpose: 'Preview a private checklist and track your progress.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.open,
      route: '/care/daily-plan',
      keywords: <String>['daily', 'goal', 'steps', 'plan'],
    ),
    NeuraAppScreen(
      id: 'planner',
      title: 'My planner',
      purpose: 'Appointments, bills that are due, events and notes, with '
          'reminders.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.open,
      route: '/care/planner',
      keywords: <String>[
        'planner',
        'calendar',
        'appointment',
        'bill',
        'schedule',
        'reminder',
      ],
      private: true,
    ),
    NeuraAppScreen(
      id: 'wellbeing',
      title: 'Everyday wellbeing support',
      purpose: 'Settle, take one step, or reach someone.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/care/wellbeing',
      keywords: <String>[
        'wellbeing',
        'mental health',
        'stress',
        'overwhelmed',
        'calm',
      ],
    ),
    NeuraAppScreen(
      id: 'practices',
      title: 'Practices',
      purpose: 'Breathing, grounding, writing and other short practices.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/practices',
      keywords: <String>['practice', 'breathing', 'grounding', 'relax'],
    ),
    NeuraAppScreen(
      id: 'support',
      title: 'Support Center',
      purpose: 'Grounding tools and people to reach out to.',
      area: NeuraAppArea.safety,
      access: NeuraScreenAccess.open,
      route: '/care/support',
      keywords: <String>['support', 'grounding', 'safety'],
    ),
    NeuraAppScreen(
      id: 'urgent-human-support',
      title: 'Urgent human support',
      purpose: 'Offline crisis contacts, selected for where you are now.',
      area: NeuraAppArea.safety,
      access: NeuraScreenAccess.open,
      route: '/care/urgent-support',
      keywords: <String>['crisis', 'urgent', 'emergency', 'help'],
    ),
    NeuraAppScreen(
      id: 'safety-plan',
      title: 'My safety plan',
      purpose: 'Your own steps for a hard moment, kept on this device.',
      area: NeuraAppArea.safety,
      access: NeuraScreenAccess.open,
      route: '/care/safety-plan',
      keywords: <String>['safety plan', 'crisis', 'warning signs', 'coping'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'therapy-journal',
      title: 'Therapy Journal',
      purpose: 'Guided CBT, DBT, and ACT reflection prompts.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/care/therapy-journal',
      keywords: <String>['therapy', 'cbt', 'dbt', 'act'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'voice-journal',
      title: 'Voice Journal',
      purpose: 'Speak only after opening its visible recording UI.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/memory/voice-journal',
      keywords: <String>['voice', 'journal', 'record'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'mood-history',
      title: 'Mood History',
      purpose: 'Review your on-device emotional weather.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/care/mood-history',
      voicePhrase: 'open mood history',
      keywords: <String>['mood', 'history', 'trend'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'weekly-snapshot',
      title: 'Weekly Snapshot',
      purpose: 'Mood trends, rituals, and export.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/memory/weekly-snapshot',
      keywords: <String>['week', 'trend', 'export'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'weekly-review',
      title: 'Weekly Review',
      purpose: 'Past weeks, notes, and coach commentary.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/memory/weekly-review',
      voicePhrase: 'open weekly review',
      keywords: <String>['week', 'review', 'coach'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'dreams',
      title: 'Dreams',
      purpose: 'Visualizer, calendar, monthly show, and themes.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/spaces/dreams',
      keywords: <String>['dream', 'sleep', 'calendar'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'memory-vault',
      title: 'Memory Vault',
      purpose: 'Encrypted notes for what matters.',
      area: NeuraAppArea.memory,
      access: NeuraScreenAccess.open,
      route: '/memory/vault',
      keywords: <String>['memory', 'encrypted', 'vault'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'timeline',
      title: 'Life Timeline',
      purpose: 'Your life, one event at a time.',
      area: NeuraAppArea.memory,
      access: NeuraScreenAccess.open,
      route: '/memory/timeline',
      voicePhrase: 'open timeline',
      keywords: <String>['life', 'timeline', 'memory'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'legacy',
      title: 'Legacy Vault',
      purpose: 'Messages for future-you.',
      area: NeuraAppArea.memory,
      access: NeuraScreenAccess.open,
      route: '/memory/legacy',
      keywords: <String>['legacy', 'future', 'vault'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'quests',
      title: 'Quest Mode',
      purpose: 'Tiny missions to build momentum.',
      area: NeuraAppArea.joy,
      access: NeuraScreenAccess.open,
      route: '/spaces/quests',
      voicePhrase: 'open quests',
      keywords: <String>['quest', 'goal', 'momentum'],
    ),
    NeuraAppScreen(
      id: 'pay-it-forward',
      title: 'Pay It Forward',
      purpose: 'Track kind acts and build a streak.',
      area: NeuraAppArea.joy,
      access: NeuraScreenAccess.open,
      route: '/spaces/pay-it-forward',
      keywords: <String>['kindness', 'kind act', 'social', 'streak'],
    ),
    NeuraAppScreen(
      id: 'jokes',
      title: 'Neura Jokes',
      purpose: 'Open an optional moment of humor.',
      area: NeuraAppArea.joy,
      access: NeuraScreenAccess.open,
      route: '/spaces/jokes',
      keywords: <String>['joke', 'humor', 'laugh'],
    ),
    NeuraAppScreen(
      id: 'companion-tools',
      title: 'Companion Tools',
      purpose:
          'Routines, speech repair, paperwork, practice, decisions and more.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.open,
      route: '/companion-tools',
      keywords: <String>[
        'routine',
        'practice',
        'bookmark',
        'paperwork',
        'decision',
        'privacy',
        'performance',
      ],
    ),
    NeuraAppScreen(
      id: 'rooms',
      title: 'Explore Spaces',
      purpose: 'Reflection, Care, Dreams, Mirror, Persona, and Kids.',
      area: NeuraAppArea.joy,
      access: NeuraScreenAccess.open,
      route: '/spaces',
      keywords: <String>['rooms', 'spaces', 'world'],
    ),
    NeuraAppScreen(
      id: 'intelligence',
      title: 'Neura Intelligence',
      purpose: 'Signals, decision receipts, and consent controls.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/intelligence',
      keywords: <String>['signals', 'consent', 'receipts'],
    ),
    NeuraAppScreen(
      id: 'day-companion',
      title: 'Day Companion',
      purpose:
          'Listen for useful notes and control the penthouse and connected devices.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/day-companion',
      keywords: <String>[
        'listening',
        'notes',
        'penthouse',
        'smart home',
        'Hue',
        'Alexa',
        'thermostat',
      ],
    ),
    NeuraAppScreen(
      id: 'camera-hawk',
      title: 'Camera Hawk',
      purpose: 'Your private camera center on this Windows PC.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/camera-hawk',
      keywords: <String>['camera', 'security', 'hawk', 'nvr'],
    ),
    NeuraAppScreen(
      id: 'money',
      title: 'Money Manager',
      purpose: 'Track income and expenses on-device.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.guideOnly,
      route: '/spaces/money',
      keywords: <String>['money', 'budget', 'finance'],
      private: true,
    ),
    NeuraAppScreen(
      id: 'decision-path',
      title: 'Decision Path Helper',
      purpose: 'Compare the fastest, safest, and cheapest paths.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.open,
      route: '/intelligence/decision-path',
      keywords: <String>['decision', 'plan', 'compare'],
    ),
    NeuraAppScreen(
      id: 'trusted-devices',
      title: 'Trusted Devices',
      purpose: 'Review devices Neura is allowed to trust.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/controls/trusted-devices',
      keywords: <String>['device', 'trust', 'security'],
    ),
    NeuraAppScreen(
      id: 'diagnostics',
      title: 'Diagnostics',
      purpose: 'Health, logs, recovery, and support evidence.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/diagnostics',
      keywords: <String>['logs', 'recovery', 'health'],
    ),
    NeuraAppScreen(
      id: 'controls',
      title: 'Controls',
      purpose: 'Privacy, safety, appearance, export, and wipe.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings',
      voicePhrase: 'open settings',
      keywords: <String>['settings', 'privacy', 'export', 'wipe'],
    ),
    // The home tabs themselves.
    NeuraAppScreen(
      id: 'today',
      title: 'Today',
      purpose: 'Check in, plan the day, and choose one gentle step.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      tab: NeuraAppTab.today,
      keywords: <String>['home', 'today', 'start'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'talk-home',
      title: 'Talk',
      purpose: 'Chat or speak with Neura, and visit her rooms.',
      area: NeuraAppArea.talk,
      access: NeuraScreenAccess.open,
      tab: NeuraAppTab.talk,
      keywords: <String>['talk', 'chat'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'journal',
      title: 'Journal',
      purpose: 'Journals, dreams and encrypted memories, kept local-first.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      tab: NeuraAppTab.journal,
      keywords: <String>['journal', 'memory', 'write'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'insights',
      title: 'Insights',
      purpose: 'Mood history and weekly reflections on this device.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      tab: NeuraAppTab.insights,
      keywords: <String>['insights', 'trends', 'patterns'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'you',
      title: 'You',
      purpose: 'Support, settings and more tools.',
      area: NeuraAppArea.safety,
      access: NeuraScreenAccess.open,
      tab: NeuraAppTab.you,
      keywords: <String>['you', 'profile', 'more tools'],
      inPalette: false,
    ),
    // Reached by voice commands or from inside other screens.
    NeuraAppScreen(
      id: 'guided-support',
      title: 'Guided support',
      purpose: 'Step-by-step support for a hard moment.',
      area: NeuraAppArea.care,
      access: NeuraScreenAccess.open,
      route: '/care/guided-support',
      voicePhrase: 'help me through this',
      keywords: <String>['support', 'guided', 'hard moment'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'dream-journal',
      title: 'Dream Calendar',
      purpose: 'Browse logged dreams by date.',
      area: NeuraAppArea.reflect,
      access: NeuraScreenAccess.open,
      route: '/memory/dream-calendar',
      voicePhrase: 'open dream journal',
      keywords: <String>['dream', 'journal', 'calendar'],
      private: true,
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'notes',
      title: 'Neura Notes',
      purpose: 'Quick notes saved on this device.',
      area: NeuraAppArea.memory,
      access: NeuraScreenAccess.open,
      route: '/memory/notes',
      voicePhrase: 'open my notes',
      keywords: <String>['notes', 'note'],
      private: true,
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'focus',
      title: 'Focus Office',
      purpose: 'Choose a focus mode for work or rest.',
      area: NeuraAppArea.plan,
      access: NeuraScreenAccess.open,
      route: '/settings/focus',
      voicePhrase: 'open focus',
      keywords: <String>['focus', 'work', 'concentrate'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'voice-settings',
      title: 'Voice settings',
      purpose: 'Choose how Neura listens and speaks.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings/voice',
      voicePhrase: 'open voice settings',
      keywords: <String>['voice', 'speech', 'microphone'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'accessibility',
      title: 'Accessibility',
      purpose: 'Text size, motion and reading comfort.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings/accessibility',
      voicePhrase: 'open accessibility',
      keywords: <String>['accessibility', 'text size', 'motion'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'themes',
      title: 'Themes',
      purpose: 'Change how Neura looks.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings/themes',
      voicePhrase: 'open themes',
      keywords: <String>['theme', 'colors', 'appearance'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'privacy',
      title: 'Privacy',
      purpose: 'Review what Neura keeps and who can see it.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings/privacy',
      voicePhrase: 'open privacy',
      keywords: <String>['privacy', 'data', 'consent'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'notifications',
      title: 'Notifications',
      purpose: 'Choose which reminders Neura may send.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.guideOnly,
      route: '/settings/notifications',
      voicePhrase: 'open notifications',
      keywords: <String>['notifications', 'reminders'],
      inPalette: false,
    ),
    NeuraAppScreen(
      id: 'help',
      title: 'Help',
      purpose: 'How Neura works and where to find things.',
      area: NeuraAppArea.settings,
      access: NeuraScreenAccess.open,
      route: '/settings/help',
      voicePhrase: 'open help',
      keywords: <String>['how to', 'guide', 'instructions'],
      inPalette: false,
    ),
  ];

  static final Map<String, NeuraAppScreen> _byId = <String, NeuraAppScreen>{
    for (final screen in screens) screen.id: screen,
  };

  static final Map<String, NeuraAppScreen> _byRoute = <String, NeuraAppScreen>{
    for (final screen in screens)
      if (screen.route != null) screen.route!: screen,
  };

  /// The screen with [id]. Throws for an unknown id: callers name ids from
  /// this file, so an unknown one is a programming error.
  static NeuraAppScreen byId(String id) {
    final screen = _byId[id];
    if (screen == null) throw ArgumentError.value(id, 'id', 'Unknown screen');
    return screen;
  }

  /// The screen pushed under [route], if the map lists one.
  static NeuraAppScreen? byRoute(String route) => _byRoute[route];

  /// The screens Neura may open herself with the `open_screen` tool: those
  /// marked [NeuraScreenAccess.open] that are pushed as routes, except the
  /// chat she is already talking in.
  static Iterable<NeuraAppScreen> get openable => screens.where(
        (screen) =>
            screen.access == NeuraScreenAccess.open &&
            screen.route != null &&
            screen.id != 'talk',
      );

  /// The screens the command palette lists, in order.
  static Iterable<NeuraAppScreen> get palette =>
      screens.where((screen) => screen.inPalette);
}
