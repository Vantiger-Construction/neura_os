import '../../guardrails/support_audience.dart';
import '../../companion_tools/companion_care_screen.dart';
import '../../companion_tools/companion_care_models.dart';
import '../../companion_tools/companion_locale.dart';
import '../../companion_tools/companion_tools_models.dart';
import '../../day_companion/day_companion_screen.dart';
import '../../companion_tools/companion_tools_screen.dart';
import '../../companion_tools/companion_tools_service.dart';
import '../../companion_tools/companion_privacy.dart';
import '../../teaching/teach_neura_screen.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';

import '../../avatar/conversation_presence_signal.dart';
import '../../core/neura_mic_level.dart';
import '../../avatar/avatar_globals.dart';
import '../../avatar/avatar_registry.dart';
import '../../avatar/avatar_view.dart';
import '../../avatar/motion/neura_body_cues.dart';
import '../../services/emotion_analysis_service.dart';
import '../../services/neura_voice_tone.dart';
import '../../services/neura_turn_patience.dart';
import '../../services/neura_future_notes.dart';
import '../../services/neura_chat_history.dart';
import '../../services/neura_language.dart';
import '../../services/neura_language_prefs.dart';
import '../../services/neura_note_command.dart';
import '../../services/neura_quick_notes.dart';
import '../../screens/neura_notes_screen.dart';
import '../../services/neura_worry_parking.dart';
import 'neura_worry_time_screen.dart';
import 'neura_before_send_screen.dart';
import 'neura_bedtime_story_screen.dart';
import 'neura_focus_together_screen.dart';
import '../../mood/screens/neura_mood_gallery_screen.dart';
import '../../services/neura_on_this_day.dart';
import '../../services/neura_daily_question.dart';
import '../../services/neura_time_capsules.dart';
import '../../services/neura_reach_out.dart';
import '../../services/neura_break_buddy.dart';
import '../../care/services/trusted_contacts_service.dart';
import '../../mood/services/neura_mood_weather.dart';
import '../../mood/screens/neura_what_lifts_you_screen.dart';
import 'neura_unsent_letter_screen.dart';
import 'neura_keepsakes_screens.dart';
import '../../services/neura_style_memory.dart';
import '../../services/neura_morning_reflection.dart';
import '../../startup/neura_prefs_cache.dart';
import 'neura_rehearsal_screen.dart';
import '../../encrypted_memory/companion_memory_service.dart';
import '../../modules/memory/memory_screen.dart';
import '../../reference/neura_reference_shelf_screen.dart';
import '../../services/neura_conversation_thread.dart';
import '../../neura_link/reply_speech_queue.dart';
import '../../neura_link/local_conversation_session.dart';
import '../../relationships/services/crisis_text_scan.dart';
import '../../relationships/services/promise_catcher.dart';
import '../../relationships/services/promise_review_copy.dart';
import '../../relationships/services/promise_service.dart';
import '../../guardrails/support_resources.dart';
import '../../services/crisis_playbook_surface.dart';
import '../../reliability/safe_boot.dart';
import '../../profiles/local_profile_service.dart';
import '../../services/neura_selected_context.dart';
import '../../modules/mood/mood_models.dart';
import '../../modules/mood/mood_store.dart';
import '../../neura_shell/models/neura_room.dart';
import '../../neura_shell/neura_room_mover.dart';
import '../../neura_shell/neura_activity_draft.dart';
import '../../neura_shell/neura_screen_opener.dart';
import '../../neura_shell/neura_confirmed_action.dart';
import '../../neura_shell/neura_look_up.dart';
import '../pay_it_forward/goodwill_controller.dart';
import '../pay_it_forward/goodwill_models.dart';
import '../quests/quest_store.dart';
import '../../neura_shell/neura_planner_keeper.dart';
import '../../neura_shell/neura_shell.dart';
import '../navigation/neura_screen_targets.dart';
import '../../neura_shell/neura_shell_state.dart';
import '../../persona/agents/agent_persona_catalog.dart';
import '../../persona/models/agent_persona.dart';
import '../../persona/services/agent_selection_service.dart';
import '../../persona/services/neura_conversation_mode.dart';
import '../../services/neura_ai_service.dart';
import '../../services/neura_chat_policy.dart';
import '../../services/neura_context_receipt.dart';
import '../../services/neura_generation_cancel.dart';
import '../../services/neura_llm_diagnostics.dart';
import '../../services/neura_ollama_chat.dart';
import '../../services/neura_offline_budget.dart';
import '../../services/neura_companion_presence.dart';
import '../../widgets/neura_offline_controls.dart';
import '../../widgets/neura_voice_commands_sheet.dart';
import '../../widgets/neura_activity_badge.dart';
import '../../planner/neura_planner_entry.dart';
import '../../planner/neura_planner_request.dart';
import '../../planner/neura_planner_store.dart';
import '../../planning/neura_daily_plan_screen.dart';
import '../../services/neura_reply_batch.dart';
import '../../services/neura_speech_input.dart';
import '../../services/neura_local_speech_input.dart';
import '../../services/neura_on_device_speech_input.dart';
import '../../services/neura_spoken_lexicon_store.dart';
import '../../services/neura_spoken_meaning.dart';
import '../../services/neura_voice_input_router.dart';
import '../../services/neura_startup_voice_prefs.dart';
import '../../services/ambient_listening_service.dart';
import '../../services/neura_tone_runtime.dart';
import '../../services/neura_tts_service.dart';
import '../../services/neura_voice_command.dart';
import '../../services/wake_word_listener_service.dart';
import '../../widgets/neura_cloud_request_preview.dart';
import '../../widgets/neura_context_receipt_chip.dart';
import '../core/ai_engine.dart';
import '../core/app_log.dart';
import '../support/guided_support_screen.dart';
import '../../avatar/avatar_reactive_ring.dart';
import 'neura_chat_visuals.dart';
import 'neura_reply_text.dart';
import 'neura_unanswered_question.dart';
import 'neura_voice_destinations.dart';

part 'neura_chat_screen_voice.dart';
part 'neura_chat_screen_offers.dart';
part 'neura_chat_screen_notes.dart';
part 'neura_chat_screen_view.dart';

/// Shown in Neura's bubble while an on-device (Ollama) reply is being
/// generated. Those replies are not streamed and can take a minute or more.
const String kOfflineThinkingText =
    'Thinking on this device… the first reply after opening me can take '
    'several minutes. Later ones are much faster.';

class NeuraChatScreen extends StatefulWidget {
  const NeuraChatScreen({
    super.key,
    this.localSession,
    this.memoryService,
    this.aiService,
    this.ttsService,
    this.startWithVoice = false,
    this.listenNow = false,
    this.speechInput,
    this.initialDraft,
    this.initialCare,
    NeuraChatHistory? chatHistory,
  }) : _chatHistory = chatHistory;

  final NeuraChatHistory? _chatHistory;

  /// Saved chats on this device (on by default; can be turned off).
  NeuraChatHistory get chatHistory => _chatHistory ?? NeuraChatHistory.instance;

  /// Requires the saved startup-voice opt-in; never uses online OS dictation.
  final bool startWithVoice;

  /// The user tapped Neura's microphone: open the on-device microphone as
  /// soon as the screen is up, with no greeting first. The tap itself is the
  /// consent, so this does not need the startup opt-in. Safe Mode, a pending
  /// restart and the usual foreground checks still apply.
  final bool listenNow;
  final NeuraSpeechInput? speechInput;

  /// A reviewed bookmark or correction. Never sent or spoken automatically.
  final String? initialDraft;
  final CompanionCareSelection? initialCare;

  /// Optional test seam. The screen owns and disposes the supplied session.
  final LocalConversationSession? localSession;
  final CompanionMemoryService? memoryService;

  /// Optional borrowed services for deterministic conversation integration
  /// tests. Their caller retains ownership; production uses process services.
  final NeuraAiService? aiService;
  final NeuraTtsService? ttsService;

  /// Deliver an already-recognized command to the real handler in widget tests.
  /// Never used by ASR or production UI; does not grant capture permission.
  @visibleForTesting
  static Future<void> deliverVoiceCommandForTesting(
          State<NeuraChatScreen> state, NeuraVoiceCommand command) =>
      (state as _NeuraChatScreenState)._handleVoiceCommand(command);

  @override
  State<NeuraChatScreen> createState() => _NeuraChatScreenState();
}

class _NeuraChatScreenState extends State<NeuraChatScreen>
    with WidgetsBindingObserver {
  NeuraAiService get _ai => widget.aiService ?? NeuraAiService.instance;
  NeuraTtsService get _tts => widget.ttsService ?? NeuraTtsService.instance;

  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<_ChatLine> _lines = [
    _ChatLine.bot(
      "Hi. I'm Neura. Tell me what's up — we'll make a plan or we'll breathe first.",
    ),
  ];

  bool _regularSpeechEnabled = true;
  bool _lowDemandSpeechEnabled = false;

  bool _mutePending = false;
  Future<void>? _pendingSpokenMute;
  bool get _chatVoiceBlocked => _mutePending || _tts.stopUnconfirmed.value;
  bool get _micBlocked => _chatVoiceBlocked || _tts.stopInFlight;
  bool get _speechEnabled =>
      !_chatVoiceBlocked &&
      (_lowDemand ? _lowDemandSpeechEnabled : _regularSpeechEnabled);

  void _setSpeechEnabled(bool enabled) {
    if (_lowDemand) {
      _lowDemandSpeechEnabled = enabled;
    } else {
      _regularSpeechEnabled = enabled;
    }
  }

  void _setLowDemand(bool enabled) {
    if (_lowDemand == enabled) return;
    // Keep optional speech in this mode separate from the regular chat choice.
    final stopOptionalSpeech =
        !enabled && _lowDemandSpeechEnabled && !_regularSpeechEnabled;
    _lowDemandSpeechEnabled = false;
    _lowDemand = enabled;
    if (stopOptionalSpeech) unawaited(_stopReplySpeech());
  }

  CompanionSupportStyle? _careStyle;
  bool _understandFirst = false, _lowDemand = false;
  CompanionCareContext? _careContext;

  void _applyCare(CompanionCareSelection selection) {
    _careContext?.revoke();
    _careStyle = selection.style;
    _understandFirst = selection.understandFirst;
    _setLowDemand(selection.lowDemand);
    _careContext = selection.context;
    if (selection.localOnly) _localOllama = true;
    if (selection.draft.isNotEmpty) _controller.text = selection.draft;
    if (_lowDemand) {
      _continuousMode = false;
    }
  }

  void _clearCare() {
    _careContext?.revoke();
    _careContext = null;
    _careStyle = null;
    _understandFirst = false;
    _setLowDemand(false);
  }

  Future<void> _openCare() async {
    final initial = CompanionCareSelection(
        style: _careStyle,
        understandFirst: _understandFirst,
        lowDemand: _lowDemand);
    await _endConversation();
    if (!mounted || !_foreground || SafeBoot.instance.safeMode.value) return;
    final selection = await Navigator.of(context).push<CompanionCareSelection>(
        MaterialPageRoute(
            builder: (_) =>
                CompanionCareScreen(returnToChat: true, initial: initial)));
    if (selection != null &&
        mounted &&
        _foreground &&
        !SafeBoot.instance.safeMode.value &&
        !SafeBoot.instance.restartRequired.value &&
        !CompanionPrivacy.active.value) {
      setState(() => _applyCare(selection));
    } else {
      selection?.context?.revoke();
    }
  }

  /// Mirrors this screen's turn state onto the avatar (listening/thinking).
  final ConversationPresenceSignal _presence = ConversationPresenceSignal();
  bool _disposed = false;
  bool _foreground = true;
  bool _routeVisible = true;
  late final LocalConversationSession _localSession;
  bool _localSelected = false;
  int _localSerial = 0;
  final List<_ChatLine> _localLines = [];
  NeuraConversationMode _conversationMode = NeuraConversationMode.balanced;
  bool _busy = false;
  bool _localOllama = false;
  final _thread = NeuraConversationThread();
  int _threadEpoch = 0;
  final List<TextEditingController> _threadEditors = [];
  NeuraOfflineBudget _offlineBudget = NeuraOfflineBudget.standard;
  NeuraSelectedContext? _selectedContext;
  bool _includeMemory = false;
  CompanionMemoryPermission? _memoryPermission;
  CompanionMemoryService? _memoryOwner;
  bool _preparingMemory = false;
  bool _privateContextUsed = false;
  ReplySpeechQueue? _replySpeech;
  NeuraReplyBatch? _replyUpdates;
  bool _scrollPending = false;
  String? _activeReplyId;
  late final NeuraScreenOpener _screenOpener = NeuraScreenOpener(
    safeMode: () => SafeBoot.instance.safeMode.value,
  );
  late final NeuraPlannerKeeper _plannerKeeper = NeuraPlannerKeeper(
    safeMode: () => SafeBoot.instance.safeMode.value,
  );
  late final NeuraRoomMover _roomMover = NeuraRoomMover(
    currentRoom: () => NeuraShell.of(context).room,
    // A trip to Her Suite is a visit, like every other route into it, so it
    // never replaces the room the app reopens in.
    setRoom: (room) => NeuraShell.of(context).setRoom(
      room,
      persist: room.id != NeuraRoom.herSuite.id,
    ),
    safeMode: () => SafeBoot.instance.safeMode.value,
  );
  NeuraShellState? _observedShell;
  _ChatLine? _activeBotLine;
  int _generationSerial = 0;

  late final NeuraSpeechInput _voiceInput;
  StreamSubscription<String>? _voiceStatusSub;
  bool _startupGreeting = false;
  final ImagePicker _imagePicker = ImagePicker();
  StreamSubscription<String>? _voiceSub;
  StreamSubscription<String>? _finalPhraseSub;
  bool _listening = false;
  bool _startingListening = false;
  int _voiceSession = 0;

  /// The language of this conversation, from the latest turn that showed it
  /// clearly. Replies and her voice follow it; it is never stored.
  NeuraLanguage? _conversationLanguage;

  /// The language the recognizer reported for the turn about to be sent.
  String? _heardLanguageCode;

  final NeuraNoteSession _notes = NeuraNoteSession.instance;

  /// The words the recognizer put in the message box for the current turn.
  /// Lets [_send] tell the model the message was spoken, and lets the person
  /// teach Neura a word she keeps mishearing when they fix it before sending.
  String? _heardText;
  String? _lastSpokenForRepair;

  // "Talk freely" mode: once started via the mic, Neura automatically starts
  // listening again after each spoken reply, so the conversation keeps going
  // hands-free instead of needing a fresh tap to start every turn.
  bool _continuousMode = false;

  // Guards against the end-of-turn handler firing twice for one listening
  // session — WinRT's continuous recognizer can in principle deliver more
  // than one 'onFinal' in quick succession while stopRecording() is in flight.
  bool _turnEnding = false;
  // A barge-in is interrupting the reply. A second tap must not queue another.
  bool _bargePending = false;

  // Patient listening: each recognized phrase is collected here, and the turn
  // ends only after a pause that fits what was said (longer when the words
  // trail off mid-thought). Text only; cleared with every new turn.
  String _heard = '';
  Timer? _patienceTimer;
  bool _waitingForMore = false;

  /// Nothing heard for this long after the microphone opens earns one hint.
  static const _hearingHintAfter = Duration(seconds: 12);

  /// A recognizer level at or below this is an empty input, not quiet speech.
  static const _silentLevel = 0.02;

  Timer? _hearingTimer;
  double _loudest = 0;

  /// The microphone worked once, or the hint was given: do not nag about it.
  bool _hearingSettled = false;

  void _noteMicLevel() {
    if (NeuraMicLevel.I.value > _loudest) _loudest = NeuraMicLevel.I.value;
  }

  void _stopHearingWatch() {
    _hearingTimer?.cancel();
    _hearingTimer = null;
    NeuraMicLevel.I.removeListener(_noteMicLevel);
  }

  /// The Windows recognizer waits forever when it hears nothing, so a muted
  /// microphone looked the same as being ignored. Listening continues.
  void _watchHearing(int session) {
    _stopHearingWatch();
    if (_hearingSettled || _notes.active.value) return;
    _loudest = 0;
    NeuraMicLevel.I.addListener(_noteMicLevel);
    _hearingTimer = Timer(_hearingHintAfter, () {
      _stopHearingWatch();
      if (!_voiceSessionActive(session) ||
          !_listening ||
          _turnEnding ||
          _notes.active.value) {
        return;
      }
      _hearingSettled = true;
      final source = _voiceInput;
      // Only the system recognizer reports a level. For any other, silence
      // proves nothing about the microphone.
      final hasLevel = source is NeuraLocalSpeechInput ||
          source is NeuraVoiceInputRouter && source.activeEngine == 'sapi';
      final mic = !hasLevel
          ? 'unknown'
          : _loudest <= _silentLevel
              ? 'silent'
              : 'sound';
      _showVoiceNotice(switch (mic) {
        'silent' => ct("I'm not picking up any sound yet. If you're talking, "
            "check that your microphone isn't muted or unplugged."),
        'sound' => ct("I can hear sound, but I can't make out words yet. Try "
            'speaking closer to the microphone, or type instead.'),
        _ => ct("I haven't made out any words yet. If you're talking, check "
            'your microphone, or type instead.'),
      });
      // Not "input": the log redacts keys that may hold content.
      unawaited(AppLog.instance.info('voice_nothing_heard', {'mic': mic}));
    });
  }

  void _clearPatience() {
    _stopHearingWatch();
    _patienceTimer?.cancel();
    _patienceTimer = null;
    _heard = '';
    _waitingForMore = false;
  }

  String _withHeard(String phrase) {
    final next = phrase.trim();
    if (_heard.isEmpty) return next;
    return next.isEmpty ? _heard : '$_heard $next';
  }

  void _onPhraseHeard(String phrase, int session) {
    if (!_voiceSessionActive(session) || _turnEnding) return;
    if (_notes.active.value) {
      _onNotePhrase(phrase, session);
      return;
    }
    _heard = _withHeard(phrase);
    _patienceTimer?.cancel();
    // Commands ("stop", "scroll up") act at once.
    final command = NeuraVoiceCommand.match(_heard);
    if (command != null) {
      if (command.command.isImmediateStop) {
        // Revoke the reply/session before native capture shutdown can wait.
        unawaited(
            _handleVoiceCommand(command.command, language: command.language));
      } else {
        unawaited(_stopListeningAndSend());
      }
      return;
    }
    final read = const EmotionAnalysisService().read(_heard);
    final heavy = read.primary != null && read.primary != 'joy';
    final unfinished = NeuraTurnPatience.soundsUnfinished(_heard);
    setState(() {
      _waitingForMore = unfinished;
      _controller.text = _heard;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    });
    _patienceTimer = Timer(NeuraTurnPatience.after(_heard, heavy: heavy), () {
      _patienceTimer = null;
      if (_voiceSessionActive(session)) unawaited(_stopListeningAndSend());
    });
  }

  AgentPersona _activeAgent = AgentPersonaCatalog.general;

  /// The "switched agent" caption for a new bot line, computed once at
  /// insertion time from the current tail of [_lines] (mirrors the previous
  /// per-rebuild backward scan in `itemBuilder`, just run once instead of on
  /// every rebuild of every visible bubble).
  String? _computeAgentCaption(String? agentId) {
    if (agentId == null) return null;
    _ChatLine? prevBotLine;
    for (var j = _lines.length - 1; j >= 0; j--) {
      if (!_lines[j].isUser) {
        prevBotLine = _lines[j];
        break;
      }
    }
    if (prevBotLine?.agentId == agentId) return null;
    return AgentPersonaCatalog.byId(agentId).displayName;
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialCare != null) {
      _applyCare(widget.initialCare!);
      _lines.first.text =
          ct('We can take this at your pace. What would help right now?');
    }
    if (widget.initialDraft != null) {
      _controller.text = widget.initialDraft!;
    } else if (widget.initialCare == null &&
        !widget.startWithVoice &&
        !widget.listenNow) {
      _offerUnansweredQuestion();
    }
    if (widget.chatHistory.enabled) unawaited(_restoreSavedChats());
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _voiceInput = widget.speechInput ?? NeuraVoiceInputRouter.instance;
    if (NeuraMorningReflection.instance.enabled) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_offerMorningReflection()),
      );
    }
    if (NeuraOnThisDay.instance.enabled) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_offerOnThisDay()),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_offerOnOpen()),
    );
    if (NeuraPrefsCache.prefsOrNull?.containsKey(
          NeuraWorryParking.storageKey,
        ) ??
        false) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_offerWorryTime()),
      );
    }
    _voiceStatusSub = _voiceInput.statusStream.listen((message) {
      if (!mounted || !_continuousMode) return;
      // While taking notes, a recognizer that ended its own listening window
      // (silence, one finished utterance) simply starts the next one.
      if (_notes.active.value &&
          (message == NeuraLocalSpeechInput.silenceEnded ||
              message == NeuraLocalSpeechInput.listeningStopped ||
              message == NeuraLocalSpeechInput.unsureHeard)) {
        _voiceSession++;
        setState(() => _listening = false);
        unawaited(_startListeningTurn());
        return;
      }
      if (message == NeuraLocalSpeechInput.unsureHeard) {
        // Recognition already stopped. Keep the doubtful words in the box so
        // the person can fix them; ending the conversation would erase them.
        _voiceSession++;
        setState(() {
          _continuousMode = false;
          _listening = false;
          _heardText = _controller.text;
        });
        _showVoiceNotice(message);
        return;
      }
      unawaited(_endConversation().catchError((_) {}));
      _showVoiceNotice(message);
    });
    _tts.stopUnconfirmed.addListener(_speechStopFailed);
    _tts.missingVoice.addListener(_onMissingVoice);
    _notes.active.addListener(_onNotesChanged);
    _notes.phrases.addListener(_onNotesChanged);
    if (widget.startWithVoice) {
      NeuraStartupVoicePrefs.instance.enabled
          .addListener(_onStartupVoiceChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_greetAndListen());
      });
    } else if (widget.listenNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_listenNow());
      });
    }
    // Without an approved cloud provider the standard route can only give
    // canned keyword replies. On Windows, start on the private Ollama model
    // instead so spoken and typed questions get a real answer.
    _localOllama = widget.initialCare?.localOnly == true ||
        !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.windows &&
            !_ai.isConfigured;
    _controller.addListener(_onDraftChanged);
    _localSession = widget.localSession ?? LocalConversationSession();
    _localSession.addListener(_onLocalChanged);
    SafeBoot.instance.safeMode.addListener(_stopForSafeMode);
    CompanionPrivacy.active.addListener(_stopForSafeMode);
    SafeBoot.instance.restartRequired.addListener(_stopForSafeMode);
    unawaited(_initAgent());
    WakeWordListenerService.instance.pause();
    // Start the system voice now so the first spoken reply does not also pay
    // for engine start-up and voice selection.
    if (_tts.replySpeechMode != NeuraReplySpeechMode.off) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_tts.warmUp().catchError((_) {}));
      });
    }
  }

  void _onLocalChanged() {
    if (!mounted) return;
    setState(() {
      if (_localSelected &&
          (_localSession.state == LocalConversationState.disabled ||
              _localSession.state == LocalConversationState.error ||
              _localSession.state == LocalConversationState.unavailable ||
              _localSession.state == LocalConversationState.blocked)) {
        ++_localSerial;
        _localLines.clear();
        _controller.clear();
        _busy = false;
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = NeuraShell.of(context);
    if (!identical(_observedShell, shell)) {
      _observedShell?.removeListener(_onShellChanged);
      _observedShell = shell;
      shell.addListener(_onShellChanged);
      _roomMover.observe(shell.room);
    }
    // Opaque covering routes disable chat's tickers. Approval dialogs remain
    // part of the active turn and must not cancel the request they approve.
    final current = TickerMode.valuesOf(context).enabled;
    final wasCurrent = _routeVisible;
    _routeVisible = current;
    _syncPresence();
    if (wasCurrent && !current) {
      _stopWarmUp();
      _noteUnanswered('chat_covered');
      _clearThread();
      unawaited(_endConversation().catchError((_) {}));
    }
    if (widget.startWithVoice &&
        !current &&
        (_listening || _startingListening || _startupGreeting)) {
      unawaited(_endConversation().catchError((_) {}));
    }
  }

  void _onStartupVoiceChanged() {
    if (!NeuraStartupVoicePrefs.instance.enabled.value) {
      unawaited(_endConversation().catchError((_) {}));
    }
  }

  Future<void> _greetAndListen() async {
    if (!mounted ||
        _micBlocked ||
        !NeuraStartupVoicePrefs.instance.enabled.value) {
      return;
    }
    _continuousMode = true;
    final session = ++_voiceSession;
    if (!_voiceSessionActive(session)) {
      _continuousMode = false;
      return;
    }
    setState(() => _startupGreeting = true);
    try {
      await WakeWordListenerService.instance
          .stop()
          .timeout(const Duration(seconds: 3));
      await AmbientListeningService.instance
          .stop()
          .timeout(const Duration(seconds: 3));
      if (!_voiceSessionActive(session)) return;
      await _tts.prepareLocalStartupVoice();
      if (!_voiceSessionActive(session)) return;
      // Completion is awaited: Neura must not hear and submit her own greeting.
      await _tts
          .speak(
            "Hi, I'm Neura. I'm here and ready to listen.",
            requireCompletion: true,
          )
          .timeout(const Duration(seconds: 15));
      if (!_voiceSessionActive(session) ||
          !NeuraStartupVoicePrefs.instance.enabled.value) {
        return;
      }
      await _startListeningTurn();
    } catch (_) {
      if (_voiceSessionActive(session)) {
        await _endConversation();
        _showVoiceNotice('Startup voice could not start. You can still type.');
      }
    } finally {
      if (mounted) setState(() => _startupGreeting = false);
    }
  }

  Future<void> _listenNow() async {
    if (!mounted ||
        _micBlocked ||
        _localSelected ||
        _continuousMode ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value) {
      return;
    }
    _continuousMode = true;
    await _startListeningTurn();
  }

  Future<void> _startLocalChat() async {
    if (!_localSession.canStart) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start offline text chat?'),
        content: const Text(
          'Only new text you type enters this local session. '
          'Previous chats, journals, files, memories, photos and voice stay outside it. '
          'Text stays in RAM and is cleared when the session ends. '
          'The model can make mistakes. Stopping or leaving the foreground ends the session.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start offline chat'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || !_localSession.canStart) return;
    await _endConversation();
    if (!mounted || !_localSession.canStart) return;
    setState(() {
      _localSelected = true;
      _clearThread();
      _localOllama = false;
      ++_localSerial;
      _localLines.clear();
      _controller.clear();
      _selectedContext = null;
      _includeMemory = false;
      _busy = false;
    });
    await _localSession.start();
  }

  Future<void> _useStandardChat() async {
    await _localSession.stop();
    if (!mounted) return;
    setState(() {
      _localSelected = false;
      ++_localSerial;
      _localLines.clear();
      _controller.clear();
      _busy = false;
    });
  }

  void _trimLocalLines() {
    while (_localLines.length > 8 ||
        _localLines.fold<int>(
              0,
              (n, line) => n + utf8.encode(line.text).length,
            ) >
            8192) {
      // Whole older turns only; an in-flight newest user line is never queued.
      _localLines.removeRange(0, _localLines.length >= 2 ? 2 : 1);
    }
  }

  Future<void> _sendLocalText(String text, {required bool hasImage}) async {
    if (hasImage || _selectedContext != null || _includeMemory) {
      _showVoiceNotice('Offline chat accepts only typed text.');
      return;
    }
    if (_busy) {
      await _localSession.stop();
      return;
    }
    if (!_localSession.canSend) {
      _showVoiceNotice('Start the offline session and wait until it is ready.');
      return;
    }
    if (utf8.encode(text).length > 2048) {
      _showVoiceNotice('Send a shorter message for this low-memory session.');
      return;
    }
    final serial = ++_localSerial;
    setState(() {
      _localLines.add(_ChatLine.user(text));
      _trimLocalLines();
      _controller.clear();
      _busy = true;
    });
    _scrollToEnd();
    _reactToFeeling(text);
    // Preserve the existing explicit-crisis routing floor using only this
    // typed message and reviewed static resources. No mood/history lookup,
    // storm-event write, or model inference enters this support path.
    final scan = CrisisTextScan.of(text);
    final playbook =
        scan.crisis ? CrisisPlaybookSurface.select(scan, text) : null;
    final reply = scan.crisis
        // The device locale: the app's resolved locale falls back to en-US
        // and would show US lines everywhere.
        ? '${SupportResources.forLocale(WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(), youth: neuraSupportIsYoung())}'
            '${playbook == null ? '' : '\n\n${CrisisPlaybookSurface.format(playbook)}'}'
        : await _replyLocalWithPresence(text);
    if (!mounted ||
        !_localSelected ||
        serial != _localSerial ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    setState(() {
      _busy = false;
      if (reply != null) _localLines.add(_ChatLine.bot(reply));
      _trimLocalLines();
    });
    _scrollToEnd();
    if (reply != null) _expressOwnReply(reply, userText: text);
  }

  Future<String?> _replyLocalWithPresence(String text) async {
    final thinking = NeuraCompanionPresence.instance.acquireThinking();
    try {
      return await _localSession.reply(text);
    } finally {
      thinking?.release();
    }
  }

  void _stopForSafeMode() {
    if (!CompanionPrivacy.active.value &&
        !SafeBoot.instance.safeMode.value &&
        !SafeBoot.instance.restartRequired.value) {
      return;
    }
    _leftUnanswered = null;
    _notes.pause();
    _clearThread();
    _notes.pause();
    _memoryPermission?.revoke();
    _memoryPermission = null;
    _includeMemory = false;
    final hadVoice = _continuousMode || _listening || _startingListening;
    _voiceSession++;
    _continuousMode = false;
    _clearPatience();
    _listening = false;
    _syncPresence();
    if (mounted) {
      setState(() {
        if (hadVoice) _controller.clear();
      });
    }
    unawaited(_interruptActiveReply(flush: false).catchError((_) {}));
    unawaited(_voiceInput.stopRecording().catchError((_) => ''));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncPresence();
    if (state != AppLifecycleState.resumed) {
      // This also cancels a running warm-up. It restarts only when the person
      // types or speaks again, never by itself.
      _stopWarmUp();
      // On a computer, `inactive` only means another window was clicked. The
      // microphone and voice stop, but a written reply may finish.
      final finishReply = state == AppLifecycleState.inactive &&
          _desktopComposer &&
          _activeReplyId != null;
      if (!finishReply) _noteUnanswered('app_inactive');
      _clearThread();
      _memoryPermission?.revoke();
      _memoryPermission = null;
      _includeMemory = false;
      unawaited(
          _endConversation(keepWrittenReply: finishReply).catchError((_) {}));
    }
  }

  Future<void> _initAgent() async {
    await AgentSelectionService.instance.load();
    if (!mounted) return;
    final room = NeuraShell.of(context).room;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(room);
    });
    _opened = true;
    _warmOnOpen();
  }

  bool _opened = false;

  /// A chat opened to talk starts loading at once: a cold first reply takes
  /// minutes, far longer than typing a message. Reviewed drafts, companion
  /// notes and voice openings still wait until the person types or speaks.
  void _warmOnOpen() {
    if (!_opened ||
        !_routeVisible ||
        widget.initialDraft != null ||
        widget.initialCare != null ||
        widget.startWithVoice ||
        widget.listenNow) {
      return;
    }
    _warmOffline();
  }

  String? _warmedPrompt;
  DateTime? _warmedAt;
  bool _warming = false;

  void _stopWarmUp() {
    _warmedPrompt = null;
    if (_warming) NeuraOllamaChat.cancelWarmUp();
    _warming = false;
  }

  /// Loads the on-device model and pre-reads this room's offline prompt when
  /// chat opens, or when the user starts typing or speaking, so the work
  /// overlaps with composing the message. Nothing is shown or spoken. Only for the
  /// selected offline route; Safe Mode, background and native admission
  /// checks still apply. Repeats only when the prompt changes or Ollama's
  /// keep-alive may have unloaded the model.
  void _warmOffline() {
    if (!mounted || !_localOllama || _localSelected || _busy) return;
    if (!_foreground || SafeBoot.instance.safeMode.value) return;
    final room = NeuraShell.of(context).room.id;
    final prompt = '${_activeAgent.id}|$room|${_conversationMode.name}';
    final now = DateTime.now();
    final at = _warmedAt;
    if (prompt == _warmedPrompt &&
        at != null &&
        now.difference(at) < const Duration(minutes: 4)) {
      return;
    }
    _warmedPrompt = prompt;
    _warmedAt = now;
    _warming = true;
    unawaited(_ai
        .warmOffline(
      agentId: _activeAgent.id,
      roomId: room,
      conversationMode: _conversationMode,
    )
        .then((ready) {
      if (_warmedAt != now || _warmedPrompt != prompt) return;
      _warming = false;
      // A warm-up that did not finish may be tried again, but not on every
      // keystroke while Ollama is closed.
      if (!ready) {
        _warmedAt =
            DateTime.now().subtract(const Duration(minutes: 3, seconds: 50));
      }
    }));
  }

  void _onDraftChanged() {
    if (_controller.text.trim().isNotEmpty) _warmOffline();
  }

  /// Every visible state change also re-derives the avatar's presence, so
  /// listening/thinking can never drift from what the chat is showing.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _syncPresence();
  }

  void _syncPresence() {
    final activeLine = _activeBotLine;
    _presence.update(
      listening: _listening,
      // Thinking lasts from the request until the first reply text appears;
      // after that the TTS bridge owns talking and visemes.
      awaitingReply: _busy && (activeLine == null || activeLine.text.isEmpty),
      suppressed: _disposed ||
          !_foreground ||
          !_routeVisible ||
          SafeBoot.instance.safeMode.value,
    );
  }

  @override
  void dispose() {
    _tts.stopUnconfirmed.removeListener(_speechStopFailed);
    _tts.missingVoice.removeListener(_onMissingVoice);
    _notes.active.removeListener(_onNotesChanged);
    _notes.phrases.removeListener(_onNotesChanged);
    // Leaving chat pauses note-taking; nothing is saved without a tap.
    _notes.pause();
    _disposed = true;
    _observedShell?.removeListener(_onShellChanged);
    _patienceTimer?.cancel();
    _stopHearingWatch();
    // The banner lives on the app-wide messenger; it belongs to this screen.
    _reflectionBanner?.hideCurrentMaterialBanner();
    _presence.reset();
    _clearThread();
    _memoryOwner?.removeListener(_onPendingMemoryChanged);
    _memoryPermission?.revoke();
    ++_localSerial;
    _localLines.clear();
    _localSession.removeListener(_onLocalChanged);
    _localSession.dispose();
    _voiceSession++;
    _continuousMode = false;
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_stopForSafeMode);
    CompanionPrivacy.active.removeListener(_stopForSafeMode);
    SafeBoot.instance.restartRequired.removeListener(_stopForSafeMode);
    _voiceStatusSub?.cancel();
    if (widget.startWithVoice) {
      NeuraStartupVoicePrefs.instance.enabled
          .removeListener(_onStartupVoiceChanged);
    }
    _voiceSub?.cancel();
    _finalPhraseSub?.cancel();
    _noteUnanswered('left_chat');
    final left = _leftUnanswered;
    if (left != null) {
      NeuraUnansweredQuestion.instance
          .keep(left.text, profileEpoch: left.profileEpoch);
    }
    _replyUpdates?.dispose();
    _replySpeech?.cancel();
    _stopWarmUp();
    _ai.cancelActiveGeneration();
    unawaited(_tts.stop().catchError((_) {}));
    if (_listening || _startingListening || _voiceInput.isListening) {
      unawaited(_voiceInput.stopRecording());
    }
    // Closing a local conversation must not restart a different recognizer.
    // Ambient/wake-word capture needs its own explicit start again.
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// The question whose reply stopped because the person went elsewhere, and
  /// the profile state when they sent it. Kept for the next visit only if
  /// this screen closes; until then it is still visible in the chat.
  ({String text, int profileEpoch})? _leftUnanswered;
  int _activeReplyProfileEpoch = 0;

  /// Call before a departure stops the reply. Does nothing if any of it was
  /// already shown.
  void _noteUnanswered(String reason) {
    final id = _activeReplyId;
    if (id == null || (_activeBotLine?.text.trim().isNotEmpty ?? false)) return;
    unawaited(AppLog.instance.info('chat_reply_abandoned', {
      'utterance_id': id,
      'reason': reason,
    }));
    for (final line in _lines.reversed) {
      if (!line.isUser || line.utteranceId != id) continue;
      if (line.retryable &&
          line.imageBase64 == null &&
          !CrisisTextScan.of(line.text).crisis) {
        _leftUnanswered =
            (text: line.text, profileEpoch: _activeReplyProfileEpoch);
      }
      return;
    }
  }

  /// Puts a kept question back in the box. The person decides whether to send.
  void _offerUnansweredQuestion() {
    final question = NeuraUnansweredQuestion.instance.take();
    if (question == null) return;
    _controller.text = question;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showVoiceNotice('You left before I could answer. '
          'Your message is ready to send again.');
    });
  }

  Future<void> _openOfflineControls() async {
    await _endConversation();
    if (!mounted) return;
    final budget = await showDialog<NeuraOfflineBudget>(
      context: context,
      builder: (_) => NeuraOfflineControls(budget: _offlineBudget),
    );
    if (mounted && budget != null) setState(() => _offlineBudget = budget);
  }

  Future<void> _openDailyPlan() async {
    await _endConversation();
    if (!mounted) return;
    _clearThread();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const NeuraDailyPlanScreen()),
    );
  }

  void _clearThread() {
    _clearCare();
    _lastSpokenForRepair = null;
    _threadEpoch++;
    _thread.clear();
    for (final editor in _threadEditors) {
      editor.clear();
    }
  }

  Future<void> _openCompanionTool(Widget screen) async {
    await _endConversation();
    if (!mounted) return;
    _clearThread();
    await Navigator.push<void>(
        context, MaterialPageRoute(builder: (_) => screen));
  }

  Future<void> _editThread() async {
    await _endConversation();
    if (!mounted) return;
    final epoch = _threadEpoch;
    final topic = TextEditingController(text: _thread.topic);
    final correction = TextEditingController(text: _thread.correction);
    _threadEditors.addAll([topic, correction]);
    var enabled = _thread.enabled;
    final route = DialogRoute<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: const Text('Conversation thread'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text(
                        'Keep a short topic and your latest correction for this offline session. '
                        'Only your words are kept. This shares the existing context budget and clears when you leave the app, switch routes, or enter Safe Mode.'),
                    SwitchListTile(
                        title: const Text('Keep this session’s thread'),
                        value: enabled,
                        onChanged: (value) => update(() => enabled = value)),
                    TextField(
                        controller: topic,
                        maxLength: 160,
                        decoration: const InputDecoration(
                            labelText: 'Current topic or goal')),
                    TextField(
                        controller: correction,
                        maxLength: 160,
                        decoration: const InputDecoration(
                            labelText: 'Latest correction')),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Apply for this session'))
                  ],
                )));
    final accepted = await Navigator.of(context).push(route);
    await route.completed;
    if (mounted &&
        epoch == _threadEpoch &&
        accepted == true &&
        !SafeBoot.instance.safeMode.value &&
        !SafeBoot.instance.restartRequired.value) {
      try {
        setState(() {
          _thread.update(topic.text, correction.text);
          _thread.enabled = enabled;
          if (!enabled) _thread.clear();
        });
      } on FormatException {
        _showVoiceNotice('Keep each thread field within 160 UTF-8 bytes.');
      }
    }
    _threadEditors.removeWhere((c) => c == topic || c == correction);
    topic.dispose();
    correction.dispose();
  }

  static const _autoSentinel = '__auto__';

  Future<void> _openAgentPicker() async {
    final selected = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final room = NeuraShell.of(context).room;
        final auto = AgentSelectionService.instance.isAuto;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.auto_mode),
                  title: const Text('Auto'),
                  subtitle: Text('Matches ${room.title}'),
                  trailing: auto ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.of(sheetContext).pop(_autoSentinel),
                ),
                const Divider(height: 1),
                for (final agent in AgentPersonaCatalog.all)
                  if (!agent.isInternal)
                    ListTile(
                      leading: Icon(agent.icon),
                      title: Text(agent.displayName),
                      subtitle: Text(agent.tagline),
                      trailing: (!auto && _activeAgent.id == agent.id)
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => Navigator.of(sheetContext).pop(agent.id),
                    ),
              ],
            ),
          ),
        );
      },
    );

    if (selected == null) return;
    await AgentSelectionService.instance.setExplicitAgent(
      selected == _autoSentinel ? null : selected,
    );
    if (!mounted) return;
    final room = NeuraShell.of(context).room;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(room);
    });
  }

  Future<void> _pickAndSendImage() async {
    if (_busy) return;
    final XFile? picked = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1568,
      imageQuality: 85,
    );
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    final ext = picked.name.split('.').last.toLowerCase();
    final mediaType = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      _ => 'image/jpeg',
    };
    await _send(imageBase64: base64Encode(bytes), imageMediaType: mediaType);
  }

  Future<void> _pickTextContext() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: NeuraSelectedContext.extensions,
      );
      if (file == null || !mounted) return;
      if ((file.lengthSync() ?? 0) > NeuraSelectedContext.maxBytes) {
        throw const FormatException('Choose a text file up to 32 KB.');
      }
      final stream = file.readAsByteStream();
      final bytes = <int>[];
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > NeuraSelectedContext.maxBytes) {
          throw const FormatException('Choose a text file up to 32 KB.');
        }
        bytes.addAll(chunk);
      }
      final selected = NeuraSelectedContext.fromBytes(file.name, bytes);
      if (!mounted || _busy) return;
      setState(() => _selectedContext = selected);
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The file could not be selected.')),
        );
      }
    }
  }

  /// Saves a finished exchange when the person has turned on chat history.
  /// Nothing is saved while the screen is hidden for privacy, and a failed
  /// save never interrupts the conversation.
  Future<void> _saveExchange(String userText, String reply) async {
    final history = widget.chatHistory;
    if (!history.enabled || CompanionPrivacy.active.value) return;
    try {
      await history.saveExchange(userText, reply);
    } catch (error, stack) {
      await AppLog.instance.caught('chat_history_save_failed', error, stack);
    }
  }

  /// Shows saved chats above the greeting's replies, under a caption. They
  /// are display-only (see [_ChatLine.restored]).
  Future<void> _restoreSavedChats() async {
    final history = widget.chatHistory;
    if (!history.enabled) return;
    List<NeuraSavedChatTurn> saved;
    try {
      saved = await history.load();
    } catch (error, stack) {
      await AppLog.instance.caught('chat_history_load_failed', error, stack);
      return;
    }
    if (!mounted || saved.isEmpty || CompanionPrivacy.active.value) return;
    setState(() {
      final restored = [
        for (final turn in saved)
          _ChatLine(turn.isUser, turn.text,
              createdAt: turn.at.toLocal(), agentId: _activeAgent.id)
            ..restored = true,
      ];
      restored.first.agentCaption = 'Saved earlier on this PC';
      _lines.insertAll(_lines.isEmpty ? 0 : 1, restored);
    });
  }

  void _trimOllamaVisibleHistory() {
    // Failure notices are never sent to the model, so they do not count
    // against its visible-history budget; they go when older turns go.
    final counted = <int>[
      for (var i = 1; i < _lines.length; i++)
        if (!_lines[i].failed) i,
    ];
    final first = NeuraOllamaChat.firstRetainedVisibleMessage(
      [for (final i in counted) _lines[i].text],
    );
    if (first > 0) _lines.removeRange(1, counted[first - 1] + 1);
  }

  bool _manualSendPending = false;

  static bool get _desktopComposer => switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.linux ||
        TargetPlatform.macOS =>
          true,
        _ => false,
      };

  /// Enter sends; Shift+Enter falls through to the editor as a new line.
  /// Enter that confirms an IME composition is left to the editor.
  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter) ||
        HardwareKeyboard.instance.isShiftPressed ||
        _composingText) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _submitComposer();
    return KeyEventResult.handled;
  }

  /// An IME composition with text still open; a collapsed range is not one.
  bool get _composingText {
    final composing = _controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  bool _composerSubmitting = false;

  /// One send per draft. Enter, the keyboard's Send action and the Send
  /// button cannot start a second send of the same draft while the first is
  /// still interrupting a reply or closing the microphone. The guard lifts
  /// once the draft is consumed, so typing to interrupt keeps working.
  void _submitComposer() {
    if (_composerSubmitting) return;
    _composerSubmitting = true;
    var released = false;
    late final VoidCallback onChange;
    void release() {
      if (released) return;
      released = true;
      if (mounted) _controller.removeListener(onChange);
      _composerSubmitting = false;
    }

    onChange = () {
      if (_controller.text.isEmpty) release();
    };
    _controller.addListener(onChange);
    unawaited(_sendFromComposer().whenComplete(release));
  }

  Future<void> _sendFromComposer() async {
    if (_manualSendPending || _turnEnding) return;
    if (!_listening && !_startingListening && !_voiceInput.isListening) {
      await _send();
      return;
    }
    final draft = _controller.text.trim();
    if (draft.isEmpty) return;
    final session = _voiceSession;
    final thread = _threadEpoch;
    _manualSendPending = true;
    try {
      await _endConversation();
      if (!mounted ||
          session + 1 != _voiceSession ||
          thread != _threadEpoch ||
          !_foreground ||
          !_routeVisible ||
          SafeBoot.instance.safeMode.value ||
          CompanionPrivacy.active.value ||
          _controller.text.isNotEmpty) {
        return;
      }
      _controller.text = draft;
      final input = _voiceInput;
      if (input is NeuraVoiceInputRouter &&
              input.lastFailure == 'capture_unconfirmed' ||
          input is NeuraLocalSpeechInput &&
              input.lastFailure == 'capture_unconfirmed') {
        _showVoiceNotice(
            'Microphone stop could not be confirmed. Your draft is still here.');
        return;
      }
      await _send();
    } finally {
      _manualSendPending = false;
    }
  }

  Future<void> _send({String? imageBase64, String? imageMediaType}) async {
    if (CompanionPrivacy.active.value ||
        !_foreground ||
        !_routeVisible ||
        SafeBoot.instance.safeMode.value) {
      return;
    }
    final text = _controller.text.trim();
    final hasImage = imageBase64 != null;
    if (text.isEmpty && !hasImage) return;
    final repairRequest = text
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceFirst(RegExp(r'^(?:hey )?neura[, ]+'), '')
        .replaceFirst(RegExp(r'[.!?]+$'), '');
    if (RegExp(r'^(?:hey )?neura[, ]+', caseSensitive: false).hasMatch(text) &&
        const {
          "that's not what i meant",
          'that is not what i meant',
          'no es lo que quise decir',
          'non è quello che intendevo',
          'das habe ich nicht gemeint',
          "ce n'est pas ce que je voulais dire",
        }.contains(repairRequest)) {
      await _repairLastSpoken();
      return;
    }
    final teaching = hasImage ? null : CompanionRoutine.teachingRequest(text);
    if (teaching != null) {
      await _openCompanionTool(CompanionToolsScreen(
          tool: CompanionTool.routines, routineProposal: teaching));
      return;
    }
    final followup = hasImage || CrisisTextScan.of(text).crisis
        ? null
        : CompanionFollowup.proposalFrom(text, DateTime.now());
    if (followup != null) {
      await _openCompanionTool(CompanionCareScreen(followupProposal: followup));
      return;
    }
    final routine = CompanionToolsService.instance.matchRoutine(text);
    if (routine != null) {
      await _openCompanionTool(
          CompanionToolsScreen(tool: CompanionTool.routines, routine: routine));
      return;
    }
    if (_careContext != null && (!_localOllama || _localSelected)) {
      _showVoiceNotice(
          ct('Selected context is only available in local Ollama chat.'));
      return;
    }
    final heard = _heardText?.trim();
    _heardText = null;
    _lastSpokenForRepair = heard != null && heard.isNotEmpty ? text : null;
    final heardLanguage = _heardLanguageCode;
    _heardLanguageCode = null;
    final spoken = heard != null && heard.isNotEmpty && heard == text;
    final correction = heard != null && heard.isNotEmpty && !spoken
        ? NeuraSpokenLexicon.proposeFrom(heard: heard, sent: text)
        : null;
    // Consume intentional notes before either model route or its context.
    final noteCommand = !CrisisTextScan.of(text).crisis
        ? NeuraNoteCommand.parse(text, typed: true)
        : null;
    if (noteCommand != null) {
      if (hasImage) {
        _showVoiceNotice(
            'Notes keep text only. Remove the photo to save a note.');
        return;
      }
      await _handleNoteCommand(noteCommand);
      return;
    }
    if (_localSelected) {
      await _sendLocalText(text, hasImage: hasImage);
      return;
    }
    if ((_selectedContext != null || (_includeMemory && !_localOllama)) &&
        !_ai.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Configure a model provider before using selected context.',
          ),
        ),
      );
      return;
    }

    if (_busy) {
      await _interruptActiveReply();
      if (!mounted) return;
    }

    // "Note to future me: ..." and "park it: ..." are saved on this device
    // and never sent. Crisis language is never filed away silently: it goes
    // through the normal reply and its guardrails instead.
    final private = !hasImage && !CrisisTextScan.of(text).crisis;
    final futureNote = private ? NeuraFutureNotes.noteFrom(text) : null;
    if (futureNote != null) {
      await _saveFutureNote(futureNote);
      return;
    }
    // Answer in the language they used: what the recognizer reported for a
    // spoken turn, else a clear guess from the words, else the language the
    // conversation was already in.
    final turnLanguage =
        (spoken ? NeuraLanguage.fromCode(heardLanguage) : null) ??
            NeuraLanguageGuess.of(text);
    if (turnLanguage != null) _conversationLanguage = turnLanguage;
    final replyLanguage = turnLanguage ??
        _conversationLanguage ??
        ((_careStyle != null || _understandFirst || _lowDemand)
            ? CompanionLocale.language
            : null);
    final worry = private ? NeuraWorryParking.worryFrom(text) : null;
    if (worry != null) {
      await _parkWorry(worry);
      return;
    }
    final kindWords = private ? NeuraFutureNotes.complimentFrom(text) : null;
    if (kindWords != null) {
      await _keepKindWords(kindWords);
      return;
    }

    final room = NeuraShell.of(context).room;
    if (_localOllama &&
        utf8.encode(text).length > _offlineBudget.contextBytes) {
      _showVoiceNotice(
        'Shorten this message or choose Standard in offline controls.',
      );
      return;
    }
    final conversationMode = _conversationMode;
    final policy = NeuraChatPolicy.forRoom(room.id);
    final localOllama = _localOllama;
    if (localOllama) _thread.observeUserTurn(text);
    final threadContext = localOllama ? _thread.context : '';
    final careSelection = _careContext;
    String careText = '';
    try {
      careText = _careContext?.consume() ?? '';
    } catch (_) {
      _careContext = null;
      _showVoiceNotice(ct('This context selection expired.'));
      return;
    }
    _careContext = null;
    final careTurn = CompanionCareTurn(
        style: _careStyle,
        understandFirst: _understandFirst,
        lowDemand: _lowDemand,
        context: careText,
        contextSelection: careSelection);
    final selectedContext = _selectedContext;
    final includeMemory = _includeMemory && policy.persistMemory;
    final historyIncludedPrivateContext = _privateContextUsed;
    // Derived replies remain in the visible history after next-reply controls
    // reset. Keep their privacy restrictions for the lifetime of this chat.
    _privateContextUsed = _privateContextUsed ||
        selectedContext != null ||
        includeMemory ||
        careText.isNotEmpty;
    // Raw conversations are not an admitted scoped-memory class.
    const persistMemory = false;
    final memoryPermission = includeMemory ? _memoryPermission : null;
    if (!includeMemory) _memoryPermission?.revoke();
    _memoryPermission = null;
    final cloudContextReceipt = NeuraContextReceipt(
      route: localOllama
          ? NeuraReplyRoute.onDevice
          : NeuraReplyRoute.approvedCloud,
      roomId: room.id,
      usedVisibleHistory: true,
      usedSelectedText: selectedContext != null,
      usedPermittedMemory: includeMemory,
      usedSelectedCare: careText.isNotEmpty,
      historyIncludedPrivateContext: historyIncludedPrivateContext,
      usedImage: hasImage,
      savedToLongTermMemory: persistMemory,
    );
    final displayText =
        text.isEmpty && hasImage ? 'What do you see in this photo?' : text;
    final generationId =
        '${DateTime.now().microsecondsSinceEpoch}-${_generationSerial++}';

    setState(() {
      _lines.add(
        _ChatLine.user(
          displayText,
          utteranceId: generationId,
          imageBase64: imageBase64,
          imageMediaType: imageMediaType,
        )..retryable =
            selectedContext == null && !includeMemory && careSelection == null,
      );
      if (localOllama) _trimOllamaVisibleHistory();
      _controller.clear();
      _selectedContext = null;
      _includeMemory = false;
      _busy = true;
      _activeReplyId = generationId;
      _activeReplyProfileEpoch = LocalProfileService.instance.epoch;
      _leftUnanswered = null;
    });
    _scrollToEnd();
    _reactToFeeling(text);
    if (correction != null) _offerSpokenCorrection(correction);
    await AppLog.instance.info('chat_turn', {
      'character_count': displayText.runes.length,
      'has_image': hasImage,
      'utterance_id': generationId,
      'room': room.id,
      'persist': persistMemory,
    });
    if (!mounted || _activeReplyId != generationId) return;

    // Saved chats shown from saved history are for the person only; they
    // never travel to a model as context.
    final history = _lines
        .skip(1)
        .where((l) =>
            !l.failed &&
            !l.restored &&
            (l.text.isNotEmpty || l.imageBase64 != null))
        .map(
          (l) => NeuraChatTurn(
            isUser: l.isUser,
            text: l.text,
            imageBase64: l.imageBase64,
            imageMediaType: l.imageMediaType,
          ),
        )
        .toList();

    if (!localOllama && !_ai.isConfigured) {
      await _fallbackToLocalReply(
        displayText,
        generationId: generationId,
        persistMemory: persistMemory,
        imageAttached: hasImage,
      );
      return;
    }

    final botLine = _ChatLine.bot(
      '',
      agentId: _activeAgent.id,
      utteranceId: generationId,
      contextReceipt: cloudContextReceipt,
    )..agentCaption = _computeAgentCaption(_activeAgent.id);
    setState(() {
      _lines.add(botLine);
      _activeBotLine = botLine;
    });
    _scrollToEnd();

    final useStreamSpeech =
        _speechEnabled && _tts.replySpeechMode == NeuraReplySpeechMode.streamed;
    _tts.setReplyLanguage(replyLanguage);
    final holdSpeech = localOllama && _tts.waitsForOfflineReply;
    final speech = ReplySpeechQueue(
      holdUntilFinished: holdSpeech,
      speak: (text) => _tts.speak(text).timeout(
        // A held reply is spoken whole, so it gets the whole-reply limit.
        _tts.speechLimit(text, Duration(seconds: holdSpeech ? 120 : 45)),
        onTimeout: () async {
          // Only this reply's playback may be stopped, and a stop failure is
          // published by the service rather than thrown into the queue.
          if (mounted && _activeReplyId == generationId) {
            await _stopNativeReply();
          }
        },
      ),
      allowed: () =>
          mounted &&
          _activeReplyId == generationId &&
          _speechEnabled &&
          _tts.replySpeechMode == NeuraReplySpeechMode.streamed &&
          !SafeBoot.instance.safeMode.value,
    );
    _replySpeech = speech;
    final updates = NeuraReplyBatch(
      schedule: (callback) {
        WidgetsBinding.instance.scheduleFrameCallback((_) => callback());
      },
      onFlush: (delta, count) {
        if (!mounted || _activeReplyId != generationId) return;
        setState(() {
          botLine.text += delta;
          botLine.seq += count;
        });
        _scrollToEnd();
        if (useStreamSpeech) speech.add(botLine.text);
      },
    );
    _replyUpdates = updates;
    try {
      await for (final delta in _ai.streamReply(
        history,
        agentId: _activeAgent.id,
        roomId: room.id,
        conversationMode: conversationMode,
        localOllama: localOllama,
        newestSpoken: spoken,
        replyLanguage: replyLanguage,
        offlineBudget: _offlineBudget,
        // Spoken replies stay short: each offline token costs ~0.5 s on a
        // laptop CPU, and a listener waits for the whole answer.
        offlineMaxTokens: _lowDemand
            ? 80
            : (useStreamSpeech ? NeuraOllamaChat.spokenMaxTokens : null),
        threadContext: threadContext,
        companionCare: careTurn,
        generationId: generationId,
        finishWhenUnfocused: _desktopComposer,
        selectedContext: selectedContext,
        includePermittedMemory: includeMemory,
        memoryPermission: memoryPermission,
        historyIncludesPrivateContext: _privateContextUsed,
        onToolCommand: (command) => _activeReplyId == generationId
            ? _handleToolCommand(command)
            : Future.value(false),
        requestCloudApproval: (preview) =>
            mounted && _activeReplyId == generationId
                ? showNeuraCloudRequestPreview(context, preview)
                : Future.value(false),
      )) {
        if (!mounted || _activeReplyId != generationId) return;
        updates.add(delta);
      }

      updates.flush();
      if (!mounted || _activeReplyId != generationId) return;
      await AppLog.instance.info('chat_reply_complete', {
        'utterance_id': generationId,
        'seq': botLine.seq,
        'room': room.id,
        'context_receipt': cloudContextReceipt.toMetadata(),
      });
      if (!mounted || _activeReplyId != generationId) return;
      if (!hasImage && !botLine.interrupted && !botLine.failed) {
        unawaited(_saveExchange(displayText, botLine.text));
      }
      _expressOwnReply(botLine.text, userText: text);
      if (useStreamSpeech) {
        await speech.finish(botLine.text);
      } else if (_speechEnabled &&
          _tts.replySpeechMode == NeuraReplySpeechMode.afterComplete &&
          botLine.text.trim().isNotEmpty) {
        await _speakTextReply(botLine.text);
      }
      if (!mounted || _activeReplyId != generationId) return;
      unawaited(_offerFutureNote(text));
      _offerPromiseCatch(text,
          reportedLanguageCode: spoken ? heardLanguage : null);
      if (!mounted || _activeReplyId != generationId) return;
      await _settlePlannerChange(generationId);
      if (!mounted || _activeReplyId != generationId) return;
      await _settleRoomMove(generationId);
      if (!mounted || _activeReplyId != generationId) return;
      await _settleScreenOpen(generationId);
    } on NeuraGenerationCancelled catch (e) {
      if (!mounted || _activeReplyId != generationId) return;
      updates.flush();
      speech.cancel();
      await _stopNativeReply();
      await AppLog.instance.info('chat_generation_cancelled', {
        'utterance_id': e.generationId,
        'seq': botLine.seq,
      });
      if (mounted) {
        setState(() => botLine.interrupted = true);
      }
      if (_continuousMode) await _endConversation();
      return;
    } catch (error, stack) {
      if (!mounted || _activeReplyId != generationId) return;
      updates.flush();
      speech.cancel();
      await _stopNativeReply();
      await AppLog.instance.caught(
        'chat_generation_failed',
        error,
        stack,
        context: <String, Object?>{'utterance_id': generationId},
      );
      if (!mounted || _activeReplyId != generationId) return;

      if (localOllama) {
        setState(() {
          botLine.text =
              'Offline reply unavailable. Check that Ollama is open and '
              'qwen3:4b-instruct is installed. No cloud request was made.';
          botLine.interrupted = true;
          botLine.failed = true;
        });
        // Say what is actually wrong when it can be told. The reply stays
        // busy for this short check, so Try again cannot collide with it.
        final hint = await _ai.explainOfflineFailure();
        unawaited(AppLog.instance.info('offline_failure_checked', {
          'utterance_id': generationId,
          'reason': hint?.code ?? 'check_unavailable',
        }));
        if (!mounted || _activeReplyId != generationId) return;
        if (hint != null) {
          setState(() => botLine.text = 'Offline reply unavailable. '
              '${hint.advice} No cloud request was made.');
        }
        if (_continuousMode) await _endConversation();
        return;
      }
      if (botLine.text.isEmpty) {
        setState(() => _lines.remove(botLine));
        await _fallbackToLocalReply(
          displayText,
          generationId: generationId,
          persistMemory: persistMemory,
          imageAttached: hasImage,
        );
      } else {
        setState(() => botLine.interrupted = true);
      }
      return;
    } finally {
      _tts.setReplyLanguage(null);
      _roomMover.drop(generationId);
      _screenOpener.drop(generationId);
      _plannerKeeper.drop(generationId);
      updates.dispose();
      if (identical(_replyUpdates, updates)) _replyUpdates = null;
      speech.cancel();
      if (identical(_replySpeech, speech)) _replySpeech = null;
      if (mounted && _activeReplyId == generationId) {
        setState(() {
          _busy = false;
          _activeReplyId = null;
          _activeBotLine = null;
          if (localOllama) _trimOllamaVisibleHistory();
        });
      }
    }

    if (_continuousMode && mounted && !_busy) {
      unawaited(_startListeningTurn());
    }
  }

  /// The typed message whose reply failed, if it can simply be sent again.
  /// Only the latest exchange can be retried, so a retry never lands after
  /// later turns, and only a plain typed request with no one-time context.
  _ChatLine? _failedRequest(_ChatLine failed) {
    if (_lines.isEmpty || !identical(_lines.last, failed)) return null;
    for (final line in _lines.reversed) {
      if (line.isUser && line.utteranceId == failed.utteranceId) {
        return line.retryable &&
                line.imageBase64 == null &&
                line.text.trim().isNotEmpty
            ? line
            : null;
      }
    }
    return null;
  }

  bool _retryable(_ChatLine failed) => _failedRequest(failed) != null;

  /// Whether Try again can run now: nothing in flight, no microphone, and
  /// an empty composer, so a draft is never overwritten.
  bool get _canRetryNow =>
      !_busy &&
      !_listening &&
      !_startingListening &&
      !_voiceInput.isListening &&
      _controller.text.trim().isEmpty;

  /// Sends a failed message again as if retyped: the failed exchange is
  /// removed first so the model never sees it twice. Nothing is awaited
  /// before `_send` reads the composer.
  Future<void> _retry(_ChatLine failed) async {
    final request = _failedRequest(failed);
    if (!_canRetryNow || request == null) return;
    setState(() {
      _lines.remove(failed);
      _lines.remove(request);
      _controller.text = request.text;
    });
    unawaited(AppLog.instance.info('chat_retry', {
      'utterance_id': failed.utteranceId,
    }));
    await _send();
  }

  bool _canRate(_ChatLine line) =>
      !line.isUser &&
      line.text.trim().isNotEmpty &&
      !line.interrupted &&
      !identical(line, _activeBotLine) &&
      !LocalProfileService.instance.enabled;

  Widget _ratingRow(_ChatLine line) {
    Widget thumb(bool liked) {
      final chosen = line.rating == liked;
      return IconButton(
        visualDensity: VisualDensity.compact,
        iconSize: 16,
        color: chosen ? Colors.white : Colors.white54,
        tooltip: liked ? 'I like this reply' : 'Not like this',
        onPressed: () => _rate(line, liked),
        icon: Icon(
          liked
              ? (chosen ? Icons.thumb_up : Icons.thumb_up_outlined)
              : (chosen ? Icons.thumb_down : Icons.thumb_down_outlined),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [thumb(true), thumb(false)],
    );
  }

  /// Teaches Neura's offline replies this person's taste. Stored encrypted
  /// on this device; shapes only the on-device model's prompt.
  Future<void> _rate(_ChatLine line, bool liked) async {
    final index = _lines.indexOf(line);
    var prompt = '';
    for (var i = index - 1; i >= 0; i--) {
      if (_lines[i].isUser) {
        prompt = _lines[i].text;
        break;
      }
    }
    setState(() => line.rating = liked);
    try {
      await NeuraStyleMemory.instance.rate(
        prompt: prompt,
        reply: line.text,
        liked: liked,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => line.rating = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Your rating could not be saved on this device.'),
      ));
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 3),
      content: Text(liked
          ? "Noted. I'll lean toward replies like this."
          : "Noted. I'll steer away from replies like this."),
    ));
  }

  Future<void> _forgetStyle() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Forget what I've learned?"),
        content: const Text(
          'This clears your thumbs up and down and the replies you liked. '
          'They are stored only on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await NeuraStyleMemory.instance.forget();
    if (!mounted) return;
    setState(() {
      for (final line in _lines) {
        line.rating = null;
      }
    });
  }

  ScaffoldMessengerState? _reflectionBanner;

  Future<void> _fallbackToLocalReply(
    String text, {
    required String generationId,
    required bool persistMemory,
    bool imageAttached = false,
  }) async {
    NeuraLlmDiagnostics.instance.recordFallback();
    final offline = NeuraAICore.instance.respondDetailed(
      text,
      roomId: NeuraShell.of(context).room.id,
      imageAttached: imageAttached,
    );
    final guided = _understandFirst
        ? 'What matters most for me to understand before we look for a next step?'
        : switch (_careStyle) {
            CompanionSupportStyle.listen =>
              'I am listening. What would you like to say next?',
            CompanionSupportStyle.comfort =>
              'We can take this slowly. Would you prefer a quiet moment or to keep talking?',
            CompanionSupportStyle.plan =>
              'What is one small step that feels manageable? Rest can be that step.',
            CompanionSupportStyle.perspective =>
              'What do you know for sure, and what might have another explanation?',
            null => null,
          };
    final reply = guided != null &&
            offline.intent != 'urgent_safety' &&
            !imageAttached &&
            !CrisisTextScan.of(text).crisis
        ? '${ct('Guided support — no model')}: ${ct(guided)}'
        : offline.text;
    unawaited(
      AppLog.instance.info('chat_offline_reply', <String, Object?>{
        'intent': offline.intent,
        'suggested_step_count': offline.suggestedSteps.length,
        'room': NeuraShell.of(context).room.id,
      }),
    );
    if (!mounted || _activeReplyId != generationId) return;

    final fallbackLine = _ChatLine.bot(
      reply,
      agentId: _activeAgent.id,
      utteranceId: generationId,
      contextReceipt: NeuraContextReceipt(
        route: NeuraReplyRoute.onDevice,
        roomId: NeuraShell.of(context).room.id,
        usedVisibleHistory: false,
        usedSelectedText: false,
        usedPermittedMemory: false,
        historyIncludedPrivateContext: false,
        usedImage: imageAttached,
        savedToLongTermMemory: persistMemory,
      ),
    )..agentCaption = _computeAgentCaption(_activeAgent.id);
    setState(() {
      _lines.add(fallbackLine);
      _activeBotLine = fallbackLine;
    });
    _scrollToEnd();
    if (_speechEnabled && _tts.replySpeechMode != NeuraReplySpeechMode.off) {
      await _speakTextReply(reply);
    }

    if (!mounted || _activeReplyId != generationId) return;
    setState(() {
      _busy = false;
      _activeReplyId = null;
      _activeBotLine = null;
    });
    if (_continuousMode) {
      unawaited(_startListeningTurn());
    }
  }

  Future<void> _setMemoryForNextReply(bool enabled) async {
    _memoryPermission?.revoke();
    _memoryPermission = null;
    setState(() {
      _includeMemory = false;
      _preparingMemory = enabled;
    });
    if (!enabled) return;
    try {
      final memory =
          widget.memoryService ?? await CompanionMemoryService.local();
      // Offline Ollama may use approved notes: they stay on this computer.
      if (!mounted ||
          _busy ||
          _localSelected ||
          SafeBoot.instance.safeMode.value ||
          !NeuraChatPolicy.forRoom(NeuraShell.of(context).room.id)
              .persistMemory) {
        return;
      }
      if (!identical(_memoryOwner, memory)) {
        _memoryOwner?.removeListener(_onPendingMemoryChanged);
        _memoryOwner = memory;
        memory.addListener(_onPendingMemoryChanged);
      }
      final permission = memory.authorize(
        CompanionMemoryUse.prompt,
        directUserGesture: true,
      );
      setState(() {
        _memoryPermission = permission;
        _includeMemory = true;
      });
    } catch (_) {
      _showVoiceNotice(
        'Saved notes are unavailable. No memory access was granted.',
      );
    } finally {
      if (mounted) setState(() => _preparingMemory = false);
    }
  }

  void _onPendingMemoryChanged() {
    if (!mounted || _memoryPermission == null) return;
    try {
      _memoryPermission!.requireCurrent();
    } catch (_) {
      setState(() {
        _memoryPermission = null;
        _includeMemory = false;
      });
    }
  }

  Future<bool> _handleToolCommand(NeuraToolCommand command) async {
    if (!mounted ||
        _activeReplyId == null ||
        SafeBoot.instance.safeMode.value) {
      return false;
    }
    final currentPolicy = NeuraChatPolicy.forRoom(
      NeuraShell.of(context).room.id,
    );
    if (!currentPolicy.allowsTool(command.name)) return false;
    switch (command.name) {
      case NeuraChatPolicy.getMoodHistory:
        final approved = await _confirmToolAction(
          title: 'Share mood scores once?',
          message: _localOllama
              ? 'Neura wants to read recent mood dates and 0–10 scores for '
                  'this reply. They stay on this computer, and your mood '
                  'notes will not be shared.'
              : 'Neura wants to send recent mood dates and 0–10 scores to '
                  'the configured AI provider for this reply. Your mood notes '
                  'will not be shared.',
          approveLabel: 'Share once',
        );
        if (approved) {
          _privateContextUsed = true;
        }
        return approved;
      case NeuraChatPolicy.logMoodEntry:
        final mood = (command.arguments['mood0to10'] as num?)
            ?.round()
            .clamp(0, 10)
            .toInt();
        if (mood == null) return false;
        final note = command.arguments['note']?.toString() ?? '';
        final approved = await _confirmToolAction(
          title: 'Save this mood check-in?',
          message: note.trim().isEmpty
              ? 'Save mood $mood/10 to your encrypted local history?'
              : 'Save mood $mood/10 with the note “$note” to your encrypted '
                  'local history?',
          approveLabel: 'Save locally',
        );
        if (!approved) return false;
        _privateContextUsed = true;
        await MoodStore.instance.add(
          MoodEntry(timestamp: DateTime.now(), mood0to10: mood, note: note),
        );
        return true;
      case NeuraChatPolicy.dispatchIntent:
        // Neura moves on her own once this reply has finished.
        final roomId = command.arguments['room']?.toString() ?? '';
        final owner = _activeReplyId;
        if (owner == null || !mounted) return false;
        // One action per reply: a move, a screen and a planner save never
        // stack.
        if (_screenOpener.pending != null) return false;
        if (_plannerKeeper.pending != null) return false;
        return _roomMover.request(roomId, owner: owner);
      case NeuraChatPolicy.openScreen:
        // Neura opens the screen on her own once this reply has finished.
        final screenId = command.arguments['screen']?.toString() ?? '';
        final owner = _activeReplyId;
        if (owner == null || !mounted) return false;
        if (_roomMover.pending != null) return false;
        if (_plannerKeeper.pending != null) return false;
        if (neuraScreenTarget(screenId) == null) return false;
        return _screenOpener.request(screenId, owner: owner);
      case NeuraChatPolicy.startActivity:
        // Her draft fills the screen's fields once this reply has finished;
        // the person saves it, or not, on that screen.
        final draft = NeuraActivityDraft.parse(command.arguments);
        final owner = _activeReplyId;
        if (draft == null || owner == null || !mounted) return false;
        if (_roomMover.pending != null) return false;
        if (_plannerKeeper.pending != null) return false;
        if (neuraActivityTarget(draft) == null) return false;
        return _screenOpener.requestActivity(draft, owner: owner);
      case NeuraChatPolicy.keepPlanner:
        // Saved once this reply has finished, with an Undo. The person asked
        // for it, so there is no confirm step.
        final request = NeuraPlannerRequest.fromArguments(command.arguments);
        final owner = _activeReplyId;
        if (request == null || owner == null || !mounted) return false;
        if (_roomMover.pending != null) return false;
        if (_screenOpener.pending != null) return false;
        return _plannerKeeper.request(request, owner: owner);
      case NeuraChatPolicy.lookUp:
        final lookUp = NeuraLookUp.parse(command.arguments).lookUp;
        if (lookUp == null) return false;
        final approved = await _confirmToolAction(
          title: 'Share your ${lookUp.source.label} once?',
          message: _localOllama
              ? 'Neura wants to read ${lookUp.shareSummary} for this reply. '
                  'It stays on this computer.'
              : 'Neura wants to send ${lookUp.shareSummary} to the '
                  'configured AI provider for this reply.',
          approveLabel: 'Share once',
        );
        if (approved) _privateContextUsed = true;
        return approved;
      case NeuraChatPolicy.confirmAction:
        final action = NeuraConfirmedAction.parse(command.arguments).action;
        if (action == null || _activeReplyId == null || !mounted) {
          return false;
        }
        final prompt = action.prompt;
        final approved = await _confirmToolAction(
          title: prompt.title,
          message: prompt.message,
          approveLabel: prompt.approve,
        );
        if (!approved) return false;
        await _saveConfirmedAction(action);
        return true;
      case NeuraChatPolicy.setTone:
        final tone = command.arguments['tone']?.toString() ?? '';
        if (!NeuraChatPolicy.knownTones.contains(tone)) return false;
        final approved = await _confirmToolAction(
          title: 'Change Neura’s tone?',
          message: 'Use the “$tone” presentation tone for this interaction?',
          approveLabel: 'Change tone',
        );
        if (!approved) return false;
        final applied = NeuraToneRuntime.instance.setTone(tone);
        await AppLog.instance.info('set_tone', {
          'tone': tone,
          'applied': applied,
        });
        return applied;
      default:
        return false;
    }
  }

  /// Saves what the person just confirmed, with an Undo.
  Future<void> _saveConfirmedAction(NeuraConfirmedAction action) async {
    final messenger = ScaffoldMessenger.of(context);
    final String said;
    final Future<void> Function() undo;
    switch (action.kind) {
      case NeuraConfirmedKind.addQuest:
        final quest = await QuestStore.instance
            .addQuest(title: action.title, details: action.details);
        said = 'Added “${quest.title}” to your quests.';
        undo = () => QuestStore.instance.deleteQuest(quest.id);
      case NeuraConfirmedKind.logKindAct:
        final act = KindnessAct(
          timestamp: DateTime.now(),
          category: action.category,
          note: action.note,
        );
        await GoodwillController.instance.addAct(act);
        said = 'Logged your kind act in Pay It Forward.';
        undo = () => GoodwillController.instance.deleteAct(act);
    }
    await AppLog.instance.info('confirm_action', {'action': action.kind.id});
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(said),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(undo().catchError(
              (Object e, StackTrace s) =>
                  AppLog.instance.caught('confirm_action_undo_failed', e, s))),
        ),
      ));
  }

  Future<bool> _confirmToolAction({
    required String title,
    required String message,
    required String approveLabel,
  }) async {
    if (!mounted) return false;
    final generation = _activeReplyId;
    final room = NeuraShell.of(context).room.id;
    final approved = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(approveLabel),
              ),
            ],
          ),
        ) ??
        false;
    return approved &&
        mounted &&
        generation != null &&
        _activeReplyId == generation &&
        !SafeBoot.instance.safeMode.value &&
        NeuraShell.of(context).room.id == room;
  }

  void _toggleSpeech() {
    if (_chatVoiceBlocked) return;
    if (_tts.replySpeechMode == NeuraReplySpeechMode.off) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enable automatic reply speech in Voice settings.'),
        ),
      );
      return;
    }

    setState(() => _setSpeechEnabled(!_speechEnabled));
    if (!_speechEnabled) unawaited(_stopReplySpeech());
  }

  Future<void> _stopNativeReply() async {
    try {
      await _tts.stop();
    } catch (_) {
      // The service publishes stop failures before completing this future.
      if (!_tts.stopUnconfirmed.value) rethrow;
    }
  }

  Future<void> _speakTextReply(String text) async {
    try {
      await _tts.speak(text);
    } catch (_) {
      // Text is complete. A playback failure cannot invalidate it or cause
      // the generation error path to replace it with a connection notice.
      if (mounted && !_disposed && !_tts.stopUnconfirmed.value) {
        _showVoiceNotice(
            'Voice playback failed. The written reply is still available.');
      }
    }
  }

  void _disarmChatVoice() {
    final capturing =
        _startingListening || _listening || _voiceInput.isListening;
    ++_voiceSession;
    _continuousMode = false;
    _clearPatience();
    _notes.pause();
    _listening = false;
    if (capturing) unawaited(_voiceInput.stopRecording().catchError((_) => ''));
  }

  void _speechStopFailed() {
    if (!mounted || _disposed) return;
    _replySpeech?.cancel();
    setState(_disarmChatVoice);
  }

  Future<void> _stopReplySpeech() async {
    if (_chatVoiceBlocked) return;
    _replySpeech?.cancel();
    setState(() {
      _mutePending = true;
      _disarmChatVoice();
    });
    try {
      await _stopNativeReply();
    } finally {
      if (mounted) setState(() => _mutePending = false);
    }
  }

  void _showAiDiagnostics() {
    final snapshot = _ai.diagnosticsSnapshot;
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'AI diagnostics',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text('Healthy: ${snapshot['healthy']}'),
              Text('Attempts: ${snapshot['attempts']}'),
              Text('Successes: ${snapshot['successes']}'),
              Text('Failures: ${snapshot['failures']}'),
              Text('Retries: ${snapshot['retries']}'),
              Text('Interruptions: ${snapshot['cancellations']}'),
              Text('Dropped tools: ${snapshot['tool_drops']}'),
              Text('Local fallbacks: ${snapshot['fallbacks']}'),
              Text('Provider fallbacks: ${snapshot['provider_fallbacks']}'),
              Text(
                'Older context turns omitted: '
                '${snapshot['context_messages_omitted']}',
              ),
              if (snapshot['last_first_token_ms'] != null)
                Text('Last first token: ${snapshot['last_first_token_ms']} ms'),
              if (snapshot['last_completion_ms'] != null)
                Text('Last completion: ${snapshot['last_completion_ms']} ms'),
              if (snapshot['last_error'] != null) ...[
                const SizedBox(height: 8),
                Text('Last error: ${snapshot['last_error']}'),
              ],
              const SizedBox(height: 8),
              Text(snapshot['remedy']?.toString() ?? ''),
            ],
          ),
        ),
      ),
    );
  }

  /// Whether the microphone button is live. The keyboard shortcut uses the
  /// same rule: never in Safe Mode or an offline local session.
  bool get _talkAvailable =>
      !_localSelected && !_micBlocked && !SafeBoot.instance.safeMode.value;

  @override
  Widget build(BuildContext context) => _buildChat(context);
}
