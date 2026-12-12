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
import '../../neura_shell/neura_shell.dart';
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
import '../../planning/neura_daily_plan_screen.dart';
import '../../services/neura_reply_batch.dart';
import '../../services/neura_speech_input.dart';
import '../../services/neura_local_speech_input.dart';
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
import 'neura_voice_destinations.dart';

/// Shown in Neura's bubble while an on-device (Ollama) reply is being
/// generated. Those replies are not streamed and can take a minute or more.
const String kOfflineThinkingText =
    'Thinking on this device… offline replies can take a minute or two.';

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

  /// Opt-in saved chats on this device.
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

  // Patient listening: each recognized phrase is collected here, and the turn
  // ends only after a pause that fits what was said (longer when the words
  // trail off mid-thought). Text only; cleared with every new turn.
  String _heard = '';
  Timer? _patienceTimer;
  bool _waitingForMore = false;

  void _clearPatience() {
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
    if (widget.initialDraft != null) _controller.text = widget.initialDraft!;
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
        ? '${SupportResources.forLocale(WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag())}'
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
      _clearThread();
      _memoryPermission?.revoke();
      _memoryPermission = null;
      _includeMemory = false;
      unawaited(_endConversation().catchError((_) {}));
    }
  }

  Future<void> _initAgent() async {
    await AgentSelectionService.instance.load();
    if (!mounted) return;
    final room = NeuraShell.of(context).room;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(room);
    });
  }

  String? _warmedPrompt;
  DateTime? _warmedAt;

  /// Loads the on-device model and pre-reads this room's offline prompt as
  /// soon as the user starts typing or speaking, so the work overlaps with
  /// composing the message. Opening chat alone stays silent. Only for the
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
    unawaited(_ai.warmOffline(
      agentId: _activeAgent.id,
      roomId: room,
      conversationMode: _conversationMode,
    ));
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
    _replyUpdates?.dispose();
    _replySpeech?.cancel();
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

  Future<void> _toggleListening() async {
    if (_localSelected) return;
    if (_notes.active.value) {
      await _finishNoteTaking();
      return;
    }
    if (_startupGreeting) {
      await _endConversation();
      return;
    }
    if (_startingListening) {
      await _endConversation();
      return;
    }
    if (_listening) {
      await _stopListeningAndSend();
      return;
    }

    if (SafeBoot.instance.safeMode.value) return;
    _continuousMode = true;
    await _startListeningTurn();
  }

  Future<void> _stopListeningAndSend() async {
    if (_turnEnding || !_continuousMode) return;
    final session = _voiceSession;
    _turnEnding = true;
    _patienceTimer?.cancel();
    _patienceTimer = null;
    try {
      final last = await _voiceInput.stopRecording();
      final router = _voiceInput;
      if (router is NeuraVoiceInputRouter &&
          (router.lastFailure == 'capture_unconfirmed' ||
              router.lastFailure == 'decode_failed')) {
        await _endConversation();
        return;
      }
      // Route literal commands and note intent before any dictionary correction.
      final text = _heard.isNotEmpty ? _heard : last;
      _clearPatience();
      if (!_voiceSessionActive(session)) return;
      final command = NeuraVoiceCommand.match(text);
      if (command != null) {
        await _handleVoiceCommand(command.command, language: command.language);
        return;
      }
      // "Neura, take a note ..." in any of her languages. Crisis language is
      // never filed away: it goes through the normal reply instead.
      final note =
          CrisisTextScan.of(text).crisis ? null : NeuraNoteCommand.parse(text);
      if (note != null) {
        setState(() {
          _listening = false;
          _controller.clear();
        });
        // Not awaited: this turn ends first, so listening can resume after
        // the note is saved (or note-taking starts) without being refused.
        unawaited(_handleNoteCommand(note));
        return;
      }
      final suggested = NeuraSpokenLexiconStore.instance.apply(text);
      if (text != suggested && !CrisisTextScan.of(text).distress) {
        final thread = _threadEpoch;
        await _endConversation();
        if (!mounted ||
            !_foreground ||
            !_routeVisible ||
            thread != _threadEpoch ||
            session + 1 != _voiceSession ||
            SafeBoot.instance.safeMode.value ||
            CompanionPrivacy.active.value) {
          return;
        }
        final actionable = NeuraVoiceCommand.match(suggested) != null ||
            NeuraNoteCommand.parse(suggested, typed: true) != null;
        setState(() {
          _controller.text = actionable ? text : suggested;
          _controller.selection =
              TextSelection.collapsed(offset: _controller.text.length);
          _heardText = text;
        });
        _showVoiceNotice('Heard “$text”. Review the words, then tap Send.');
        return;
      }
      _heardLanguageCode = _reportedLanguage();
      setState(() {
        _listening = false;
        _controller.text = text;
        _heardText = text;
        _controller.selection = TextSelection.collapsed(
          offset: _controller.text.length,
        );
      });
      if (text.trim().isEmpty) {
        await _endConversation();
        return;
      }
      unawaited(_send());
    } finally {
      _turnEnding = false;
    }
  }

  bool _voiceSessionActive(int session) =>
      mounted &&
      _foreground &&
      _continuousMode &&
      session == _voiceSession &&
      !_micBlocked &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      (!widget.startWithVoice ||
          (NeuraStartupVoicePrefs.instance.enabled.value &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed)) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _startListeningTurn() async {
    if (_micBlocked) {
      _continuousMode = false;
      return;
    }
    if (_startingListening ||
        _listening ||
        !_continuousMode ||
        !mounted ||
        !_foreground ||
        SafeBoot.instance.safeMode.value) {
      return;
    }
    final session = ++_voiceSession;
    _startingListening = true;
    _warmOffline();
    try {
      await WakeWordListenerService.instance
          .stop()
          .timeout(const Duration(seconds: 3));
      await AmbientListeningService.instance
          .stop()
          .timeout(const Duration(seconds: 3));
      if (!_voiceSessionActive(session)) return;
      if (widget.startWithVoice ||
          (_speechEnabled &&
              _tts.replySpeechMode != NeuraReplySpeechMode.off)) {
        await _tts.prepareLocalStartupVoice();
        if (!_voiceSessionActive(session)) return;
      }
      await _voiceSub?.cancel();
      await _finalPhraseSub?.cancel();
      if (!_voiceSessionActive(session)) return;
      _clearPatience();
      _voiceSub = _voiceInput.transcriptStream.listen((partial) {
        if (!_voiceSessionActive(session) || _turnEnding) return;
        // More speech arrived: whatever pause was running is over.
        _patienceTimer?.cancel();
        _patienceTimer = null;
        setState(() {
          _controller.text = _withHeard(partial);
          _controller.selection = TextSelection.collapsed(
            offset: _controller.text.length,
          );
        });
      });
      _finalPhraseSub = _voiceInput.finalPhraseStream.listen(
        (phrase) => _onPhraseHeard(phrase, session),
      );

      final dictionary = NeuraSpokenLexiconStore.instance;
      if (dictionary.canLearn) {
        try {
          await dictionary.load();
        } on Exception {/* Raw dictation remains available. */} on StateError {
          /* A revoked dictionary cannot authorize capture. */
        }
      }
      if (!_voiceSessionActive(session)) return;
      final ok = await _voiceInput.startRecording();
      if (!ok) {
        if (_voiceSessionActive(session)) {
          setState(() => _continuousMode = false);
          _showVoiceNotice('Voice input is unavailable on this device.');
        }
        final input = _voiceInput;
        await AppLog.instance.info('voice_input_unavailable', {
          if (input is NeuraLocalSpeechInput)
            'reason': input.lastFailure ?? 'unknown',
          if (input is NeuraVoiceInputRouter) ...{
            'reason': input.lastFailure ?? 'unknown',
            'engine': input.activeEngine,
          },
        });
        return;
      }
      final router = _voiceInput;
      if (router is NeuraVoiceInputRouter) {
        unawaited(AppLog.instance.info('voice_input_started', {
          'engine': router.activeEngine,
        }));
      }
      if (!_voiceSessionActive(session) || _turnEnding) {
        await _voiceInput.stopRecording();
        return;
      }
      setState(() => _listening = true);
    } catch (_) {
      if (_voiceSessionActive(session)) {
        await _endConversation();
        _showVoiceNotice(
            'Local voice input is unavailable. You can still type.');
      }
    } finally {
      _startingListening = false;
    }
  }

  Future<void> _endConversation({
    bool revokePendingMemory = true,
    bool stopNativeSpeech = false,
  }) async {
    // Leaving the conversation pauses note-taking; the words stay on screen
    // until the person saves or discards them.
    if (_notes.active.value) _notes.pause();
    if (revokePendingMemory) {
      _memoryPermission?.revoke();
      _memoryPermission = null;
      _includeMemory = false;
    }
    if (_localSelected) {
      _voiceSession++;
      if (stopNativeSpeech) {
        _replySpeech?.cancel();
        final speechStop = _stopNativeReply();
        await Future.wait<void>([_localSession.stop(), speechStop]);
      } else {
        await _localSession.stop();
      }
      return;
    }
    final hadVoice = _continuousMode || _listening || _startingListening;
    _voiceSession++;
    _continuousMode = false;
    _clearPatience();
    if (mounted) {
      setState(() {
        _listening = false;
        if (hadVoice) _controller.clear();
      });
    }
    // Revoke the model/reply identity before either native shutdown can wait.
    // A late model delta or start acknowledgement cannot survive this turn.
    final speechStop = _interruptActiveReply(
      flush: _foreground && _routeVisible && !SafeBoot.instance.safeMode.value,
    );
    await Future.wait<void>([
      _voiceInput.stopRecording().then<void>((_) {}),
      speechStop,
    ]);
  }

  void _onShellChanged() {
    final shell = _observedShell;
    if (shell != null) _roomMover.observe(shell.room);
  }

  Future<void> _settleRoomMove(String generationId) async {
    NeuraSelfMove? settled;
    try {
      settled = await _roomMover.settle(generationId);
    } catch (error, stack) {
      // A failed move must not fail the reply that already finished.
      await AppLog.instance.caught('dispatch_intent_failed', error, stack);
      return;
    }
    final move = settled;
    if (move == null || !mounted) return;
    if (NeuraShell.of(context).room.id != move.to.id) return;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(move.to);
    });
    await AppLog.instance.info('dispatch_intent', {
      'room': move.to.id,
      'from': move.from.id,
      'self_directed': true,
      'setup_failed': move.error != null,
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Neura moved to ${move.to.title}.'),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => unawaited(_undoRoomMove(move)),
          ),
        ),
      );
  }

  Future<void> _undoRoomMove(NeuraSelfMove move) async {
    if (!mounted) return;
    final bool undone;
    try {
      undone = await _roomMover.undo(move);
    } catch (error, stack) {
      await AppLog.instance.caught(
        'dispatch_intent_undo_failed',
        error,
        stack,
      );
      return;
    }
    if (!undone || !mounted) return;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(move.from);
    });
    await AppLog.instance.info('dispatch_intent_undone', {
      'room': move.from.id,
      'from': move.to.id,
    });
  }

  /// Offers to remember a word the person corrected in a transcript. Nothing
  /// is stored unless they tap Remember; the entry stays on this device.
  Future<void> _repairLastSpoken() async {
    final text = _lastSpokenForRepair;
    if (text == null ||
        CompanionPrivacy.active.value ||
        !_foreground ||
        !_routeVisible ||
        SafeBoot.instance.safeMode.value) {
      _showVoiceNotice('There is no recent spoken sentence to correct.');
      return;
    }
    await _endConversation();
    if (!mounted ||
        !_foreground ||
        !_routeVisible ||
        CompanionPrivacy.active.value ||
        SafeBoot.instance.safeMode.value) {
      return;
    }
    setState(() {
      final lastUser =
          _lines.lastIndexWhere((line) => line.isUser && line.text == text);
      if (lastUser >= 1) _lines.removeRange(lastUser, _lines.length);
      _heardText = text;
      _controller.text = text;
      _controller.selection = TextSelection.collapsed(offset: text.length);
    });
    _showVoiceNotice(
        'Edit the sentence, then send when it says what you meant. No action will be repeated.');
  }

  void _offerSpokenCorrection(NeuraSpokenCorrection correction) {
    if (!mounted ||
        SafeBoot.instance.safeMode.value ||
        !NeuraSpokenLexiconStore.instance.canLearn) {
      return;
    }
    final epoch = LocalProfileService.instance.epoch;
    final thread = _threadEpoch;
    final voice = _voiceSession;
    final store = NeuraSpokenLexiconStore.instance;
    final revision = store.revision.value;
    final expires = DateTime.now().add(const Duration(seconds: 8));
    bool allowed() =>
        mounted &&
        _foreground &&
        _routeVisible &&
        store.canLearn &&
        voice == _voiceSession &&
        thread == _threadEpoch &&
        epoch == LocalProfileService.instance.epoch &&
        revision == store.revision.value &&
        DateTime.now().isBefore(expires);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Remember that "${correction.heard}" means "${correction.meant}" '
            'when you speak?',
          ),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Remember',
            onPressed: () async {
              if (!allowed()) return;
              try {
                await store.remember(correction, stillAllowed: allowed);
              } catch (_) {
                if (mounted && _foreground) {
                  _showVoiceNotice('The correction could not be saved.');
                }
              }
            },
          ),
        ),
      );
  }

  void _showVoiceNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
        ),
      );
  }

  Future<void> _handleVoiceCommand(NeuraVoiceCommand command,
      {NeuraLanguage? language}) {
    if (command != NeuraVoiceCommand.muteReplies) {
      return _applyVoiceCommand(command, language: language);
    }
    final pending = _pendingSpokenMute;
    if (pending != null) return pending;
    if (!mounted || _chatVoiceBlocked) return Future<void>.value();
    // Publish the shared future before the first handler can invalidate ASR.
    final completion = Completer<void>();
    _pendingSpokenMute = completion.future;
    unawaited(_applyVoiceCommand(command, language: language).then<void>(
      (_) {
        _pendingSpokenMute = null;
        completion.complete();
      },
      onError: (Object error, StackTrace stack) {
        _pendingSpokenMute = null;
        completion.completeError(error, stack);
      },
    ));
    return completion.future;
  }

  Future<void> _applyVoiceCommand(NeuraVoiceCommand command,
      {NeuraLanguage? language}) async {
    // Stop capture and invalidate late native callbacks before acting. A
    // command is never appended to model history or persistent memory.
    final session = _voiceSession;
    final muting = command == NeuraVoiceCommand.muteReplies;
    if (_chatVoiceBlocked) return;
    if (muting) {
      setState(() {
        _setSpeechEnabled(false);
        _mutePending = true;
      });
    }
    try {
      await _endConversation(
        revokePendingMemory: false,
        stopNativeSpeech: muting,
      );
    } finally {
      if (muting && mounted) setState(() => _mutePending = false);
    }
    if (!mounted ||
        _chatVoiceBlocked ||
        !_foreground ||
        !_routeVisible ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        _voiceSession != session + 1 ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }

    final mode = switch (command) {
      NeuraVoiceCommand.quietMode => NeuraConversationMode.quiet,
      NeuraVoiceCommand.balancedMode => NeuraConversationMode.balanced,
      NeuraVoiceCommand.companionMode => NeuraConversationMode.companion,
      NeuraVoiceCommand.coachMode => NeuraConversationMode.coach,
      _ => null,
    };
    if (mode != null) {
      setState(() => _conversationMode = mode);
      _showVoiceNotice('${mode.label} conversation mode selected.');
      return;
    }

    final destination = neuraVoiceDestination(command);
    if (destination != null) {
      await _openVoiceDestination(destination.name, destination.builder);
      return;
    }

    switch (command) {
      case NeuraVoiceCommand.help:
        await _showVoiceCommands(language: language);
        return;
      case NeuraVoiceCommand.stopListening:
        _showVoiceNotice('Chat listening stopped.');
        return;
      case NeuraVoiceCommand.stopSpeaking:
        _showVoiceNotice('Reply stopped. Tap the mic when you want to talk.');
        return;
      case NeuraVoiceCommand.muteReplies:
        _showVoiceNotice('Replies are muted in this chat.');
        return;
      case NeuraVoiceCommand.unmuteReplies:
        if (_tts.replySpeechMode == NeuraReplySpeechMode.off) {
          _showVoiceNotice('Enable reply speech in Voice settings first.');
          return;
        }
        setState(() => _setSpeechEnabled(true));
        _showVoiceNotice('Replies are unmuted in this chat.');
        return;
      case NeuraVoiceCommand.chooseCompanion:
        await _openAgentPicker();
        return;
      case NeuraVoiceCommand.scrollUp:
      case NeuraVoiceCommand.scrollDown:
      case NeuraVoiceCommand.scrollToTop:
      case NeuraVoiceCommand.scrollToBottom:
        await _scrollVoiceChat(command);
        return;
      case NeuraVoiceCommand.removeSelectedContext:
        final hadContext = _selectedContext != null;
        setState(() => _selectedContext = null);
        _showVoiceNotice(
          hadContext
              ? 'Selected text removed from the next reply. The file is unchanged.'
              : 'No text file is selected for the next reply.',
        );
        return;
      case NeuraVoiceCommand.excludeMemories:
        _memoryPermission?.revoke();
        _memoryPermission = null;
        setState(() => _includeMemory = false);
        _showVoiceNotice(
          'Memories excluded from the next reply. Existing chat messages remain.',
        );
        return;
      case NeuraVoiceCommand.whereAmI:
        _showVoiceNotice('You are in ${NeuraShell.of(context).room.title}.');
        return;
      case NeuraVoiceCommand.openPenthouse:
        await _openVoiceRoom(NeuraRoom.penthouse);
        return;
      case NeuraVoiceCommand.openReflectionBay:
        await _openVoiceRoom(NeuraRoom.reflectionBay);
        return;
      case NeuraVoiceCommand.openJoyLounge:
        await _openVoiceRoom(NeuraRoom.joyLounge);
        return;
      case NeuraVoiceCommand.openMoodDen:
        await _openVoiceRoom(NeuraRoom.moodDen);
        return;
      case NeuraVoiceCommand.openDreamAtrium:
        await _openVoiceRoom(NeuraRoom.dreamAtrium);
        return;
      case NeuraVoiceCommand.openLegacyVault:
        await _openVoiceRoom(NeuraRoom.legacyVault);
        return;
      case NeuraVoiceCommand.openJournal:
      case NeuraVoiceCommand.openMood:
      case NeuraVoiceCommand.openMoodHistory:
      case NeuraVoiceCommand.openWeeklyReview:
      case NeuraVoiceCommand.openDreamJournal:
      case NeuraVoiceCommand.openFocus:
      case NeuraVoiceCommand.openQuests:
      case NeuraVoiceCommand.openTimeline:
      case NeuraVoiceCommand.openNotes:
      case NeuraVoiceCommand.openSettings:
      case NeuraVoiceCommand.openVoiceSettings:
      case NeuraVoiceCommand.openAccessibility:
      case NeuraVoiceCommand.openThemes:
      case NeuraVoiceCommand.openPrivacy:
      case NeuraVoiceCommand.openNotifications:
      case NeuraVoiceCommand.openHelp:
      case NeuraVoiceCommand.guidedSupport:
      case NeuraVoiceCommand.quietMode:
      case NeuraVoiceCommand.balancedMode:
      case NeuraVoiceCommand.companionMode:
      case NeuraVoiceCommand.coachMode:
        return;
    }
  }

  Future<void> _openVoiceRoom(NeuraRoom room) async {
    if (!mounted || SafeBoot.instance.safeMode.value) return;
    final shell = NeuraShell.of(context);
    if (shell.room.id != room.id) await shell.setRoom(room);
    if (!mounted || SafeBoot.instance.safeMode.value) return;
    setState(() {
      _activeAgent = AgentSelectionService.instance.resolveAgent(room);
    });
    _showVoiceNotice('${room.title} opened.');
  }

  Future<void> _scrollVoiceChat(NeuraVoiceCommand command) async {
    if (!_scrollController.hasClients) return;
    final session = _voiceSession;
    final position = _scrollController.position;
    final page = position.viewportDimension * 0.8;
    final target = switch (command) {
      NeuraVoiceCommand.scrollUp => position.pixels - page,
      NeuraVoiceCommand.scrollDown => position.pixels + page,
      NeuraVoiceCommand.scrollToTop => position.minScrollExtent,
      NeuraVoiceCommand.scrollToBottom => position.maxScrollExtent,
      _ => position.pixels,
    };
    await _scrollController.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
    // Lazy chat rows can refine the scroll extent during the animation.
    // Correct against the laid-out bounds without applying a stale command.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        session != _voiceSession ||
        SafeBoot.instance.safeMode.value ||
        !_scrollController.hasClients) {
      return;
    }
    final current = _scrollController.position;
    final settled = switch (command) {
      NeuraVoiceCommand.scrollToTop => current.minScrollExtent,
      NeuraVoiceCommand.scrollToBottom => current.maxScrollExtent,
      _ => current.pixels.clamp(
          current.minScrollExtent,
          current.maxScrollExtent,
        ),
    };
    if ((current.pixels - settled).abs() > 0.1) {
      _scrollController.jumpTo(settled);
    }
  }

  Future<void> _openVoiceDestination(String name, WidgetBuilder builder) async {
    if (!mounted || SafeBoot.instance.safeMode.value) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: name),
        builder: builder,
      ),
    );
  }

  Future<void> _openGuidedSupport() async {
    final session = _voiceSession;
    try {
      await _endConversation();
      if (!mounted ||
          _voiceSession != session + 1 ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      // Manual access to fixed local activities remains available in Safe Mode.
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/care/guided-support'),
          builder: (_) => const GuidedSupportScreen(),
        ),
      );
    } catch (_) {
      _showVoiceNotice('Could not open support. Please try again.');
    }
  }

  Future<void> _showVoiceCommands({NeuraLanguage? language}) async {
    await _endConversation();
    if (!mounted) return;
    final initialLanguage = language ??
        NeuraLanguagePrefs.instance.listeningLanguage ??
        _conversationLanguage ??
        NeuraLanguage.fromCode(
            Localizations.localeOf(context).toLanguageTag()) ??
        NeuraLanguage.en;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => NeuraVoiceCommandsSheet(initialLanguage: initialLanguage),
    );
  }

  Future<void> _beginVoiceBargeIn() async {
    final session = _voiceSession;
    if (_busy) await _interruptActiveReply();
    if (!mounted || session != _voiceSession || _micBlocked) return;
    await _toggleListening();
  }

  /// Stops both the in-flight model stream and TTS. The partial/full bot line
  /// remains visible and is marked interrupted so correlation with its
  /// generation id is preserved instead of silently deleting output.
  Future<void> _interruptActiveReply({bool flush = true}) async {
    final interruptedId = _activeReplyId;
    final interruptedLine = _activeBotLine;
    final hadReplySpeech = _startupGreeting ||
        interruptedId != null ||
        interruptedLine != null ||
        _replySpeech != null;
    if (flush) _replyUpdates?.flush();
    _replyUpdates?.dispose();
    _replyUpdates = null;
    _replySpeech?.cancel();
    _ai.cancelActiveGeneration();
    if (mounted) {
      setState(() {
        if (interruptedLine != null) interruptedLine.interrupted = true;
        _activeReplyId = null;
        _activeBotLine = null;
        _busy = false;
        if (_localOllama) _trimOllamaVisibleHistory();
      });
    }
    if (hadReplySpeech) await _stopNativeReply();

    if (interruptedId != null) {
      await AppLog.instance.info('speak_interrupted', {
        'utterance_id': interruptedId,
        'seq': interruptedLine?.seq ?? 0,
      });
    }
  }

  /// Her body answers how the message feels before her words do. The read
  /// is on-device and only feeling labels/numbers reach the avatar.
  void _reactToFeeling(String text) {
    if (text.isEmpty) return;
    final read = const EmotionAnalysisService().read(text);
    final crisis = CrisisTextScan.of(text).crisis;
    // Her voice leans the same way for the reply (rate and pitch only).
    _tts.setReplyTone(NeuraVoiceTone.forFeeling(read, crisis: crisis));
    // Never a happy hop on a message that trips the crisis floor.
    if (read.primary == 'joy' && crisis) return;
    NeuraEmpathyMotion.respondTo(read);
    if (read.primary == 'joy' &&
        read.intensity >= 0.6 &&
        (read.secondary == null || read.secondary == 'joy')) {
      unawaited(_offerBrightSpot(text));
    }
  }

  /// A small gesture matching her own finished reply (hop when she shares
  /// good news, lean-in when she comforts). Same on-device read; nothing
  /// stored. Skipped entirely after a message that tripped the crisis floor.
  void _expressOwnReply(String reply, {required String userText}) {
    if (reply.trim().isEmpty || CrisisTextScan.of(userText).crisis) return;
    NeuraEmpathyMotion.expressOwnReply(reply);
  }

  void _scrollToEnd() {
    if (_scrollPending) return;
    _scrollPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollPending = false;
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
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

    // Saved chats shown from opt-in history are for the person only; they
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
    final speech = ReplySpeechQueue(
      speak: (text) => _tts.speak(text).timeout(
            const Duration(seconds: 45),
            onTimeout: () => _tts.stop(),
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
      await _settleRoomMove(generationId);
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

  /// Shows today's morning note (written once a day on this computer from
  /// yesterday's check-ins and journal) as a dismissible banner.
  Future<void> _offerMorningReflection() async {
    final reflection = NeuraMorningReflection.instance;
    String? note;
    try {
      note = await reflection.todayNote() ??
          await reflection.prepareIfDue(_ai.offlineNote);
    } catch (_) {
      return;
    }
    if (note == null || !mounted || SafeBoot.instance.safeMode.value) return;
    final messenger = ScaffoldMessenger.of(context);
    _reflectionBanner = messenger;
    messenger.showMaterialBanner(MaterialBanner(
      leading: const Icon(Icons.wb_twilight),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'A note about yesterday',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(note),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            messenger.hideCurrentMaterialBanner();
            unawaited(reflection.dismiss().catchError((_) {}));
          },
          child: const Text('Thank you'),
        ),
      ],
    ));
  }

  Future<void> _toggleMorningReflection() async {
    final reflection = NeuraMorningReflection.instance;
    final next = !reflection.enabled;
    await reflection.setEnabled(next);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(next
          ? "Morning notes are on. Each new day I'll write a short note about "
              'yesterday from your check-ins and journal, on this computer '
              'with Ollama.'
          : 'Morning notes are off, and the current note is deleted.'),
    ));
    if (next) unawaited(_offerMorningReflection());
  }

  /// Offers once a day to keep a clearly happy message as a bright spot,
  /// which can come back on a harder day and in the morning note.
  Future<void> _offerBrightSpot(String text) async {
    if (!_futureNotesAllowed || text.length > NeuraFutureNotes.maxNoteLength) {
      return;
    }
    final prefs = NeuraPrefsCache.prefsOrNull;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (prefs == null ||
        prefs.getString(NeuraFutureNotes.brightSpotOfferKey) == today) {
      return;
    }
    await prefs.setString(NeuraFutureNotes.brightSpotOfferKey, today);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 10),
      content: const Text(
        'That sounds like a bright spot. Keep it for a harder day?',
      ),
      action: SnackBarAction(
        label: 'Keep it',
        onPressed: () async {
          try {
            await NeuraFutureNotes.instance.add(
              text,
              kind: FutureNoteKind.brightSpot,
            );
            messenger.showSnackBar(const SnackBar(
              content: Text('Kept on this device.'),
            ));
          } catch (_) {
            messenger.showSnackBar(const SnackBar(
              content: Text('The bright spot could not be saved.'),
            ));
          }
        },
      ),
    ));
  }

  Future<void> _parkWorry(String worry) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_futureNotesAllowed) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Worry parking is not available here.'),
      ));
      return;
    }
    String message;
    try {
      final parking = NeuraWorryParking.instance;
      await parking.park(worry);
      final at = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay(hour: parking.hour, minute: 0),
      );
      message = "Parked. We'll look at it together at worry time ($at). "
          'Until then, you can set it down.';
      if (mounted) setState(_controller.clear);
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'The worry could not be parked on this device.';
    }
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
    if (_speechEnabled && _tts.replySpeechMode != NeuraReplySpeechMode.off) {
      await _tts.speak(message).catchError((_) {});
    }
    if (_continuousMode && mounted && !_busy) {
      unawaited(_startListeningTurn());
    }
  }

  /// At worry time, once a day, offers to look at the parked worries.
  Future<void> _offerWorryTime() async {
    if (!_futureNotesAllowed) return;
    int count;
    try {
      count = await NeuraWorryParking.instance.offerCount();
    } catch (_) {
      return;
    }
    if (count == 0 || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 15),
      content: Text(count == 1
          ? "It's worry time. You parked one worry."
          : "It's worry time. You parked $count worries."),
      action: SnackBarAction(
        label: 'Look now',
        onPressed: () =>
            unawaited(_openCompanionTool(const NeuraWorryTimeScreen())),
      ),
    ));
  }

  /// Companion tools in one place, so the chat menu stays short.
  Future<void> _showCompanionTools() async {
    final onThisDay = ValueNotifier<bool>(NeuraOnThisDay.instance.enabled);
    final chosen = await showModalBottomSheet<Widget>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        Widget tool(
                IconData icon, String title, String subtitle, Widget page) =>
            ListTile(
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle),
              onTap: () => Navigator.pop(sheet, page),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              tool(
                Icons.timer_outlined,
                'Focus together',
                'I keep you company while you do one thing.',
                const NeuraFocusTogetherScreen(),
              ),
              tool(
                Icons.local_parking,
                'Worry time',
                'Sort the worries you parked with "park it: ...".',
                const NeuraWorryTimeScreen(),
              ),
              tool(
                Icons.mark_email_read_outlined,
                'Before you send',
                'How might a message land? Get a calmer version.',
                NeuraBeforeSendScreen(
                  localOllama: _localOllama,
                  aiService: widget.aiService,
                ),
              ),
              tool(
                Icons.record_voice_over_outlined,
                'Rehearse a hard talk',
                'Practise with me playing the other person.',
                NeuraRehearsalScreen(
                  localOllama: _localOllama,
                  aiService: widget.aiService,
                ),
              ),
              tool(
                Icons.nights_stay_outlined,
                'Bedtime story',
                'A gentle story, read slowly, with a sleep timer.',
                NeuraBedtimeStoryScreen(
                  localOllama: _localOllama,
                  aiService: widget.aiService,
                  ttsService: widget.ttsService,
                ),
              ),
              tool(
                Icons.palette_outlined,
                'Mood gallery',
                'Each week of check-ins becomes a painting.',
                const NeuraMoodGalleryScreen(),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: onThisDay,
                builder: (context, value, _) => SwitchListTile(
                  secondary: const Icon(Icons.history_edu_outlined),
                  title: const Text('On this day'),
                  subtitle: const Text(
                    'Now and then, a good memory from a month or a year ago '
                    'today. Hard days are never brought back.',
                  ),
                  value: value,
                  onChanged: (next) async {
                    onThisDay.value = next;
                    await NeuraOnThisDay.instance.setEnabled(next);
                  },
                ),
              ),
            ]),
          ),
        );
      },
    );
    onThisDay.dispose();
    if (chosen != null && mounted) await _openCompanionTool(chosen);
  }

  /// Once a day, when turned on: a gentle memory from a month or year ago.
  Future<void> _offerOnThisDay() async {
    NeuraMemory? memory;
    try {
      memory = await NeuraOnThisDay.instance.offer();
    } catch (_) {
      return;
    }
    if (memory == null || !mounted || SafeBoot.instance.safeMode.value) {
      return;
    }
    final found = memory;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 15),
      content: Text('${found.when}: "${found.text}"'),
      action: SnackBarAction(label: 'Thanks', onPressed: () {}),
    ));
  }

  String? _reportedLanguage() {
    final input = _voiceInput;
    return input is NeuraSpeechLanguageSource
        ? (input as NeuraSpeechLanguageSource).heardLanguage
        : null;
  }

  void _onNotesChanged() {
    if (mounted) setState(() {});
  }

  void _onMissingVoice() {
    final language = _tts.missingVoice.value;
    if (language == null || !mounted) return;
    _showVoiceNotice(
      'No ${language.englishName} voice is installed for spoken replies. '
      'Replies still appear here. Add a ${language.englishName} voice in '
      'your system speech settings to hear them.',
    );
  }

  bool get _notesAllowed =>
      mounted &&
      _foreground &&
      _routeVisible &&
      NeuraQuickNotes.instance.available &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value;

  /// Says a short note-taking confirmation in the language it was asked in.
  Future<void> _sayNoteReply(String message, NeuraLanguage language) async {
    if (!_speechEnabled || _tts.replySpeechMode == NeuraReplySpeechMode.off) {
      return;
    }
    _tts.setReplyLanguage(language);
    try {
      await _tts.speak(message);
    } catch (_) {
      // The message is already on screen.
    } finally {
      _tts.setReplyLanguage(null);
    }
  }

  void _showNoteSaved(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
          action: SnackBarAction(label: 'View', onPressed: _openNotes),
        ),
      );
  }

  void _openNotes() {
    if (!mounted) return;
    unawaited(Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/memory/notes'),
        builder: (_) => const NeuraNotesScreen(),
      ),
    ));
  }

  Future<void> _handleNoteCommand(NeuraNoteCommand command) async {
    if (!_notesAllowed) {
      if (mounted) setState(_controller.clear);
      _showVoiceNotice('Notes are not available here.');
      return;
    }
    switch (command.action) {
      case NeuraNoteAction.add:
        await _addNote(command);
      case NeuraNoteAction.startTaking:
        await _startNoteTaking(command.language);
      case NeuraNoteAction.stopTaking:
        if (_notes.active.value || _notes.hasUnsaved) {
          await _finishNoteTaking();
        } else {
          if (mounted) setState(_controller.clear);
          _showVoiceNotice("I'm not taking notes right now.");
        }
    }
  }

  Future<void> _addNote(NeuraNoteCommand command) async {
    String message;
    var saved = false;
    try {
      await NeuraQuickNotes.instance.add(
        command.text,
        languages: [command.language],
      );
      message = NeuraNoteCommand.savedReply(command.language);
      saved = true;
      if (mounted) setState(_controller.clear);
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'The note could not be saved on this device.';
    }
    if (!mounted) return;
    if (saved) {
      _showNoteSaved(message);
    } else {
      _showVoiceNotice(message);
    }
    await _sayNoteReply(message, command.language);
    if (_continuousMode && mounted && !_busy) {
      unawaited(_startListeningTurn());
    }
  }

  /// Starts writing down what Neura hears, after the person confirms that
  /// everyone being written down knows. Foreground chat only; Safe Mode,
  /// leaving chat or the background pause it.
  Future<void> _startNoteTaking(NeuraLanguage language) async {
    if (_localSelected) {
      _showVoiceNotice('Conversation notes need the standard foreground chat.');
      return;
    }
    if (mounted) setState(_controller.clear);
    if (_notes.active.value) {
      _showVoiceNotice('Already taking notes.');
      return;
    }
    // A pending reply must not be heard and written down.
    final session = _voiceSession;
    await _endConversation(revokePendingMemory: false);
    if (!mounted || _voiceSession != session + 1) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Take notes?'),
        content: const Text(
          'Neura will write down what she hears in English, Spanish, '
          'Italian, German or French until you say “Neura, stop taking '
          'notes” or tap the mic. Make sure everyone nearby knows and agrees '
          'before you start. Only text is kept, on this device; no audio is '
          'saved, and she does not reply while taking notes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Everyone knows — start'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _voiceSession != session + 1 ||
        !_notesAllowed ||
        !_foreground ||
        !_routeVisible) {
      return;
    }
    if (_notes.hasUnsaved) {
      // Continue the paused notes rather than replacing them.
      _notes.start(_notes.language);
    } else {
      _notes.start(language);
    }
    final started = NeuraNoteCommand.startedReply(language);
    _showVoiceNotice(started);
    // Completion is awaited so she does not write down her own words.
    await _sayNoteReply(started, language);
    if (!mounted || !_notes.active.value) return;
    _continuousMode = true;
    await _startListeningTurn();
  }

  void _onNotePhrase(String phrase, int session) {
    final heard = phrase.trim();
    if (heard.isEmpty) return;
    final command = NeuraVoiceCommand.match(heard);
    if (command != null && command.command.isImmediateStop) {
      // General Stop/Mute only pauses notes. Saving needs the existing
      // explicit note-stop request or the on-screen Save control.
      unawaited(
          _handleVoiceCommand(command.command, language: command.language));
      return;
    }
    final stop =
        NeuraNoteCommand.parse(heard)?.action == NeuraNoteAction.stopTaking;
    if (stop) {
      unawaited(_finishNoteTaking());
      return;
    }
    final language = NeuraLanguage.fromCode(_reportedLanguage()) ??
        NeuraLanguageGuess.of(heard);
    final added = _notes.add(heard, language: language);
    if (mounted) setState(_controller.clear);
    if (!added && _voiceSessionActive(session)) {
      // Full: save what is there rather than dropping new words.
      unawaited(_finishNoteTaking());
    }
  }

  /// Stops listening and saves the notes taken so far.
  Future<void> _finishNoteTaking() async {
    _notes.pause();
    await _endConversation(revokePendingMemory: false);
    await _saveNotes();
  }

  Future<void> _saveNotes() async {
    final language = _notes.language;
    if (!_notesAllowed) {
      _showVoiceNotice('Notes are not available here.');
      return;
    }
    String message;
    var saved = false;
    try {
      final note = await _notes.save();
      saved = note != null;
      message = saved
          ? NeuraNoteCommand.stoppedReply(language)
          : 'Nothing was written down.';
    } catch (_) {
      message = 'The notes could not be saved on this device. They are '
          'still here; try Save again.';
    }
    if (!mounted) return;
    if (saved) {
      _showNoteSaved(message);
    } else {
      _showVoiceNotice(message);
    }
    if (saved) await _sayNoteReply(message, language);
  }

  /// Shown while notes are being taken, or paused with words not yet saved.
  Widget _noteTakingBar(BuildContext context) {
    final active = _notes.active.value;
    final count = _notes.phrases.value;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          children: [
            Icon(
              active ? Icons.edit_note : Icons.pause_circle_outline,
              color: scheme.onSecondaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                active
                    ? 'Taking notes · $count '
                        '${count == 1 ? 'phrase' : 'phrases'} · '
                        'everyone nearby should know'
                    : 'Notes paused · $count '
                        '${count == 1 ? 'phrase' : 'phrases'} not saved',
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ),
            if (!active)
              TextButton(
                onPressed: () => unawaited(_startNoteTaking(_notes.language)),
                child: const Text('Resume'),
              ),
            TextButton(
              onPressed: () => unawaited(
                active ? _finishNoteTaking() : _saveNotes(),
              ),
              child: Text(active ? 'Stop & save' : 'Save'),
            ),
            if (!active)
              TextButton(
                onPressed: () {
                  _notes.discard();
                  _showVoiceNotice('Notes discarded.');
                },
                child: const Text('Discard'),
              ),
          ],
        ),
      ),
    );
  }

  bool get _futureNotesAllowed =>
      !LocalProfileService.instance.enabled &&
      !SafeBoot.instance.safeMode.value;

  Future<void> _saveFutureNote(String note) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_futureNotesAllowed) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Notes to future you are not available here.'),
      ));
      return;
    }
    String message;
    try {
      await NeuraFutureNotes.instance.add(note);
      message = "Saved for a harder day. It stays on this device, and I'll "
          'offer it back when you need it.';
      if (mounted) setState(_controller.clear);
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'The note could not be saved on this device.';
    }
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
    if (_speechEnabled && _tts.replySpeechMode != NeuraReplySpeechMode.off) {
      await _tts.speak(message).catchError((_) {});
    }
    if (_continuousMode && mounted && !_busy) {
      unawaited(_startListeningTurn());
    }
  }

  /// After a reply to a hard moment, offers (never shows unasked) a note the
  /// user once left for a day like this. Skipped after crisis language, where
  /// the crisis support flow comes first.
  Future<void> _offerFutureNote(String userText) async {
    if (!_futureNotesAllowed || CrisisTextScan.of(userText).crisis) return;
    final read = const EmotionAnalysisService().read(userText);
    FutureNote? note;
    try {
      note = await NeuraFutureNotes.instance.offerFor(read);
    } catch (_) {
      return; // Unreadable notes are never a reason to interrupt a chat.
    }
    if (note == null || !mounted) return;
    final offered = note;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Text(
        offered.kind == FutureNoteKind.brightSpot
            ? 'You once kept a bright spot for a day like this.'
            : 'You once left yourself a note for a day like this.',
      ),
      action: SnackBarAction(
        label: 'Read it',
        onPressed: () => _showFutureNote(offered),
      ),
    ));
  }

  /// After a reply, offers to keep a small commitment the user just made
  /// ("I'll call my sister") as a promise. The reviewed wording is kept,
  /// only after explicit review and save approval.
  void _offerPromiseCatch(String userText, {String? reportedLanguageCode}) {
    if (!mounted ||
        !_foreground ||
        !_routeVisible ||
        LocalProfileService.instance.enabled ||
        SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        CrisisTextScan.of(userText).distress) {
      return;
    }
    final candidate = PromiseCatcher.candidateFrom(userText,
        reportedLanguageCode: reportedLanguageCode);
    if (candidate == null) return;
    final commitment = candidate.description;
    final copy = PromiseReviewCopy.forLanguage(candidate.language);
    final epoch = LocalProfileService.instance.epoch;
    final thread = _threadEpoch;
    final turn = _generationSerial;
    final expires = DateTime.now().add(const Duration(seconds: 10));
    var used = false;
    bool current() =>
        mounted &&
        _foreground &&
        _routeVisible &&
        !LocalProfileService.instance.enabled &&
        !SafeBoot.instance.safeMode.value &&
        !SafeBoot.instance.restartRequired.value &&
        epoch == LocalProfileService.instance.epoch &&
        thread == _threadEpoch &&
        turn == _generationSerial;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 10),
      content: Text('${copy.offer}\n“$commitment”'),
      action: SnackBarAction(
        label: copy.review,
        onPressed: () {
          if (used || !current() || !DateTime.now().isBefore(expires)) return;
          used = true;
          unawaited(_keepCaughtPromise(candidate, current));
        },
      ),
    ));
  }

  Future<void> _keepCaughtPromise(
      CaughtCommitment candidate, bool Function() current) async {
    if (!current()) return;
    final commitment = candidate.description;
    final copy = PromiseReviewCopy.forLanguage(candidate.language);
    final expires = DateTime.now().add(const Duration(minutes: 1));
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(copy.title),
        content: SingleChildScrollView(
          child: Text('“$commitment”\n\n${copy.body}'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(copy.decline)),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(copy.save)),
        ],
      ),
    );
    if (save != true || !current()) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!DateTime.now().isBefore(expires)) {
      messenger.showSnackBar(SnackBar(content: Text(copy.expired)));
      return;
    }
    String message;
    try {
      await PromiseService.instance.create(
        description: commitment,
        sourceLanguage: candidate.language,
        stillAllowed: () => current() && DateTime.now().isBefore(expires),
      );
      message = copy.saved;
    } catch (_) {
      message = copy.failure;
    }
    if (!current()) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showFutureNote(FutureNote note) async {
    final written =
        MaterialLocalizations.of(context).formatMediumDate(note.createdAt);
    final delete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(note.kind == FutureNoteKind.brightSpot
            ? 'A bright spot you kept'
            : 'From you, to you'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(note.text),
              const SizedBox(height: 12),
              Text(
                'Written $written',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete note'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Thank you'),
          ),
        ],
      ),
    );
    if (delete == true) {
      try {
        await NeuraFutureNotes.instance.delete(note.id);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('The note could not be deleted.'),
          ));
        }
      }
    }
  }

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
        return _roomMover.request(roomId, owner: owner);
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
      // A failed mute must not replace a valid text answer with a model error.
      if (!_tts.stopUnconfirmed.value) rethrow;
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

  /// Ctrl+Shift+Space (Cmd+Shift+Space on macOS) does what the microphone
  /// button does: start talking, finish and send, or interrupt and talk.
  /// It works only while this screen has keyboard focus. Key repeats from a
  /// held shortcut are ignored, so holding it cannot stop and send a
  /// recording that has just started.
  Widget _withTalkShortcut(Widget child) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space,
              control: true, shift: true, includeRepeats: false): _talkShortcut,
          const SingleActivator(LogicalKeyboardKey.space,
              meta: true, shift: true, includeRepeats: false): _talkShortcut,
        },
        child: Focus(autofocus: true, child: child),
      );

  void _talkShortcut() {
    if (_talkAvailable) _beginVoiceBargeIn();
  }

  @override
  Widget build(BuildContext context) {
    final visibleLines = _localSelected ? _localLines : _lines;
    final replySpeechAvailable =
        _tts.replySpeechMode != NeuraReplySpeechMode.off;
    final replySpeechActive = _speechEnabled && replySpeechAvailable;
    return _withTalkShortcut(Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: _localSelected ? null : _openAgentPicker,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _localSelected ? Icons.chat_bubble_outline : _activeAgent.icon,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                _localSelected ? 'Neura (offline)' : _activeAgent.displayName,
              ),
              const SizedBox(width: 4),
              if (!_localSelected) const Icon(Icons.expand_more, size: 20),
            ],
          ),
        ),
        actions: [
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            PopupMenuButton<bool>(
              tooltip: _localOllama
                  ? 'Offline Ollama'
                  : 'Approved cloud / basic local reply',
              icon: Icon(_localOllama ? Icons.computer : Icons.cloud_outlined),
              enabled: !_localSelected,
              onSelected: (local) async {
                await _interruptActiveReply();
                if (!mounted) return;
                setState(() {
                  _clearThread();
                  _localOllama = local;
                  _selectedContext = null;
                  _includeMemory = false;
                  if (local) {
                    _controller.clear();
                    _trimOllamaVisibleHistory();
                  }
                });
                _showVoiceNotice(
                  local
                      ? 'Offline Ollama selected. Text chat stays local; memory and actions are off.'
                      : 'Cloud replies require approval.',
                );
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('Offline Ollama')),
                PopupMenuItem(
                  value: false,
                  child: Text('Approved cloud / basic local reply'),
                ),
              ],
            ),
          if (_localOllama && _busy)
            IconButton(
              tooltip: 'Stop offline reply',
              onPressed: _interruptActiveReply,
              icon: const Icon(Icons.stop_circle_outlined),
            ),
          PopupMenuButton<NeuraConversationMode>(
            tooltip: 'Conversation mode: ${_conversationMode.label}',
            icon: const Icon(Icons.tune),
            enabled: !_localSelected,
            onSelected: (mode) => setState(() => _conversationMode = mode),
            itemBuilder: (_) => [
              for (final mode in NeuraConversationMode.values)
                PopupMenuItem(value: mode, child: Text(mode.label)),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: 'Chat options',
            icon: const Icon(Icons.more_vert),
            onSelected: (option) {
              if (option == 'care') {
                unawaited(_openCare());
              } else if (option == 'companion_upgrades') {
                unawaited(_openCompanionTool(const CompanionToolsScreen()));
              } else if (option == 'repair_spoken') {
                unawaited(_repairLastSpoken());
              } else if (option == 'save_bookmark') {
                final lastUser =
                    _lines.where((l) => l.isUser).lastOrNull?.text ?? '';
                unawaited(_openCompanionTool(CompanionToolsScreen(
                    tool: CompanionTool.bookmarks,
                    draftProgress: lastUser.length <= 1000 ? lastUser : '')));
              } else if (option == 'daily_plan') {
                unawaited(_openDailyPlan());
              } else if (option == 'day_companion') {
                unawaited(_openCompanionTool(const DayCompanionScreen()));
              } else if (option == 'offline_controls') {
                unawaited(_openOfflineControls());
              } else if (option == 'thread') {
                unawaited(_editThread());
              } else if (option == 'morning_reflection') {
                unawaited(_toggleMorningReflection());
              } else if (option == 'forget_style') {
                unawaited(_forgetStyle());
              } else if (option == 'tools') {
                unawaited(_showCompanionTools());
              } else if (option == 'teach_preferences') {
                unawaited(_openCompanionTool(const NeuraTeachScreen()));
              } else if (option == 'teach') {
                unawaited(_openCompanionTool(const MemoryScreen()));
              } else if (option == 'references') {
                unawaited(
                    _openCompanionTool(const NeuraReferenceShelfScreen()));
              } else if (option == 'offline') {
                unawaited(_startLocalChat());
              } else if (option == 'standard') {
                unawaited(_useStandardChat());
              } else if (option == 'voice_commands') {
                unawaited(_showVoiceCommands());
              } else {
                _showAiDiagnostics();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'care', child: Text(ct('Everyday Companion'))),
              const PopupMenuItem(
                  value: 'day_companion', child: Text('Day Companion')),
              const PopupMenuItem(
                value: 'daily_plan',
                child: Text('Plan my day'),
              ),
              if (!LocalProfileService.instance.enabled)
                const PopupMenuItem(
                  value: 'tools',
                  child: Text('Companion tools…'),
                ),
              if (!LocalProfileService.instance.enabled)
                PopupMenuItem(
                  value: 'morning_reflection',
                  child: Text(NeuraMorningReflection.instance.enabled
                      ? 'Morning notes: on'
                      : 'Morning notes: off'),
                ),
              if (!LocalProfileService.instance.enabled)
                const PopupMenuItem(
                  value: 'forget_style',
                  child: Text("Forget what I've learned from ratings"),
                ),
              const PopupMenuItem(
                  value: 'teach_preferences',
                  child: Text('Teach Neura — preferences')),
              const PopupMenuItem(
                  value: 'teach',
                  child: Text('Companion notes — review and correct')),
              const PopupMenuItem(
                  value: 'references', child: Text('Offline reference shelf')),
              if (_localOllama)
                const PopupMenuItem(
                    value: 'thread', child: Text('Conversation thread')),
              if (_localOllama)
                const PopupMenuItem(
                  value: 'offline_controls',
                  child: Text('Offline readiness and controls'),
                ),
              if (_localSession.supported)
                PopupMenuItem(
                  value: 'offline',
                  enabled: _localSession.canStart,
                  child: const Text('Offline text chat (preview)'),
                ),
              if (_localSelected)
                const PopupMenuItem(
                  value: 'standard',
                  child: Text('Use standard chat'),
                ),
              const PopupMenuItem(
                value: 'voice_commands',
                child: Text('Voice commands'),
              ),
              const PopupMenuItem(
                value: 'diagnostics',
                child: Text('AI diagnostics'),
              ),
              const PopupMenuItem(
                  value: 'companion_upgrades',
                  child: Text('Companion Tools — routines and more')),
              const PopupMenuItem(
                  value: 'save_bookmark',
                  child: Text('Save a conversation bookmark…')),
            ],
          ),
          if (_continuousMode)
            IconButton(
              tooltip: 'End hands-free conversation',
              onPressed: _endConversation,
              icon: const Icon(Icons.stop_circle_outlined),
            ),
          IconButton(
            tooltip: _tts.stopUnconfirmed.value
                ? ct('Voice unavailable until Neura restarts')
                : _mutePending
                    ? ct('Stopping reply speech…')
                    : !replySpeechAvailable
                        ? 'Reply speech is off in Voice settings'
                        : replySpeechActive
                            ? 'Mute Neura'
                            : 'Unmute Neura',
            onPressed:
                _localSelected || _chatVoiceBlocked ? null : _toggleSpeech,
            icon: Icon(
              !_localSelected && replySpeechActive
                  ? Icons.volume_up
                  : Icons.volume_off,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_chatVoiceBlocked)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(ct(_tts.stopUnconfirmed.value
                    ? 'Speech may still be playing. Lower your media volume if needed. You can keep typing. Fully close and reopen Neura to use voice again.'
                    : 'Stopping reply speech…')),
              ),
            ),
          if (_tts.stopUnconfirmed.value &&
              NeuraStartupVoicePrefs.instance.enabled.value)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(ct(
                  'To keep the chat mic off when you reopen Neura, first turn off “Voice on startup” in Voice settings.')),
            ),
          ValueListenableBuilder<String>(
            valueListenable: AvatarGlobals.service.selectedAvatarId,
            child: NeuraActivityBadge(offline: _localOllama || _localSelected),
            builder: (_, id, badge) {
              if (id != AvatarRegistry.expressiveFaceId &&
                  id != AvatarRegistry.nebulaId &&
                  id != AvatarRegistry.realisticNebulaId) {
                return badge!;
              }
              // Chat covers the navigation stage. Keep the selected speaking
              // face visible beside its existing activity label on this route.
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // A halo that shows listening, thinking and speaking.
                    AvatarReactiveRing(
                      controller: AvatarGlobals.controller,
                      child: AvatarView(
                        spec: AvatarRegistry.byId(id),
                        controller: AvatarGlobals.controller,
                        size: 96,
                        showAura: false,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(child: badge!),
                  ],
                ),
              );
            },
          ),
          if (_localOllama && _thread.enabled)
            InputChip(
                label: const Text('Temporary conversation thread on'),
                onPressed: _busy ? null : _editThread,
                onDeleted: _busy ? null : () => setState(_clearThread)),
          if (_localSelected)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Offline text · ${_localSession.state.name}\n'
                      'Typed session text only. No cloud fallback.',
                    ),
                  ),
                  if (_localSession.canStart)
                    TextButton(
                      onPressed: _startLocalChat,
                      child: const Text('Start'),
                    ),
                  TextButton(
                    onPressed: _localSession.stop,
                    child: const Text('Stop'),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: OutlinedButton.icon(
              onPressed: _openGuidedSupport,
              icon: const Icon(Icons.spa_outlined),
              label: const Text('Help me through this'),
            ),
          ),
          Expanded(
            // Lets a reply (a plan, a recipe, a helpline number) be selected
            // and copied: drag with a mouse, or long-press on touch screens.
            child: SelectionArea(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.all(12),
                itemCount: visibleLines.length,
                itemBuilder: (context, i) {
                  final line = visibleLines[i];
                  final align = line.isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft;
                  final colors =
                      NeuraBubbleColors.of(context, isUser: line.isUser);
                  final caption =
                      Theme.of(context).colorScheme.onSurfaceVariant;

                  final agentCaption = line.agentCaption;

                  return NeuraBubbleEntrance(
                    createdAt: line.createdAt,
                    fromRight: line.isUser,
                    child: Align(
                      alignment: align,
                      child: Column(
                        crossAxisAlignment: line.isUser
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          if (agentCaption != null)
                            Padding(
                              padding:
                                  const EdgeInsets.only(left: 4, bottom: 2),
                              child: Text(
                                agentCaption,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: caption),
                              ),
                            ),
                          Container(
                            margin: const EdgeInsets.only(top: 6, bottom: 2),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            constraints: const BoxConstraints(maxWidth: 560),
                            decoration: BoxDecoration(
                              color: colors.background,
                              borderRadius:
                                  neuraBubbleRadius(isUser: line.isUser),
                            ),
                            child: DefaultTextStyle.merge(
                              style: TextStyle(color: colors.foreground),
                              child: IconTheme.merge(
                                data: IconThemeData(color: colors.muted),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (line.imageBase64 != null)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            Icons.image,
                                            size: 16,
                                            color: colors.muted,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              line.text.isEmpty
                                                  ? '…'
                                                  : line.text,
                                            ),
                                          ),
                                        ],
                                      )
                                    else if (!line.isUser &&
                                        line.text.isEmpty &&
                                        !line.interrupted &&
                                        _localOllama &&
                                        _busy &&
                                        identical(line, _activeBotLine))
                                      // On-device replies arrive whole after a
                                      // long wait; say so instead of a bare
                                      // ellipsis. Static text: no timer, no
                                      // frames while waiting.
                                      Text(
                                        kOfflineThinkingText,
                                        style: TextStyle(
                                          fontStyle: FontStyle.italic,
                                          color: colors.muted,
                                        ),
                                      )
                                    else if (!line.isUser &&
                                        line.text.isEmpty &&
                                        !line.interrupted &&
                                        _busy &&
                                        identical(line, _activeBotLine))
                                      // Cloud replies stream in: a short animated
                                      // wait (still under reduced motion).
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(vertical: 4),
                                        child: NeuraThinkingDots(),
                                      )
                                    else if (line.isUser || line.text.isEmpty)
                                      Text(line.text.isEmpty ? '…' : line.text)
                                    else
                                      NeuraReplyText.widget(line.text),
                                    if (line.interrupted) ...[
                                      const SizedBox(height: 6),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.stop_circle_outlined,
                                            size: 14,
                                            color: colors.muted,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Interrupted',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: colors.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (line.failed && _retryable(line))
                                      Align(
                                        alignment: Alignment.centerLeft,
                                        // Rebuilds as the composer changes, so the
                                        // button is off while a draft is typed.
                                        child: ValueListenableBuilder(
                                          valueListenable: _controller,
                                          builder: (context, _, __) =>
                                              TextButton.icon(
                                            onPressed: _canRetryNow
                                                ? () => _retry(line)
                                                : null,
                                            icon: const Icon(Icons.refresh,
                                                size: 16),
                                            label: const Text('Try again'),
                                          ),
                                        ),
                                      ),
                                    if (!line.isUser &&
                                        line.contextReceipt !=
                                            null) ...<Widget>[
                                      const SizedBox(height: 6),
                                      NeuraContextReceiptChip(
                                        receipt: line.contextReceipt!,
                                      ),
                                    ],
                                    if (_canRate(line)) _ratingRow(line),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              neuraBubbleTime(context, line.createdAt),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: caption.withValues(alpha: 0.8),
                                    fontSize: 10,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (_notes.active.value || _notes.hasUnsaved) _noteTakingBar(context),
          Wrap(spacing: 8, children: [
            TextButton.icon(
                onPressed: _localSelected ? null : _openCare,
                icon: const Icon(Icons.favorite_outline),
                label: Text(ct(_careStyle?.name ?? 'How can I support you?'))),
            if (_lowDemand)
              TextButton(
                  onPressed: () => setState(() => _setLowDemand(false)),
                  child: Text(ct('Leave low-demand mode'))),
            if (_understandFirst && !_busy && _lines.length > 1)
              TextButton(
                  onPressed: () => setState(() {
                        _understandFirst = false;
                        _controller.text =
                            ct('That is right. Please continue.');
                      }),
                  child: Text(ct('That’s right — continue'))),
            if (_careContext != null)
              InputChip(
                  label: Text(ct('Selected context: one local reply')),
                  onDeleted: () => setState(() {
                        _careContext?.revoke();
                        _careContext = null;
                      })),
          ]),
          if (_selectedContext != null)
            InputChip(
              label: Text('Next reply: ${_selectedContext!.name}'),
              onDeleted:
                  _busy ? null : () => setState(() => _selectedContext = null),
            ),
          if (!_lowDemand)
            CheckboxListTile(
              dense: true,
              title: const Text('Use saved companion notes for the next reply'),
              subtitle: Text(
                _localOllama
                    ? 'Use only notes you explicitly saved. Expires in 5 minutes. Notes stay on this computer.'
                    : 'Use only notes you explicitly saved. Expires in 5 minutes. Review the cloud preview before sending.',
              ),
              value: _includeMemory,
              onChanged: _localSelected ||
                      _busy ||
                      _preparingMemory ||
                      !NeuraChatPolicy.forRoom(NeuraShell.of(context).room.id)
                          .persistMemory
                  ? null
                  : (value) => _setMemoryForNextReply(value ?? false),
            ),
          if (_lastSpokenForRepair != null)
            TextButton.icon(
                onPressed: _repairLastSpoken,
                icon: const Icon(Icons.hearing),
                label: const Text('That’s not what I meant')),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _composerKey,
                      child: TextField(
                        // A fresh editor state drops the previous route/turn's
                        // undo stack as well as its visible draft.
                        key: ValueKey(
                          _localSelected ? 'offline-$_localSerial' : 'standard',
                        ),
                        controller: _controller,
                        // Grows with the draft; Enter sends from a hardware
                        // keyboard and Shift+Enter starts a new line. Touch
                        // keyboards keep their Send key.
                        minLines: 1,
                        maxLines: 6,
                        keyboardType: TextInputType.multiline,
                        textInputAction: _desktopComposer
                            ? TextInputAction.newline
                            : TextInputAction.send,
                        inputFormatters: _localSelected
                            ? [
                                TextInputFormatter.withFunction((
                                  oldValue,
                                  newValue,
                                ) {
                                  // Check code units first to avoid encoding an
                                  // unbounded paste or combining-character cluster.
                                  if (newValue.text.length > 2048 ||
                                      utf8.encode(newValue.text).length >
                                          2048) {
                                    return oldValue;
                                  }
                                  return newValue;
                                }),
                              ]
                            : _localOllama
                                ? const [NeuraOllamaTextInputFormatter()]
                                : null,
                        enabled: true,
                        enableIMEPersonalizedLearning: !_localSelected,
                        onSubmitted: (_) {
                          if (!_composingText) _submitComposer();
                        },
                        decoration: InputDecoration(
                          hintText: _listening
                              ? 'Listening…'
                              : (_busy
                                  ? 'Type to interrupt Neura…'
                                  : (_continuousMode
                                      ? 'Getting ready to listen…'
                                      : 'Talk to Neura…')),
                          helperText: _listening && _waitingForMore
                              ? "Take your time, I'm listening."
                              : null,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!_lowDemand)
                    IconButton(
                      tooltip: 'Select text for the next reply',
                      onPressed:
                          _localSelected || _busy ? null : _pickTextContext,
                      icon: const Icon(Icons.attach_file),
                    ),
                  if (!_lowDemand)
                    IconButton(
                      tooltip: 'Attach a photo',
                      onPressed:
                          _localSelected || _busy ? null : _pickAndSendImage,
                      icon: const Icon(Icons.image_outlined),
                    ),
                  IconButton(
                    tooltip: _tts.stopUnconfirmed.value
                        ? ct('Voice unavailable until Neura restarts')
                        : _listening
                            ? 'Done — send it'
                            : (_busy
                                ? 'Interrupt and talk'
                                : 'Talk freely (hands-free)'),
                    onPressed: _talkAvailable ? _beginVoiceBargeIn : null,
                    icon: Icon(
                      _listening ? Icons.mic : Icons.mic_none,
                      color: _listening ? Colors.redAccent : null,
                    ),
                  ),
                  IconButton(
                    tooltip: _busy ? 'Interrupt and send' : 'Send',
                    onPressed: _localSelected && !_localSession.canSend
                        ? null
                        : _submitComposer,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ));
  }
}

class _ChatLine {
  final bool isUser;
  String text;
  final String? agentId;
  final String? utteranceId;
  final String? imageBase64;
  final String? imageMediaType;
  final NeuraContextReceipt? contextReceipt;
  int seq = 0;
  bool interrupted = false;

  /// An app-written failure notice standing in for a reply that never
  /// arrived. It is not Neura's words, so it is never sent to the model.
  bool failed = false;

  /// For a user line: whether resending its text alone repeats the request.
  /// False when it carried one-time selected text, memory or care context.
  bool retryable = true;

  /// The user's thumbs up (true) or down (false) for this reply, if any.
  bool? rating;

  /// When this bubble was added (or, for a saved line, first said); shown
  /// as a quiet time label and used so only brand-new bubbles play their
  /// entrance.
  final DateTime createdAt;

  /// Shown from opt-in saved chat history. Never sent to a model.
  bool restored = false;

  /// The "switched to a different agent" label shown above this bubble, or
  /// null if the previous bot line was from the same agent. Computed once
  /// when the line is added (see
  /// `_NeuraChatScreenState._computeAgentCaption`) instead of rescanning
  /// `_lines` on every rebuild of every visible bubble.
  String? agentCaption;

  _ChatLine(
    this.isUser,
    this.text, {
    this.agentId,
    this.utteranceId,
    this.imageBase64,
    this.imageMediaType,
    this.contextReceipt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory _ChatLine.user(
    String t, {
    String? utteranceId,
    String? imageBase64,
    String? imageMediaType,
  }) =>
      _ChatLine(
        true,
        t,
        utteranceId: utteranceId,
        imageBase64: imageBase64,
        imageMediaType: imageMediaType,
      );

  factory _ChatLine.bot(
    String t, {
    String? agentId,
    String? utteranceId,
    NeuraContextReceipt? contextReceipt,
  }) =>
      _ChatLine(
        false,
        t,
        agentId: agentId,
        utteranceId: utteranceId,
        contextReceipt: contextReceipt,
      );
}
