import 'neura_language.dart';

part 'neura_voice_command_catalog.dart';

/// Foreground chat controls recognized from a completed, addressed phrase.
///
/// This allowlist does not grant model, memory, microphone, or action approval.
/// Ordinary speech continues through the existing chat approval flow.
enum NeuraVoiceCommand {
  help('voice help', 'Show the available voice commands.'),
  stopListening('stop listening', 'End listening and interrupt the reply.'),
  stopSpeaking('stop speaking', 'Stop the reply and chat listening.'),
  muteReplies('mute replies', 'Mute spoken replies in this chat.'),
  unmuteReplies(
      'unmute replies', 'Unmute if reply speech is enabled in settings.'),
  chooseCompanion(
      'choose companion', 'Open the companion picker; tap to choose.'),
  scrollUp('scroll up', 'Move up through this chat.'),
  scrollDown('scroll down', 'Move down through this chat.'),
  scrollToTop('scroll to top', 'Show the first messages in this chat.'),
  scrollToBottom('scroll to bottom', 'Show the latest messages in this chat.'),
  quietMode('quiet mode', 'Use brief replies.',
      group: NeuraVoiceCommandGroup.modes),
  balancedMode('balanced mode', 'Use the default conversational style.',
      group: NeuraVoiceCommandGroup.modes),
  companionMode('companion mode', 'Use the warmer companion style.',
      group: NeuraVoiceCommandGroup.modes),
  coachMode('coach mode', 'Use the practical next-step style.',
      group: NeuraVoiceCommandGroup.modes),
  whereAmI('where am i', 'Show the current Neura room.',
      group: NeuraVoiceCommandGroup.rooms),
  openPenthouse('open penthouse', 'Move to the Penthouse.',
      group: NeuraVoiceCommandGroup.rooms),
  openReflectionBay('open reflection bay', 'Move to Reflection Bay.',
      group: NeuraVoiceCommandGroup.rooms),
  openJoyLounge('open joy lounge', 'Move to the Joy Lounge.',
      group: NeuraVoiceCommandGroup.rooms),
  openMoodDen('open mood den', 'Move to the Mood Den.',
      group: NeuraVoiceCommandGroup.rooms),
  openDreamAtrium('open dream atrium', 'Move to the Dream Atrium.',
      group: NeuraVoiceCommandGroup.rooms),
  openLegacyVault('open legacy vault', 'Move to the Legacy Vault.',
      group: NeuraVoiceCommandGroup.rooms),
  openJournal('open journal', 'Open local journal prompts.',
      group: NeuraVoiceCommandGroup.screens),
  openMood('open mood check-in', 'Open the mood form; tap Save to record it.',
      group: NeuraVoiceCommandGroup.screens),
  openMoodHistory('open mood history', 'View saved mood check-ins.',
      group: NeuraVoiceCommandGroup.screens),
  openWeeklyReview(
      'open weekly review', 'View local reviews; tap Generate to make one.',
      group: NeuraVoiceCommandGroup.screens),
  openDreamJournal('open dream journal', 'View the dream journal calendar.',
      group: NeuraVoiceCommandGroup.screens),
  openFocus('open focus', 'Open Focus Office; tap a mode to choose it.',
      group: NeuraVoiceCommandGroup.screens),
  openQuests('open quests', 'View quests without marking any complete.',
      group: NeuraVoiceCommandGroup.screens),
  openTimeline('open timeline', 'View your local life timeline.',
      group: NeuraVoiceCommandGroup.screens),
  openNotes('open my notes', 'View notes you asked Neura to take.',
      group: NeuraVoiceCommandGroup.screens),
  openSettings('open settings', 'Open Settings.',
      group: NeuraVoiceCommandGroup.screens),
  openVoiceSettings(
      'open voice settings', 'Open voice and reply-speech settings.',
      group: NeuraVoiceCommandGroup.screens),
  openAccessibility(
      'open accessibility', 'Open comfort and readability settings.',
      group: NeuraVoiceCommandGroup.screens),
  openThemes('open themes', 'Open theme and appearance settings.',
      group: NeuraVoiceCommandGroup.screens),
  openPrivacy('open privacy', 'Open Privacy & Safety settings.',
      group: NeuraVoiceCommandGroup.screens),
  openNotifications(
      'open notifications', 'Open notification settings without enabling them.',
      group: NeuraVoiceCommandGroup.screens),
  openHelp('open help', 'Open the Getting Started guide.',
      group: NeuraVoiceCommandGroup.screens),
  guidedSupport(
      'help me through this', 'Choose a short, local support activity.',
      group: NeuraVoiceCommandGroup.screens),
  removeSelectedContext('remove selected context',
      'Remove the text file selected for the next reply.',
      group: NeuraVoiceCommandGroup.context),
  excludeMemories('exclude memories',
      'Uncheck memories for the next reply; saved memories stay intact.',
      group: NeuraVoiceCommandGroup.context);

  const NeuraVoiceCommand(this.phrase, this.description,
      {this.group = NeuraVoiceCommandGroup.controls});

  final String phrase;
  final String description;
  final NeuraVoiceCommandGroup group;

  static final Map<String, NeuraVoiceCommand> _legacyCommandsByPhrase = {
    for (final command in values) command.phrase: command,
    'help': help,
    'show voice commands': help,
    'what can i say': help,
    'stop': stopListening,
    'end conversation': stopListening,
    'stop voice': stopListening,
    'stop talking': stopSpeaking,
    'cancel reply': stopSpeaking,
    'mute': muteReplies,
    'mute yourself': muteReplies,
    'unmute': unmuteReplies,
    'unmute yourself': unmuteReplies,
    'open my journal': openJournal,
    'open journal prompt': openJournal,
    'open mood': openMood,
    'open mood check in': openMood,
    'mood check in': openMood,
    'show mood history': openMoodHistory,
    'open my mood history': openMoodHistory,
    'show weekly review': openWeeklyReview,
    'open my weekly review': openWeeklyReview,
    'open dream calendar': openDreamJournal,
    'open my dream journal': openDreamJournal,
    'open focus office': openFocus,
    'open my quests': openQuests,
    'show quests': openQuests,
    'open life timeline': openTimeline,
    'show my timeline': openTimeline,
    'open accessibility settings': openAccessibility,
    'open appearance': openThemes,
    'open theme settings': openThemes,
    'open privacy settings': openPrivacy,
    'open privacy and safety': openPrivacy,
    'open notification settings': openNotifications,
    'open getting started': openHelp,
    'open guided support': guidedSupport,
    'i need a moment': guidedSupport,
    'choose a companion': chooseCompanion,
    'open companion picker': chooseCompanion,
    'page up': scrollUp,
    'page down': scrollDown,
    'go to first message': scrollToTop,
    'show first message': scrollToTop,
    'go to latest message': scrollToBottom,
    'show latest message': scrollToBottom,
    'remove selected file': removeSelectedContext,
    'detach selected file': removeSelectedContext,
    "don't use memories": excludeMemories,
    'do not use memories': excludeMemories,
    'no memories for the next reply': excludeMemories,
    'switch to quiet mode': quietMode,
    'switch to balanced mode': balancedMode,
    'switch to companion mode': companionMode,
    'switch to coach mode': coachMode,
    'where are we': whereAmI,
    'what room am i in': whereAmI,
    'which room am i in': whereAmI,
    'go home': openPenthouse,
    'take me home': openPenthouse,
    'open home': openPenthouse,
    'open the penthouse': openPenthouse,
    'go to penthouse': openPenthouse,
    'go to reflection bay': openReflectionBay,
    'open reflection': openReflectionBay,
    'go to joy lounge': openJoyLounge,
    'open joy': openJoyLounge,
    'go to mood den': openMoodDen,
    'go to dream atrium': openDreamAtrium,
    'open dream room': openDreamAtrium,
    'go to legacy vault': openLegacyVault,
    'open legacy': openLegacyVault,
    'open notes': openNotes,
    'show my notes': openNotes,
    // The same controls in Spanish, Italian, German and French.
    'para': stopListening,
    'detente': stopListening,
    'deja de escuchar': stopListening,
    'basta': stopListening,
    'fermati': stopListening,
    'smetti di ascoltare': stopListening,
    'stopp': stopListening,
    'hör auf': stopListening,
    'hör auf zuzuhören': stopListening,
    'arrête': stopListening,
    "arrête d'écouter": stopListening,
    'cállate': stopSpeaking,
    'deja de hablar': stopSpeaking,
    'smetti di parlare': stopSpeaking,
    'hör auf zu reden': stopSpeaking,
    'arrête de parler': stopSpeaking,
    'silencio': muteReplies,
    'silenzio': muteReplies,
    'stumm': muteReplies,
    'silence': muteReplies,
    'ayuda': help,
    'aiuto': help,
    'hilfe': help,
    'aide': help,
    'abre mis notas': openNotes,
    'apri i miei appunti': openNotes,
    'öffne meine notizen': openNotes,
    'ouvre mes notes': openNotes,
  };

  static final _address = RegExp(
    r'^(?:(?:hey|oye|ehi|hallo|dis|hé)\s+)?neura(?:\s*[,!:]\s*|\s+)(.+)$',
  );
  static final _spaces = RegExp(r'\s+');
  static final _trailingPunctuation = RegExp(r'[.!?]+$');
  static const _polite = [
    'please',
    'por favor',
    'per favore',
    'bitte',
    "s'il te plaît",
    "s'il vous plaît",
    "s'il te plait",
    "s'il vous plait",
  ];

  // Only these written decompositions are equivalent; no accent deletion,
  // transliteration, substring search or fuzzy command inference.
  static const _composed = {
    'a\u0301': 'á',
    'a\u0300': 'à',
    'a\u0302': 'â',
    'a\u0308': 'ä',
    'e\u0301': 'é',
    'e\u0300': 'è',
    'e\u0302': 'ê',
    'e\u0308': 'ë',
    'i\u0301': 'í',
    'i\u0300': 'ì',
    'i\u0302': 'î',
    'i\u0308': 'ï',
    'o\u0301': 'ó',
    'o\u0300': 'ò',
    'o\u0302': 'ô',
    'o\u0308': 'ö',
    'u\u0301': 'ú',
    'u\u0300': 'ù',
    'u\u0302': 'û',
    'u\u0308': 'ü',
    'n\u0303': 'ñ',
    'c\u0327': 'ç',
  };

  static String _normalize(String text) {
    var value =
        text.trim().toLowerCase().replaceAll(_spaces, ' ').replaceAll('’', "'");
    for (final entry in _composed.entries) {
      value = value.replaceAll(entry.key, entry.value);
    }
    return value;
  }

  static final Map<String, NeuraVoiceCommandMatch> _commandsByPhrase =
      NeuraVoiceLexicon.buildIndex(_legacyCommandsByPhrase);

  /// These existing controls reduce activity; they never grant permission.
  bool get isImmediateStop =>
      this == stopListening || this == stopSpeaking || this == muteReplies;

  /// Backwards-compatible API for existing consumers.
  static NeuraVoiceCommand? parse(String transcript) =>
      match(transcript)?.command;

  /// Completed, addressed phrases only. Language is help-display metadata.
  static NeuraVoiceCommandMatch? match(String transcript) {
    if (transcript.length > 512) return null;
    final address = _address.firstMatch(_normalize(transcript));
    if (address == null) return null;
    var phrase = address.group(1)!.trim();
    phrase = phrase.replaceFirst(RegExp(r'^[¿¡]'), '').trim();
    phrase = phrase.replaceFirst(_trailingPunctuation, '').trim();
    for (final polite in _polite) {
      if (phrase.startsWith('$polite, ')) {
        phrase = phrase.substring(polite.length + 2).trim();
        break;
      }
      if (phrase.startsWith('$polite ')) {
        phrase = phrase.substring(polite.length + 1).trim();
        break;
      }
    }
    for (final polite in _polite) {
      if (phrase.endsWith(' $polite')) {
        phrase = phrase.substring(0, phrase.length - polite.length - 1).trim();
        phrase = phrase.replaceFirst(RegExp(r',$'), '').trim();
        break;
      }
    }
    return _commandsByPhrase[phrase];
  }
}

enum NeuraVoiceCommandGroup {
  controls('Chat controls'),
  modes('Conversation style'),
  rooms('Neura rooms'),
  screens('Open a screen'),
  context('Next reply context');

  const NeuraVoiceCommandGroup(this.label);
  final String label;
}
