import '../neura_shell/app_map/neura_app_map.dart';
import '../neura_shell/neura_activity_draft.dart';
import '../neura_shell/neura_confirmed_action.dart';
import '../neura_shell/neura_look_up.dart';
import '../neura_shell/neura_web_look_up.dart';
import '../planner/neura_planner_entry.dart';
import '../planner/neura_planner_request.dart';

/// Room-scoped privacy and tool policy for Neura chat.
///
/// The policy is intentionally independent of Flutter widgets so the same
/// checks can be used when tools are advertised to the model and again at
/// execution time. That second check is the security boundary: model output
/// is never trusted just because a tool was advertised earlier in the turn.
class NeuraChatRoomPolicy {
  final String roomId;
  final bool persistMemory;
  final Set<String> allowedTools;

  const NeuraChatRoomPolicy({
    required this.roomId,
    required this.persistMemory,
    required this.allowedTools,
  });

  bool allowsTool(String name) => allowedTools.contains(name);
}

/// A model-requested command that must be applied by the UI/runtime layer.
/// The AI service validates the command against [NeuraChatRoomPolicy] before
/// creating one of these.
class NeuraToolCommand {
  final String name;
  final Map<String, dynamic> arguments;

  const NeuraToolCommand(this.name, this.arguments);
}

class NeuraChatPolicy {
  NeuraChatPolicy._();

  static const String getMoodHistory = 'get_mood_history';
  static const String logMoodEntry = 'log_mood_entry';
  static const String dispatchIntent = 'dispatch_intent';
  static const String setTone = 'set_tone';
  static const String openScreen = 'open_screen';
  static const String startActivity = 'start_activity';
  static const String keepPlanner = 'keep_planner';
  static const String confirmAction = 'confirm_action';
  static const String lookUp = 'look_up';
  static const String webLookUp = 'web_look_up';

  static const List<String> _weekdays = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const Set<String> knownRoomIds = {
    'penthouse',
    'reflection_bay',
    'joy_lounge',
    'mood_den',
    'dream_atrium',
    'legacy_vault',
    'her_suite',
  };

  static const Set<String> knownTones = {
    'strategist',
    'calm_wellness',
    'warm_companion',
    'cinematic_guide',
    'quiet_private',
  };

  /// Privacy/tool defaults for the rooms that exist in the current app.
  ///
  /// Reflection Bay, Mood Den and Dream Atrium are intentionally ephemeral:
  /// their chat turns remain in the in-memory conversation but are not
  /// written to the encrypted long-term memory graph. Legacy Vault remains
  /// persistent because durable storage is the purpose of that room.
  static NeuraChatRoomPolicy forRoom(String roomId) {
    switch (roomId) {
      case 'reflection_bay':
        return const NeuraChatRoomPolicy(
          roomId: 'reflection_bay',
          persistMemory: false,
          allowedTools: {
            getMoodHistory,
            logMoodEntry,
            dispatchIntent,
            setTone,
            openScreen,
            startActivity,
            keepPlanner,
            confirmAction,
            lookUp,
            webLookUp,
          },
        );
      case 'mood_den':
        return const NeuraChatRoomPolicy(
          roomId: 'mood_den',
          persistMemory: false,
          allowedTools: {
            getMoodHistory,
            logMoodEntry,
            dispatchIntent,
            setTone,
            openScreen,
            startActivity,
            keepPlanner,
            confirmAction,
            lookUp,
            webLookUp,
          },
        );
      case 'dream_atrium':
        return const NeuraChatRoomPolicy(
          roomId: 'dream_atrium',
          persistMemory: false,
          allowedTools: {dispatchIntent, setTone, openScreen},
        );
      case 'joy_lounge':
        return const NeuraChatRoomPolicy(
          roomId: 'joy_lounge',
          persistMemory: true,
          allowedTools: {
            getMoodHistory,
            logMoodEntry,
            dispatchIntent,
            setTone,
            openScreen,
            startActivity,
            keepPlanner,
            confirmAction,
            lookUp,
            webLookUp,
          },
        );
      case 'legacy_vault':
        return const NeuraChatRoomPolicy(
          roomId: 'legacy_vault',
          persistMemory: true,
          allowedTools: {dispatchIntent, setTone, openScreen},
        );
      case 'her_suite':
        // A guest visit to Neura's own room: like the ephemeral rooms, chat
        // turns are not written to the long-term memory graph.
        return const NeuraChatRoomPolicy(
          roomId: 'her_suite',
          persistMemory: false,
          allowedTools: {dispatchIntent, setTone, openScreen},
        );
      case 'penthouse':
      default:
        return const NeuraChatRoomPolicy(
          roomId: 'penthouse',
          persistMemory: true,
          allowedTools: {
            getMoodHistory,
            logMoodEntry,
            dispatchIntent,
            setTone,
            openScreen,
            startActivity,
            keepPlanner,
            confirmAction,
            lookUp,
            webLookUp,
          },
        );
    }
  }

  /// Tool definitions sent to the model for this room. Execution still calls
  /// [NeuraChatRoomPolicy.allowsTool] again before any side effect occurs.
  static List<Map<String, dynamic>> advertisedTools(
    NeuraChatRoomPolicy policy,
  ) {
    final tools = <Map<String, dynamic>>[];
    for (final name in policy.allowedTools) {
      final definition = _definitionFor(name);
      if (definition != null) tools.add(definition);
    }
    return tools;
  }

  static Map<String, dynamic>? _definitionFor(String name) {
    switch (name) {
      case getMoodHistory:
        return {
          'name': getMoodHistory,
          'description':
              "Request the user's recent mood dates and 0-10 scores for this "
                  'reply. A user confirmation is required and notes are never '
                  'shared.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'limit': {
                'type': 'integer',
                'description':
                    'Maximum recent entries to return. Defaults to 10.',
              },
            },
            'required': <String>[],
          },
        };
      case logMoodEntry:
        return {
          'name': logMoodEntry,
          'description':
              'Record a mood check-in only when the user clearly asks to save '
                  'or log it. Do not log every emotional statement.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'mood0to10': {
                'type': 'integer',
                'description': 'Mood rating from 0 (worst) to 10 (best).',
              },
              'note': {
                'type': 'string',
                'description': 'Short note describing the mood or context.',
              },
            },
            'required': ['mood0to10'],
          },
        };
      case dispatchIntent:
        return {
          'name': dispatchIntent,
          'description':
              'Move to another room of your home when the user asks, or when '
                  'a different room would suit the conversation better. You '
                  'move once this reply ends, and the user can undo it. Say '
                  'where you are going. The UI remains authoritative for room '
                  'state.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'room': {
                'type': 'string',
                'enum': knownRoomIds.toList(),
                'description': 'Destination Neura room id.',
              },
            },
            'required': ['room'],
          },
        };
      case openScreen:
        return {
          'name': openScreen,
          'description':
              'Open a screen of your app for the user when they ask, or when '
                  'it would clearly help with what they are doing. It opens '
                  'once this reply ends, and the user can undo it. Say which '
                  'screen you are opening. Opening a screen does not show you '
                  'what is on it. One screen per reply.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'screen': {
                'type': 'string',
                'enum': [for (final s in NeuraAppMap.openable) s.id],
                'description': 'Screen id from the app map.',
              },
            },
            'required': ['screen'],
          },
        };
      case startActivity:
        return {
          'name': startActivity,
          'description':
              'Start an activity for the user with a draft filled in: a mood '
                  'check-in at a score, opening words for today\'s journal '
                  'prompt, or a day plan with a goal and a few steps. It opens '
                  'once this reply ends; nothing is saved until the user taps '
                  'Save, and they can undo it. Use it when they ask, or when '
                  'it would clearly help. Write the draft in their own voice '
                  'and keep it short. One action per reply.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'activity': {
                'type': 'string',
                'enum': [for (final a in NeuraActivity.values) a.id],
              },
              'mood0to10': {
                'type': 'integer',
                'description': 'mood_check_in: suggested score, 0 to 10.',
              },
              'note': {
                'type': 'string',
                'description': 'mood_check_in: a short note, up to '
                    '${NeuraActivityDraft.maxNote} characters.',
              },
              'text': {
                'type': 'string',
                'description': 'journal: opening words, up to '
                    '${NeuraActivityDraft.maxText} characters.',
              },
              'goal': {
                'type': 'string',
                'description': 'daily_plan: the goal, up to '
                    '${NeuraActivityDraft.maxLine} characters.',
              },
              'steps': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': 'daily_plan: 1 to '
                    '${NeuraActivityDraft.maxSteps} short steps.',
              },
            },
            'required': ['activity'],
          },
        };
      case keepPlanner:
        final now = DateTime.now();
        return {
          'name': keepPlanner,
          'description': 'Keep the user\'s planner, like a secretary: add an '
              'appointment, a bill that is due, an event or a note, or '
              'change one, when the user asks you to. It is saved once '
              'this reply ends, and the user can undo it. If they only '
              'mention something without asking, offer to add it and use '
              'this tool after they say yes. You cannot remove entries '
              'or see the planner. Say what you saved. One action per '
              'reply. Today is ${_weekdays[now.weekday - 1]} '
              '${NeuraPlannerEntry.dayKey(now)}.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'action': {
                'type': 'string',
                'enum': [for (final a in NeuraPlannerAction.values) a.id],
              },
              'kind': {
                'type': 'string',
                'enum': [for (final k in NeuraPlannerKind.values) k.id],
              },
              'title': {
                'type': 'string',
                'description': 'Short title, up to '
                    '${NeuraPlannerEntry.maxTitle} characters. For change: '
                    'the new title, only if it changes.',
              },
              'date': {
                'type': 'string',
                'description': 'Day as YYYY-MM-DD. Required for add.',
              },
              'time': {
                'type': 'string',
                'description': '24-hour HH:MM, or all_day. Leave out for '
                    'a whole-day entry.',
              },
              'note': {
                'type': 'string',
                'description': 'Optional short note, up to '
                    '${NeuraPlannerEntry.maxNote} characters.',
              },
              'remind': {
                'type': 'boolean',
                'description': 'True when the user wants a reminder.',
              },
              'match_title': {
                'type': 'string',
                'description': 'change: words from the title of the entry '
                    'to change.',
              },
              'match_date': {
                'type': 'string',
                'description': 'change: the day that entry is on now, '
                    'YYYY-MM-DD.',
              },
            },
            'required': ['action'],
          },
        };
      case confirmAction:
        return {
          'name': confirmAction,
          'description':
              'Offer to save something small for the user: add a quest (a '
                  'tiny mission), or log a kind act they did in Pay It '
                  'Forward. The user sees a dialog and nothing is saved '
                  'unless they confirm. Use it when they ask, or when it '
                  'would clearly help, and celebrate kindness warmly. One '
                  'action per reply.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'action': {
                'type': 'string',
                'enum': [for (final k in NeuraConfirmedKind.values) k.id],
              },
              'title': {
                'type': 'string',
                'description': 'add_quest: short title, up to '
                    '${NeuraConfirmedAction.maxTitle} characters.',
              },
              'details': {
                'type': 'string',
                'description': 'add_quest: optional one-line details.',
              },
              'category': {
                'type': 'string',
                'enum': NeuraConfirmedAction.kindActCategories,
                'description': 'log_kind_act: what kind of act.',
              },
              'note': {
                'type': 'string',
                'description': 'log_kind_act: optional short note.',
              },
            },
            'required': ['action'],
          },
        };
      case lookUp:
        return {
          'name': lookUp,
          'description':
              'Look up the user\'s own planner, quests, Pay It Forward kind '
                  'acts or open promises when it would help with what they '
                  'are doing, such as what is coming up or what they could '
                  'do next. The user is asked to share it once for this '
                  'reply; notes are never shared. Use what you learn kindly '
                  'and only for this reply.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'source': {
                'type': 'string',
                'enum': [for (final s in NeuraLookUpSource.values) s.id],
              },
              'days': {
                'type': 'integer',
                'description': 'planner: days ahead from today; kind_acts: '
                    'days back. 1 to ${NeuraLookUp.maxDays}, default '
                    '${NeuraLookUp.defaultDays}.',
              },
            },
            'required': ['source'],
          },
        };
      case webLookUp:
        return {
          'name': webLookUp,
          'description':
              'Search the web once for current public information that would '
                  'help with what the user is doing, such as opening hours, '
                  'news, prices or how to do something. Send only general '
                  'search words, never names, health or other personal '
                  'details. The user approves each search; if they decline, '
                  'carry on without it. Say where the facts came from.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'The search words, at most '
                    '${NeuraWebLookUp.maxQueryChars} characters.',
              },
            },
            'required': ['query'],
          },
        };
      case setTone:
        return {
          'name': setTone,
          'description':
              'Set Neura\'s presentation tone for the current interaction.',
          'input_schema': {
            'type': 'object',
            'properties': {
              'tone': {
                'type': 'string',
                'enum': knownTones.toList(),
              },
            },
            'required': ['tone'],
          },
        };
      default:
        return null;
    }
  }
}
