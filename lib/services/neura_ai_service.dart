import '../companion_tools/companion_care_models.dart';
import '../companion_tools/companion_privacy.dart';
import '../neura_shell/app_map/neura_app_guide.dart';
import '../neura_shell/neura_activity_draft.dart';
import '../neura_shell/neura_screen_opener.dart';
import 'dart:async';
import 'dart:convert';
import '../profiles/local_profile_service.dart';
import 'dart:ui';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uuid/uuid.dart';

import '../encrypted_memory/companion_memory_service.dart';
import '../after_storm/models/storm_event.dart';
import '../weekly/services/weekly_snapshot_bridge.dart';
import '../guardrails/guardrails.dart';
import '../guardrails/guardrails_rules.dart';
import '../guardrails/guardrails_types.dart';
import '../guardrails/neura_reply_check.dart';
import '../guardrails/support_resources.dart';
import '../modules/mood/mood_store.dart';
import '../modules/pay_it_forward/goodwill_controller.dart';
import '../modules/quests/quest_models.dart';
import '../modules/quests/quest_store.dart';
import '../neura_shell/neura_look_up.dart';
import '../neura_shell/neura_web_look_up.dart';
import '../relationships/services/promise_service.dart';
import '../neura_shell/neura_confirmed_action.dart';
import '../planner/neura_planner_request.dart';
import '../planner/neura_planner_store.dart';
import '../persona/agents/agent_persona_catalog.dart';
import '../persona/models/neura_audience.dart';
import '../persona/services/neura_audience_service.dart';
import '../persona/services/neura_prompt_builder.dart';
import '../persona/services/neura_conversation_mode.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_error_pipeline.dart';
import '../relationships/services/crisis_text_scan.dart';
import '../relationships/services/distress_detector.dart';
import 'crisis_playbook_surface.dart';
import 'emotion_analysis_service.dart';
import 'neura_offline_prompt.dart';
import 'neura_style_memory.dart';
import 'neura_fact_check.dart';
import 'neura_chat_policy.dart';
import 'neura_generation_cancel.dart';
import 'neura_llm_diagnostics.dart';
import 'neura_model_credentials.dart';
import 'neura_model_router.dart';
import 'neura_model_stream.dart';
import 'neura_selected_context.dart';
import 'neura_model_types.dart';
import 'neura_provider_credentials.dart';
import 'neura_ollama_chat.dart';
import 'neura_language.dart';
import 'neura_spoken_meaning.dart';
import 'neura_offline_budget.dart';
import 'neura_companion_presence.dart';
import '../reference/neura_reference_shelf.dart';

typedef NeuraToolCommandHandler = FutureOr<bool> Function(
  NeuraToolCommand command,
);

/// One turn in the conversation, in the shape the Messages API expects.
/// A user turn may optionally carry an image (base64-encoded) for vision.
class NeuraChatTurn {
  final bool isUser;
  final String text;
  final String? imageBase64;
  final String? imageMediaType;

  const NeuraChatTurn({
    required this.isUser,
    required this.text,
    this.imageBase64,
    this.imageMediaType,
  });

  Map<String, dynamic> toJson() {
    if (imageBase64 == null) {
      return {'role': isUser ? 'user' : 'assistant', 'content': text};
    }
    return {
      'role': isUser ? 'user' : 'assistant',
      'content': [
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': imageMediaType ?? 'image/jpeg',
            'data': imageBase64,
          },
        },
        if (text.isNotEmpty) {'type': 'text', 'text': text},
      ],
    };
  }
}

/// Provider-neutral chat orchestration through the secure model router.
///
/// Features deliberately kept in one place:
/// - SSE text streaming
/// - cooperative barge-in/cancellation
/// - room-scoped model tools with execution-time re-validation
/// - persistent-memory privacy gating via [NeuraPromptBuilder]
/// - fallback only before any streamed output, with separate approval
/// - process-local health diagnostics
class NeuraAiService {
  NeuraAiService._()
      : _modelRouter = NeuraSecureModelRouter(),
        _configuredReader = null;
  NeuraAiService.forTesting({
    required NeuraSecureModelRouter modelRouter,
    required bool Function() configuredReader,
    NeuraOllamaChat? ollama,
  })  : _modelRouter = modelRouter,
        _configuredReader = configuredReader,
        _ollama = ollama;
  static final NeuraAiService instance = NeuraAiService._();

  static const _maxToolRounds = 4;

  /// Fingerprints (no text) of the history turns in the last offline window,
  /// so the next request keeps the same prompt prefix for Ollama's cache.
  List<String> _offlineWindow = const [];

  final NeuraLlmDiagnostics _diagnostics = NeuraLlmDiagnostics.instance;
  final NeuraSecureModelRouter _modelRouter;
  final bool Function()? _configuredReader;
  NeuraGenerationCancel? _activeCancel;
  String? _activeGenerationId;
  NeuraOllamaChat? _ollama;

  bool get isConfigured {
    final configuredReader = _configuredReader;
    if (configuredReader != null) return configuredReader();
    if (NeuraProviderCredentials.instance.hasKey) return true;
    return NeuraModelCredentials.instance.configured.value.isNotEmpty;
  }

  bool get cloudRequestsAllowed =>
      !SafeBoot.instance.safeMode.value && !CompanionPrivacy.active.value;
  String? get activeGenerationId => _activeGenerationId;
  Map<String, dynamic> get diagnosticsSnapshot => {
        ..._diagnostics.snapshot(),
        'provider_health': _modelRouter.providerHealthSnapshot,
      };

  /// Cancels the currently streamed reply, if any. This is safe to call when
  /// no generation is active and is the primitive used by the chat UI for
  /// user barge-in.
  void cancelActiveGeneration() {
    final active = _activeCancel;
    if (active == null || active.isCancelled) return;
    active.cancel();
    _diagnostics.recordCancellation();
  }

  /// Primes the on-device model for the next ordinary offline reply in
  /// [roomId]: loads it and pre-evaluates the exact system prompt and tools
  /// [streamReply] will send, with no conversation text. Call when the user
  /// opens offline chat, so the work overlaps with them typing or speaking.
  /// [withTools] must match whether that reply will pass an `onToolCommand`.
  /// Best effort and silent: a warm-up that cannot run changes nothing.
  /// True once the model has read that prompt.
  Future<bool> warmOffline({
    String agentId = AgentPersonaCatalog.generalId,
    String roomId = 'penthouse',
    NeuraConversationMode conversationMode = NeuraConversationMode.balanced,
    bool withTools = true,
  }) async {
    try {
      final profiles = LocalProfileService.instance;
      final profileSession = profiles.enabled;
      if (profileSession && !profiles.canUseSession) return false;
      final audience = profileSession
          ? profiles.active!.audience
          : NeuraAudienceService.instance.currentAudience;
      // Must match the arguments streamReply uses for an offline reply
      // without companion notes; a test pins the two prompts together.
      final systemPrompt = await NeuraPromptBuilder.instance.buildSystemMessage(
        agentId: agentId,
        audience: audience,
        module: roomId,
        includePersistentMemory: false,
        memoryPermission: null,
        includeCurrentMood: false,
        includePersonality: false,
        conversationMode: conversationMode,
        maxMemoryBytes: 1500,
      );
      final tools = !profileSession && withTools
          ? _offlineTools(
              NeuraChatPolicy.advertisedTools(NeuraChatPolicy.forRoom(roomId)),
            )
          : const <Map<String, dynamic>>[];
      return await (_ollama ??= NeuraOllamaChat()).warm(
        system: _offlineSystemWithTools(
          '$systemPrompt$kNeuraOfflineSystemSuffix',
          tools,
        ),
        tools: tools,
      );
    } catch (_) {
      // Warm-up is an optimization only.
      return false;
    }
  }

  /// Checks why the offline reply that just failed may have failed. Reads
  /// local metadata only; null when the check is blocked, stopped or slow.
  Future<({String code, String advice})?> explainOfflineFailure() async {
    if (_activeCancel != null) return null;
    final cancel = NeuraGenerationCancel('offline-failure-check');
    _activeCancel = cancel;
    final limit = Timer(const Duration(seconds: 5), cancel.cancel);
    try {
      // A native call that never answers cannot observe cancellation, so the
      // deadline and Stop must also end this wait.
      final report = await Future.any<NeuraOllamaReadiness?>([
        (_ollama ??= NeuraOllamaChat()).checkReadiness(cancel: cancel),
        cancel.whenCancelled.then((_) => null),
      ]);
      return report?.failureHint;
    } catch (_) {
      return null;
    } finally {
      limit.cancel();
      if (identical(_activeCancel, cancel)) _activeCancel = null;
    }
  }

  static List<Map<String, dynamic>> _offlineTools(
    List<Map<String, dynamic>> advertised,
  ) =>
      [
        for (final tool in advertised)
          {
            'name': tool['name'],
            'description': tool['description'],
            'parameters': tool['input_schema'],
          },
      ];

  static String _offlineSystemWithTools(
    String offlineSystem,
    List<Map<String, dynamic>> tools,
  ) =>
      tools.isEmpty
          ? offlineSystem
          : offlineSystem.replaceFirst(
              'No tools are available.',
              'Use a tool only when the user clearly asks for that action; '
                  'the user must confirm each one.',
            );

  /// Streams incremental text deltas for a reply to [history].
  ///
  /// Starting a new generation automatically cancels the previous one. Tool
  /// definitions are selected from [roomId], and every model-requested tool
  /// is checked against the same policy again immediately before execution.
  /// With [finishWhenUnfocused], an offline reply survives a click on another
  /// window; minimizing or hiding Neura still stops it.
  /// [historyIncludesPrivateContext] retains the privacy restriction on
  /// answers derived from files, memory or private actions in earlier turns.
  Stream<String> streamReply(
    List<NeuraChatTurn> history, {
    String agentId = AgentPersonaCatalog.generalId,
    String roomId = 'penthouse',
    String? generationId,
    NeuraToolCommandHandler? onToolCommand,
    NeuraCloudApprovalHandler? requestCloudApproval,
    NeuraSelectedContext? selectedContext,
    bool includePermittedMemory = false,
    CompanionMemoryPermission? memoryPermission,
    bool historyIncludesPrivateContext = false,
    NeuraConversationMode conversationMode = NeuraConversationMode.balanced,
    bool localOllama = false,
    NeuraOfflineBudget offlineBudget = NeuraOfflineBudget.standard,
    String threadContext = '',
    NeuraReferenceGrant? offlineReference,
    int? offlineMaxTokens,
    bool newestSpoken = false,
    NeuraLanguage? replyLanguage,
    CompanionCareTurn? companionCare,
    bool finishWhenUnfocused = false,
  }) async* {
    _throwIfCloudBlocked();
    if (companionCare != null &&
        (!companionCare.allowsActions && onToolCommand != null)) {
      onToolCommand = null;
    }
    if (companionCare != null &&
        (utf8.encode(companionCare.context).length > 900 ||
            (!localOllama && companionCare.context.isNotEmpty) ||
            offlineReference != null)) {
      throw StateError(
          'Care context requires a dedicated bounded local reply.');
    }
    final profiles = LocalProfileService.instance;
    final profileEpoch = profiles.epoch;
    final profileSession = profiles.enabled;
    if (profileSession &&
        (!profiles.canUseSession ||
            selectedContext != null ||
            includePermittedMemory ||
            memoryPermission != null ||
            historyIncludesPrivateContext ||
            offlineReference != null ||
            (companionCare?.active ?? false) ||
            history.any((t) => t.imageBase64 != null))) {
      throw StateError(
          'Profile chat accepts only this session’s visible text.');
    }
    if (!localOllama && !isConfigured) {
      throw StateError('Configure the AI provider key in Settings.');
    }
    if (offlineReference != null &&
        (!localOllama ||
            history.length != 1 ||
            !history.single.isUser ||
            history.single.text != offlineReference.question ||
            threadContext.isNotEmpty ||
            (companionCare?.active ?? false))) {
      throw StateError('References require a dedicated local question.');
    }
    // Approved companion notes and earlier private-context replies may reach
    // the on-device model: nothing leaves the computer. Selected files and
    // images remain cloud-only features.
    if (localOllama &&
        (selectedContext != null ||
            (offlineReference != null &&
                (includePermittedMemory || historyIncludesPrivateContext)) ||
            history.any((t) => t.imageBase64 != null))) {
      throw StateError(
        'Offline Ollama currently supports text chat and approved notes only.',
      );
    }

    final id = generationId ?? const Uuid().v4();
    final cancel =
        NeuraGenerationCancel(id, finishWhenUnfocused: finishWhenUnfocused);

    // Barge-in: a newer user turn always supersedes the previous generation.
    cancelActiveGeneration();
    _activeCancel = cancel;
    _activeGenerationId = id;
    final thinking = NeuraCompanionPresence.instance.acquireThinking();
    unawaited(cancel.whenCancelled.then((_) => thinking?.release()));

    void checkProfile() {
      if (profiles.enabled != profileSession ||
          profiles.epoch != profileEpoch ||
          (profileSession && !profiles.canUseSession)) {
        cancel.cancel();
      }
    }

    void checkCare() {
      if (companionCare?.contextSelection != null &&
          !companionCare!.contextSelection!.current) {
        cancel.cancel();
      }
    }

    companionCare?.contextSelection?.listen?.call(checkCare);
    final careTimer = companionCare?.contextSelection == null
        ? null
        : Timer.periodic(const Duration(seconds: 1), (_) => checkCare());
    checkCare();
    profiles.addListener(checkProfile);
    checkProfile();
    final policy = profileSession
        ? NeuraChatRoomPolicy(
            roomId: roomId, persistMemory: false, allowedTools: const {})
        : NeuraChatPolicy.forRoom(roomId);
    final advertisedTools = companionCare?.allowsActions == false
        ? <Map<String, dynamic>>[]
        : NeuraChatPolicy.advertisedTools(policy);
    final useMemory = policy.persistMemory && includePermittedMemory;
    void checkReference() {
      try {
        offlineReference?.requireCurrent();
      } catch (_) {
        cancel.cancel();
      }
    }

    if (offlineReference != null) {
      offlineReference.shelf.addListener(checkReference);
      unawaited(cancel.whenCancelled.then((_) => offlineReference.revoke()));
    }
    void checkMemory() {
      if (!useMemory || memoryPermission == null) return;
      try {
        memoryPermission.requireCurrent();
      } catch (_) {
        cancel.cancel();
      }
    }

    if (useMemory && memoryPermission != null) {
      memoryPermission.service.addListener(checkMemory);
      unawaited(cancel.whenCancelled.then((_) => memoryPermission.revoke()));
    }

    try {
      if (useMemory && memoryPermission == null) {
        throw StateError(
          'Authorize companion-note recall for this reply first.',
        );
      }
      final blocked =
          await _checkGuardrails(companionCare?.context.isNotEmpty == true
              ? [
                  ...history,
                  NeuraChatTurn(
                      isUser: true,
                      text:
                          '${history.last.text}\n${companionCare!.contextMessage}')
                ]
              : history);
      cancel.throwIfCancelled();
      if (blocked != null) {
        yield blocked;
        return;
      }
      final audience = profileSession
          ? profiles.active!.audience
          : NeuraAudienceService.instance.currentAudience;

      final systemPrompt = await NeuraPromptBuilder.instance.buildSystemMessage(
        agentId: agentId,
        audience: audience,
        module: roomId,
        includePersistentMemory: useMemory,
        memoryPermission: memoryPermission,
        includeCurrentMood: !localOllama && !profileSession,
        // Wit and knowledge guidance needs the cloud model and room in its
        // prompt; the on-device prompt is at its native byte limit.
        includePersonality: !localOllama,
        includeAppGuide: !localOllama,
        conversationMode: conversationMode,
        // The on-device model has a much smaller context window.
        maxMemoryBytes: localOllama ? 1500 : null,
      );
      cancel.throwIfCancelled();
      if (localOllama) {
        // No tools, persistent memory, swarm review or cloud routing. A
        // dedicated reference grant permits only its displayed passages.
        // The standard charter, room framing, audience and input guardrails
        // still apply. Offline chat never falls through to the cloud router.
        checkReference();
        cancel.throwIfCancelled();
        final localMessages = offlineReference == null
            ? history.map((turn) => turn.toJson()).toList()
            : <Map<String, dynamic>>[
                {'role': 'user', 'content': offlineReference.consume()}
              ];
        final careContextMessage = companionCare?.contextMessage ?? '';
        if (careContextMessage.isNotEmpty) {
          localMessages.insert(localMessages.length - 1,
              {'role': 'user', 'content': careContextMessage});
        }
        final recent = offlineBudget.retain(
          localMessages,
          threadContext: threadContext,
          previous: _offlineWindow,
        );
        if (careContextMessage.isNotEmpty &&
            !recent.any((m) => m['content'] == careContextMessage)) {
          throw StateError('Shorten the selected context or newest message.');
        }
        // The thread brief and care note are per-request framing, not turns
        // of the transcript the next window can start from.
        _offlineWindow = [
          for (final m in recent)
            if (!(threadContext.isNotEmpty && m['content'] == threadContext) &&
                !(careContextMessage.isNotEmpty &&
                    m['content'] == careContextMessage))
              NeuraOfflineBudget.fingerprint(m)
        ];
        // The small local model reads subtext less reliably and only sees a
        // few recent turns, so pass one tentative, locally computed line: how
        // the newest message sounds, or else a clear feeling from an earlier
        // turn that has scrolled out of its view. Nothing is stored; the cue
        // is bounded by EmotionRead.maxCueBytes.
        var emotionCue = '';
        if (history.isNotEmpty && history.last.isUser) {
          final visible = offlineReference == null
              ? EmotionAnalysisService.visibleTailLength(
                  history.map((t) => t.toJson()).toList(),
                  recent
                      .where((m) => m['content'] != careContextMessage)
                      .toList())
              : 0;
          final hidden = offlineReference == null
              ? history
                  .take(history.length - visible)
                  .where((turn) => turn.isUser)
                  .map((turn) => turn.text)
                  .toList()
              : const <String>[];
          emotionCue = const EmotionAnalysisService().offlineCue(
            newest: history.last.text,
            hiddenUserTurns: hidden,
          );
        }
        // Keep the system prefix reusable. Fit examples from this device into
        // the same trailing cue as the emotion note, within its native limit.
        final newestUserTurn = offlineReference == null &&
            history.isNotEmpty &&
            history.last.isUser;
        // A non-English turn asks for a reply in the same language. That note
        // comes first and is kept whole; the other notes share what is left.
        final languageCue =
            newestUserTurn ? NeuraLanguageCue.forLanguage(replyLanguage) : '';
        final languageBytes =
            languageCue.isEmpty ? 0 : utf8.encode(languageCue).length + 1;
        var cue = emotionCue;
        if (languageCue.isNotEmpty &&
            utf8.encode(emotionCue).length >
                NeuraOllamaChat.maxCueBytes - languageBytes) {
          cue = '';
        }
        // A spoken message may contain misheard words; ask the model to
        // answer the likely meaning and to check when it is ambiguous. The
        // note goes first so style examples fill only the bytes left over.
        if (newestSpoken && newestUserTurn) {
          cue = NeuraSpokenTurnCue.build(
            otherCue: emotionCue,
            maxBytes: NeuraOllamaChat.maxCueBytes - languageBytes,
          );
        }
        if (languageCue.isNotEmpty) {
          cue = cue.isEmpty ? languageCue : '$languageCue $cue';
        }
        final careInstructions = companionCare?.instructions ?? '';
        if (careInstructions.isNotEmpty) {
          final base = [languageCue, careInstructions]
              .where((x) => x.isNotEmpty)
              .join(' ');
          if (utf8.encode(base).length > NeuraOllamaChat.maxCueBytes) {
            throw StateError('Care controls exceed the local cue budget.');
          }
          final extra = cue.replaceFirst(languageCue, '').trim();
          cue =
              utf8.encode('$base $extra').length <= NeuraOllamaChat.maxCueBytes
                  ? '$base $extra'.trim()
                  : base;
        }
        // A question about the app gets up to two matching screens from the
        // fixed app map, in whatever room the cue has left.
        if (newestUserTurn) {
          final separator = cue.isEmpty ? '' : ' ';
          final appHint = NeuraAppGuide.offlineHint(
            history.last.text,
            maxBytes: NeuraOllamaChat.maxCueBytes -
                utf8.encode(cue).length -
                separator.length,
          );
          if (appHint.isNotEmpty) cue = '$cue$separator$appHint';
        }
        if (offlineReference == null &&
            !profileSession &&
            history.isNotEmpty &&
            history.last.isUser) {
          final separator = cue.isEmpty ? '' : '\n\n';
          final style = await NeuraStyleMemory.instance.promptSection(
            history.last.text,
            byteBudget: NeuraOllamaChat.maxCueBytes -
                utf8.encode(cue).length -
                separator.length,
          );
          if (style.isNotEmpty) cue = '$cue$separator$style';
        }
        final offlineSystem = '$systemPrompt$kNeuraOfflineSystemSuffix';
        if (offlineReference == null) {
          // Ordinary chat streams whole sentences, each screened before it is
          // shown or spoken, so speech starts after the first sentence.
          // The room's tools are offered too; every call is re-checked against
          // the room policy and confirmed by the user before it runs.
          final offlineTools = !profileSession && onToolCommand != null
              ? _offlineTools(advertisedTools)
              : const <Map<String, dynamic>>[];
          final system = _offlineSystemWithTools(offlineSystem, offlineTools);
          var messages = recent;
          var actions = 0;
          for (var round = 0;; round++) {
            NeuraOllamaTurn? turn;
            yield* _streamOfflineSentences(
              system: system,
              messages: messages,
              cancel: cancel,
              tools: offlineTools,
              cue: cue,
              maxTokens: offlineMaxTokens,
              onTurn: (value) => turn = value,
            );
            final calls = turn?.toolCalls ?? const <NeuraOllamaToolCall>[];
            if (calls.isEmpty) {
              // A screened answer with unverified specifics says so.
              final caveat = turn == null || !history.last.isUser
                  ? null
                  : NeuraFactCheck.caveatFor(history.last.text, turn!.text);
              if (caveat != null) yield '\n\n$caveat';
              return;
            }
            if (round >= _maxToolRounds) {
              yield '\nI reached the action limit for this turn. Please review '
                  'the result before continuing.';
              return;
            }
            final results = <Map<String, dynamic>>[];
            for (final call in calls) {
              cancel.throwIfCancelled();
              if (++actions > 8) {
                throw const NeuraStreamFailure(
                  'The action limit was reached.',
                );
              }
              final result = await _executeTool(
                call.name,
                call.arguments,
                policy: policy,
                cancel: cancel,
                onToolCommand: onToolCommand,
              );
              results.add({
                'role': 'tool',
                'content': NeuraOllamaTurn.boundToolResult(result),
                'tool_name': call.name,
              });
            }
            cancel.throwIfCancelled();
            if (turn!.text.trim().isNotEmpty) yield '\n\n';
            messages = [
              ...messages,
              {
                'role': 'assistant',
                'content': turn!.text,
                'tool_calls': [for (final call in calls) call.toJson()],
              },
              ...results,
            ];
          }
        }
        // Reference answers are verified as a whole before any prose is shown.
        final text = await (_ollama ??= NeuraOllamaChat()).reply(
          system: offlineSystem,
          messages: recent,
          cancel: cancel,
          cue: emotionCue,
        );
        cancel.throwIfCancelled();
        checkReference();
        cancel.throwIfCancelled();
        // Validate and decode reference evidence before screening the complete
        // display text, including JSON-escaped source characters. No model
        // prose is released; quotation matching proves identity, not truth.
        final displayText = offlineReference.formatVerifiedReply(text);
        final postBlocked = await _checkOwnText(displayText);
        checkReference();
        cancel.throwIfCancelled();
        yield postBlocked ?? displayText;
        return;
      }
      final messages = history.map((t) => t.toJson()).toList();
      if (companionCare?.instructions.isNotEmpty == true) {
        messages.insert(0, {
          'role': 'user',
          'content':
              'My support choices for this reply: ${companionCare!.instructions}'
        });
      }
      if (selectedContext != null) {
        messages.add({'role': 'user', 'content': selectedContext.toMessage()});
      }
      NeuraModelProvider? activeProvider;
      var toolResultsArePrivate = false;
      var toolRounds = 0;
      var actionCount = 0;
      final seenCallIds = <String>{};
      // Only the charter/personality head of the prompt may be cached by the
      // provider; mood, room, memory and the conversation never are.
      final cacheablePrefixChars =
          NeuraPromptBuilder.cacheablePrefixLength(systemPrompt);
      var yieldedText = false;
      var servedModelNoted = false;
      while (true) {
        checkMemory();
        cancel.throwIfCancelled();
        _diagnostics.recordAttempt();
        final latency = Stopwatch()..start();
        var firstTokenRecorded = false;
        NeuraTurnComplete? completed;
        await for (final event in _modelRouter.stream(
          NeuraModelRequest(
            systemPrompt: systemPrompt,
            cacheablePrefixChars: cacheablePrefixChars,
            maxTokens: kNeuraCloudChatMaxTokens,
            messages: messages,
            purpose: toolRounds == 0
                ? 'chat reply'
                : 'continue after approved actions',
            includesPrivateContext: historyIncludesPrivateContext ||
                useMemory ||
                selectedContext != null ||
                toolResultsArePrivate,
          ),
          tools: companionCare?.allowsActions == false
              ? const []
              : advertisedTools,
          cancel: cancel,
          provider: activeProvider,
          requestApproval: (preview) async {
            checkMemory();
            cancel.throwIfCancelled();
            final approved = await (requestCloudApproval ?? _denyCloudRequest)(
              preview,
            );
            checkMemory();
            cancel.throwIfCancelled();
            return approved;
          },
        )) {
          checkMemory();
          cancel.throwIfCancelled();
          if (event is NeuraTextDelta) {
            if (!firstTokenRecorded && event.text.isNotEmpty) {
              firstTokenRecorded = true;
              _diagnostics.recordFirstToken(latency.elapsed);
            }
            yieldedText = yieldedText || event.text.trim().isNotEmpty;
            yield event.text;
          }
          if (event is NeuraTurnComplete) completed = event;
        }
        if (completed == null) {
          throw const NeuraStreamFailure('Reply did not complete.');
        }
        _diagnostics.recordCompletion(latency.elapsed);
        _diagnostics.recordSuccess();
        _diagnostics.recordUsage(
          completed.provider,
          completed.usage,
          model: completed.model,
        );
        activeProvider = completed.provider;
        // The approval named Neura's model; if the API's safety fallback
        // answered with another one, say so on this reply (once per turn).
        if (!servedModelNoted &&
            completed.provider == NeuraModelProvider.anthropic) {
          final modelNotice = servedModelNotice(
            completed.model,
            approved: kNeuraAnthropicModel,
            hadText: yieldedText,
          );
          if (modelNotice != null) {
            servedModelNoted = true;
            yield modelNotice;
          }
        }
        final stopNotice = cloudStopNotice(
          completed.stop,
          hadText: yieldedText,
        );
        if (stopNotice != null) {
          // The reply ended early: keep what was said, explain, and never
          // run an action from an unfinished turn (the transport already
          // drops tool calls from such turns).
          _diagnostics.recordIncompleteReply();
          yield stopNotice;
          break;
        }
        final blocks = completed.blocks;
        if (!blocks.any((block) => block['type'] == 'tool_use')) break;
        if (++toolRounds > _maxToolRounds) {
          yield '\nI reached the action limit for this turn. Please review the result before continuing.';
          break;
        }
        messages.add({
          'role': 'assistant',
          'content': blocks,
          if (completed.openAiOutput.isNotEmpty)
            'openai_output': completed.openAiOutput,
        });
        final toolResults = <Map<String, dynamic>>[];
        for (final block in blocks) {
          _throwIfCloudBlocked();
          cancel.throwIfCancelled();
          if (block['type'] != 'tool_use') continue;
          final callId = block['id'];
          if (callId is! String ||
              callId.isEmpty ||
              !seenCallIds.add(callId) ||
              ++actionCount > 8) {
            throw const NeuraStreamFailure(
              'The action limit or a duplicate action was reached.',
            );
          }
          final name = block['name']?.toString() ?? '';
          toolResultsArePrivate = toolResultsArePrivate ||
              name == NeuraChatPolicy.getMoodHistory ||
              name == NeuraChatPolicy.logMoodEntry ||
              name == NeuraChatPolicy.lookUp;
          final resultText = await _executeTool(
            name,
            (block['input'] as Map<String, dynamic>?) ?? const {},
            policy: policy,
            cancel: cancel,
            onToolCommand: onToolCommand,
            requestCloudApproval: requestCloudApproval,
          );
          toolResults.add({
            'type': 'tool_result',
            'tool_use_id': block['id'],
            'content': resultText,
          });
        }
        if (toolResults.isEmpty) break;
        messages.add({'role': 'user', 'content': toolResults});
      }
    } on NeuraGenerationCancelled {
      rethrow;
    } catch (error) {
      _diagnostics.recordFailure(error);
      rethrow;
    } finally {
      thinking?.release();
      if (offlineReference != null) {
        offlineReference.shelf.removeListener(checkReference);
        offlineReference.revoke();
      }
      profiles.removeListener(checkProfile);
      careTimer?.cancel();
      companionCare?.contextSelection?.unlisten?.call(checkCare);
      companionCare?.contextSelection?.revoke();
      if (useMemory && memoryPermission != null) {
        memoryPermission.service.removeListener(checkMemory);
        memoryPermission.revoke();
      }
      if (identical(_activeCancel, cancel)) {
        _activeCancel = null;
        _activeGenerationId = null;
      }
    }
  }

  /// A short note when Anthropic's server-side safety fallback answered with a
  /// model other than the one the person approved. Returns null when the
  /// approved model (or a dated snapshot of it) answered, or none is known.
  @visibleForTesting
  static String? servedModelNotice(
    String? served, {
    required String approved,
    required bool hadText,
  }) {
    final model = served?.trim() ?? '';
    if (model.isEmpty || model == approved || model.startsWith('$approved-')) {
      return null;
    }
    final name = modelDisplayName(model);
    return "${hadText ? '\n\n' : ''}_This reply came from $name: Anthropic's safety check passed it to a different model than the one you approved._";
  }

  /// "claude-sonnet-5-5" -> "Claude Sonnet 5.5"; other ids are shown as is.
  @visibleForTesting
  static String modelDisplayName(String model) {
    final match = RegExp(r'^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?$')
        .firstMatch(model);
    if (match == null) return model;
    final family = match.group(1)!;
    final minor = match.group(3);
    final version =
        minor == null ? match.group(2)! : '${match.group(2)}.$minor';
    return 'Claude ${family[0].toUpperCase()}${family.substring(1)} $version';
  }

  /// What Neura adds when a cloud reply ends early instead of an error.
  /// Returns null for a normal finish.
  @visibleForTesting
  static String? cloudStopNotice(NeuraReplyStop stop, {required bool hadText}) {
    switch (stop) {
      case NeuraReplyStop.complete:
        return null;
      case NeuraReplyStop.truncated:
        return hadText
            ? "\n\n_I ran out of room there. Say \"continue\" and I'll pick up where I left off._"
            : "I ran out of room before I could answer. Could you ask that in a smaller piece?";
      case NeuraReplyStop.refused:
        return hadText
            ? "\n\n_I'm going to stop there._"
            : "I can't help with that one, but I'm happy to talk about something else.";
      case NeuraReplyStop.paused:
        return hadText
            ? "\n\n_I paused partway. Say \"continue\" if you'd like the rest._"
            : "I paused before I could answer. Please ask me again.";
      case NeuraReplyStop.contextFull:
        return "${hadText ? '\n\n' : ''}This conversation has grown longer than I can hold at once. Starting a fresh chat will help me keep up.";
    }
  }

  /// Executes a tool call after re-validating it against the room policy.
  /// Never throws for normal model mistakes; failures become tool-result text
  /// so the model can recover without breaking the conversation.
  Future<String> _executeTool(
    String name,
    Map<String, dynamic> input, {
    required NeuraChatRoomPolicy policy,
    required NeuraGenerationCancel cancel,
    NeuraToolCommandHandler? onToolCommand,
    NeuraCloudApprovalHandler? requestCloudApproval,
  }) async {
    cancel.throwIfCancelled();

    if (!policy.allowsTool(name)) {
      _diagnostics.recordToolDrop();
      return 'Tool unavailable in ${policy.roomId}: $name';
    }

    try {
      switch (name) {
        case NeuraChatPolicy.getMoodHistory:
          final limitRaw = (input['limit'] as num?)?.toInt() ?? 10;
          final limit = limitRaw.clamp(1, 50).toInt();
          if (onToolCommand == null) {
            return 'Tool unavailable: user confirmation UI is missing.';
          }
          final approved = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.getMoodHistory, {'limit': limit}),
          );
          if (!approved) {
            return 'The user did not approve sharing mood history.';
          }
          cancel.throwIfCancelled();
          _throwIfCloudBlocked();
          final entries = await MoodStore.instance.getAll();
          cancel.throwIfCancelled();
          final recent = entries.length > limit
              ? entries.sublist(entries.length - limit)
              : entries;
          if (recent.isEmpty) return 'No mood entries recorded yet.';
          return recent
              .map(
                (e) =>
                    '${e.timestamp.toIso8601String()}: mood ${e.mood0to10}/10',
              )
              .join('\n');

        case NeuraChatPolicy.logMoodEntry:
          final moodRaw = input['mood0to10'];
          if (moodRaw is! num) {
            return 'Tool error: mood0to10 is required.';
          }
          final mood = moodRaw.round().clamp(0, 10).toInt();
          final note = (input['note'] as String?) ?? '';
          if (onToolCommand == null) {
            return 'Tool unavailable: user confirmation UI is missing.';
          }
          final approved = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.logMoodEntry, {
              'mood0to10': mood,
              'note': note,
            }),
          );
          cancel.throwIfCancelled();
          return approved
              ? 'The user approved and saved mood $mood/10 locally.'
              : 'The user did not approve saving this mood check-in.';

        case NeuraChatPolicy.dispatchIntent:
          final room = input['room']?.toString() ?? '';
          if (!NeuraChatPolicy.knownRoomIds.contains(room)) {
            return 'Tool error: unknown room "$room".';
          }
          if (onToolCommand == null) {
            return 'Tool error: navigation runtime is unavailable.';
          }
          final approved = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.dispatchIntent, {'room': room}),
          );
          cancel.throwIfCancelled();
          return approved
              ? 'Moving to "$room" when this reply ends.'
              : 'Did not move to "$room": already there, or not possible '
                  'right now.';

        case NeuraChatPolicy.openScreen:
          final screen = input['screen']?.toString() ?? '';
          if (!NeuraScreenOpener.canOpen(screen)) {
            return 'Tool error: "$screen" is not a screen you can open. '
                'Give the user directions instead.';
          }
          if (onToolCommand == null) {
            return 'Tool error: navigation runtime is unavailable.';
          }
          final queued = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.openScreen, {'screen': screen}),
          );
          cancel.throwIfCancelled();
          return queued
              ? 'Opening "$screen" when this reply ends.'
              : 'Did not open "$screen": not possible right now, or another '
                  'action is already planned for this reply.';

        case NeuraChatPolicy.startActivity:
          final draft = NeuraActivityDraft.parse(input);
          if (draft == null) {
            return 'Tool error: give a known activity and the draft it needs '
                '(mood0to10; text; or goal and steps).';
          }
          if (onToolCommand == null) {
            return 'Tool error: navigation runtime is unavailable.';
          }
          final queued = await onToolCommand(
            NeuraToolCommand(
                NeuraChatPolicy.startActivity, draft.toArguments()),
          );
          cancel.throwIfCancelled();
          return queued
              ? 'Starting "${draft.activity.id}" with your draft when this '
                  'reply ends. Nothing is saved until the user taps Save.'
              : 'Did not start "${draft.activity.id}": not possible right '
                  'now, or another action is already planned for this reply.';

        case NeuraChatPolicy.keepPlanner:
          final parsed = NeuraPlannerRequest.parse(input);
          var request = parsed.request;
          if (request == null) {
            return 'Tool error: ${parsed.error} Nothing was saved.';
          }
          if (onToolCommand == null) {
            return 'Tool error: the planner is unavailable.';
          }
          if (request.action == NeuraPlannerAction.change) {
            // Matched on this device; the planner itself is never shared.
            final matches = request.matches(
              await NeuraPlannerStore.instance.all(),
            );
            cancel.throwIfCancelled();
            if (matches.isEmpty) {
              return 'No planner entry matches. Nothing was changed. Ask the '
                  'user which entry they mean, or offer to add it.';
            }
            if (matches.length > 1) {
              return '${matches.length} planner entries match. Nothing was '
                  'changed. Ask the user for the day or more of the title.';
            }
            request = request.withEntry(matches.single.id);
          }
          final queued = await onToolCommand(
            NeuraToolCommand(
                NeuraChatPolicy.keepPlanner, request.toArguments()),
          );
          cancel.throwIfCancelled();
          final what =
              request.action == NeuraPlannerAction.add ? 'Adding' : 'Changing';
          return queued
              ? '$what it in the planner when this reply ends. The user can '
                  'undo it.'
              : 'Did not save it: not possible right now, or another action '
                  'is already planned for this reply.';

        case NeuraChatPolicy.confirmAction:
          final parsed = NeuraConfirmedAction.parse(input);
          final action = parsed.action;
          if (action == null) {
            return 'Tool error: ${parsed.error} Nothing was saved.';
          }
          if (onToolCommand == null) {
            return 'Tool unavailable: user confirmation UI is missing.';
          }
          final saved = await onToolCommand(
            NeuraToolCommand(
                NeuraChatPolicy.confirmAction, action.toArguments()),
          );
          cancel.throwIfCancelled();
          return saved
              ? 'The user confirmed and it was saved locally.'
              : 'The user did not confirm, so nothing was saved.';

        case NeuraChatPolicy.lookUp:
          final parsed = NeuraLookUp.parse(input);
          final lookUp = parsed.lookUp;
          if (lookUp == null) return 'Tool error: ${parsed.error}';
          if (onToolCommand == null) {
            return 'Tool unavailable: user confirmation UI is missing.';
          }
          final shared = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.lookUp, lookUp.toArguments()),
          );
          if (!shared) {
            return 'The user did not share their ${lookUp.source.label}.';
          }
          cancel.throwIfCancelled();
          _throwIfCloudBlocked();
          final String text;
          switch (lookUp.source) {
            case NeuraLookUpSource.planner:
              text =
                  lookUp.formatPlanner(await NeuraPlannerStore.instance.all());
            case NeuraLookUpSource.quests:
              final quests = await QuestStore.instance.getQuests();
              final today = normalizeDay(DateTime.now());
              final done = {
                for (final d in await QuestStore.instance.getDone())
                  if (normalizeDay(d.day) == today) d.questId,
              };
              text = lookUp.formatQuests(quests, done);
            case NeuraLookUpSource.kindActs:
              await GoodwillController.instance.ensureLoaded();
              text = lookUp.formatKindActs(
                GoodwillController.instance.acts.value,
                GoodwillController.instance.streak.value,
              );
            case NeuraLookUpSource.promises:
              text = lookUp
                  .formatPromises(await PromiseService.instance.openPromises());
          }
          cancel.throwIfCancelled();
          return text;

        case NeuraChatPolicy.webLookUp:
          final parsed = NeuraWebLookUp.parse(input);
          final webLookUp = parsed.lookUp;
          if (webLookUp == null) return 'Tool error: ${parsed.error}';
          // Offline replies have no approval handler: a web search would
          // need the cloud, and there is no automatic cloud fallback.
          if (requestCloudApproval == null) {
            return 'Web look-ups need the cloud AI, which is not in use for '
                'this reply.';
          }
          if (LocalProfileService.instance.enabled) {
            return 'Web look-ups are unavailable in profile mode.';
          }
          _throwIfCloudBlocked();
          final NeuraModelResponse found;
          try {
            found = await _modelRouter.complete(
              NeuraModelRequest(
                systemPrompt: NeuraWebLookUp.systemPrompt,
                messages: webLookUp.messages,
                purpose: 'web look-up',
                includesPrivateContext: false,
                maxTokens: 1024,
                webSearch: true,
              ),
              requestApproval: requestCloudApproval,
            );
          } on NeuraCloudApprovalDenied {
            return 'The user did not approve this web search.';
          }
          cancel.throwIfCancelled();
          return webLookUp.formatResult(found.text);

        case NeuraChatPolicy.setTone:
          final tone = input['tone']?.toString() ?? '';
          if (!NeuraChatPolicy.knownTones.contains(tone)) {
            return 'Tool error: unknown tone "$tone".';
          }
          if (onToolCommand == null) {
            return 'Tool error: tone runtime is unavailable.';
          }
          final approved = await onToolCommand(
            NeuraToolCommand(NeuraChatPolicy.setTone, {'tone': tone}),
          );
          cancel.throwIfCancelled();
          return approved
              ? 'The user approved tone "$tone".'
              : 'The user did not approve changing tone.';

        default:
          _diagnostics.recordToolDrop();
          return 'Unknown tool: $name';
      }
    } on NeuraGenerationCancelled {
      rethrow;
    } catch (error) {
      return 'Tool error: $error';
    }
  }

  /// A private note from the on-device model only (never the cloud), such as
  /// the morning reflection. Both the prompt and the reply pass the chat
  /// guardrails; a block or any failure returns null so nothing is shown.
  /// It does not interrupt a chat reply in progress.
  Future<String?> offlineNote(
    String system,
    String prompt, {
    NeuraGenerationCancel? cancellation,
  }) async {
    final profiles = LocalProfileService.instance;
    final epoch = profiles.epoch;
    final boot = SafeBoot.instance;
    final privacy = CompanionPrivacy.active;
    final fatal = NeuraErrorPipeline.instance.fatalError;
    final cancel = cancellation ?? NeuraGenerationCancel(const Uuid().v4());
    bool allowed() =>
        !cancel.isCancelled &&
        !profiles.enabled &&
        profiles.epoch == epoch &&
        !boot.safeMode.value &&
        !boot.restartRequired.value &&
        !privacy.value &&
        fatal.value == null;

    // Reserve before screening. Chat may preempt a note, never the reverse.
    if (_activeCancel != null || !allowed()) return null;
    _activeCancel = cancel;
    void revoke() {
      if (!allowed()) cancel.cancel();
    }

    Future<String?> generate() async {
      final turn = NeuraChatTurn(isUser: true, text: prompt);
      if (await _checkGuardrails([turn]) != null || !allowed()) return null;
      final reply = (await (_ollama ??= NeuraOllamaChat()).reply(
        system: system,
        messages: [turn.toJson()],
        cancel: cancel,
      ))
          .trim();
      if (!allowed() || reply.isEmpty) return null;
      final blocked = await _checkOwnText(reply);
      return allowed() && blocked == null ? reply : null;
    }

    profiles.addListener(revoke);
    boot.safeMode.addListener(revoke);
    boot.restartRequired.addListener(revoke);
    privacy.addListener(revoke);
    fatal.addListener(revoke);
    try {
      // A stalled guard or native start must not retain the service slot.
      // The transport still awaits a late native ID for targeted cleanup.
      final result = await Future.any<String?>([
        generate(),
        cancel.whenCancelled.then<String?>((_) => null),
      ]);
      return allowed() && identical(_activeCancel, cancel) ? result : null;
    } catch (_) {
      cancel.cancel();
      return null;
    } finally {
      profiles.removeListener(revoke);
      boot.safeMode.removeListener(revoke);
      boot.restartRequired.removeListener(revoke);
      privacy.removeListener(revoke);
      fatal.removeListener(revoke);
      if (identical(_activeCancel, cancel)) _activeCancel = null;
    }
  }

  /// One turn of a practice conversation (see NeuraRehearsal): [system] sets
  /// the role, [messages] is the practice so far. The latest user line and
  /// the reply pass the same guardrails as chat; a block returns the safe
  /// alternative with [NeuraRehearsalTurn.blocked] set so the practice stops.
  /// Offline it stays on this computer; the cloud needs per-request approval.
  Future<NeuraRehearsalTurn> rehearsalTurn({
    required String system,
    required List<Map<String, String>> messages,
    required bool localOllama,
    NeuraCloudApprovalHandler? requestCloudApproval,
    NeuraGenerationCancel? cancellation,
  }) async {
    if (SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        CompanionPrivacy.active.value ||
        LocalProfileService.instance.enabled) {
      throw StateError('Practice conversations are unavailable right now.');
    }
    if (messages.isEmpty || messages.last['role'] != 'user') {
      throw ArgumentError('A practice turn needs a user line.');
    }
    final blocked = await _checkGuardrails([
      NeuraChatTurn(isUser: true, text: messages.last['content']!),
    ]);
    if (blocked != null) return NeuraRehearsalTurn(blocked, blocked: true);
    final cancel = cancellation ?? NeuraGenerationCancel(const Uuid().v4());
    cancel.throwIfCancelled();
    if (SafeBoot.instance.safeMode.value ||
        SafeBoot.instance.restartRequired.value ||
        CompanionPrivacy.active.value ||
        LocalProfileService.instance.enabled) {
      throw StateError('Practice session ended.');
    }
    cancelActiveGeneration();
    _activeCancel = cancel;
    try {
      if (localOllama) {
        final reply = StringBuffer();
        await for (final part in _streamOfflineSentences(
          system: system,
          messages: messages,
          cancel: cancel,
        )) {
          reply.write(part);
        }
        return NeuraRehearsalTurn(reply.toString().trim());
      }
      _throwIfCloudBlocked();
      if (!isConfigured) {
        throw StateError('Configure the AI provider key in Settings.');
      }
      final response = await _modelRouter.complete(
        NeuraModelRequest(
          systemPrompt: system,
          messages: messages,
          purpose: 'practice conversation',
          includesPrivateContext: true,
        ),
        requestApproval: requestCloudApproval ?? _denyCloudRequest,
      );
      cancel.throwIfCancelled();
      final postBlocked = await _checkOwnText(response.text);
      if (postBlocked != null) {
        return NeuraRehearsalTurn(postBlocked, blocked: true);
      }
      return NeuraRehearsalTurn(response.text.trim());
    } finally {
      if (identical(_activeCancel, cancel)) _activeCancel = null;
    }
  }

  /// Generated summaries use the same constitution and per-request approval.
  /// A background caller without a visible approval handler remains blocked.
  Future<String> completeOnce(
    String userPrompt, {
    required String agentId,
    NeuraCloudApprovalHandler? requestCloudApproval,
  }) async {
    _throwIfCloudBlocked();
    if (LocalProfileService.instance.enabled) {
      throw StateError('Private summaries are unavailable in profile mode.');
    }
    final history = [NeuraChatTurn(isUser: true, text: userPrompt)];
    final blocked = await _checkGuardrails(history);
    if (blocked != null) throw NeuraGuardrailBlocked(blocked);
    final prompt = await NeuraPromptBuilder.instance.buildSystemMessage(
      agentId: agentId,
      audience: NeuraAudienceService.instance.currentAudience,
      includePersistentMemory: false,
    );
    _diagnostics.recordAttempt();
    final latency = Stopwatch()..start();
    late final NeuraModelResponse response;
    try {
      response = await _modelRouter.complete(
        NeuraModelRequest(
          systemPrompt: prompt,
          messages: history.map((turn) => turn.toJson()).toList(),
          purpose: 'generated summary',
          includesPrivateContext: true,
        ),
        requestApproval: requestCloudApproval ?? _denyCloudRequest,
      );
      _diagnostics.recordFirstToken(latency.elapsed);
      _diagnostics.recordCompletion(latency.elapsed);
      _diagnostics.recordSuccess();
    } catch (error) {
      _diagnostics.recordFailure(error);
      rethrow;
    }
    final postBlocked = await _checkOwnText(response.text);
    if (postBlocked != null) throw NeuraGuardrailBlocked(postBlocked);
    return response.text;
  }

  Future<bool> _denyCloudRequest(NeuraCloudRequestPreview _) async {
    throw const NeuraCloudApprovalDenied();
  }

  void _throwIfCloudBlocked() {
    if (!cloudRequestsAllowed) {
      throw StateError(
        'Cloud AI is unavailable while Neura is running in Safe Mode.',
      );
    }
  }

  /// Index just past the last complete sentence in [text] at or after [from],
  /// or [from] when none has completed. Sentence punctuation counts only once
  /// whitespace follows it, so "3.5" or a still-arriving "..." does not split.
  @visibleForTesting
  static int sentenceReleaseEnd(String text, int from) {
    for (var i = text.length - 1; i >= from; i--) {
      final char = text.codeUnitAt(i);
      if (char == 0x0A) return i + 1;
      if ((char == 0x2E || char == 0x21 || char == 0x3F) &&
          i + 1 < text.length &&
          (text.codeUnitAt(i + 1) == 0x20 || text.codeUnitAt(i + 1) == 0x0A)) {
        return i + 1;
      }
    }
    return from;
  }

  /// Offline reply released sentence by sentence. Each release is screened
  /// together with everything already shown, and the verified final reply is
  /// screened again, so no unscreened model prose reaches the screen or voice.
  /// A mid-reply block stops generation and shows the safe alternative.
  Stream<String> _streamOfflineSentences({
    required String system,
    required List<Map<String, dynamic>> messages,
    required NeuraGenerationCancel cancel,
    List<Map<String, dynamic>> tools = const [],
    String cue = '',
    int? maxTokens,
    void Function(NeuraOllamaTurn turn)? onTurn,
  }) async* {
    // A child token lets a guardrail block stop native generation without
    // reporting the turn as a user cancellation.
    final generation = NeuraGenerationCancel(cancel.generationId,
        finishWhenUnfocused: cancel.finishWhenUnfocused);
    unawaited(cancel.whenCancelled.then((_) => generation.cancel()));
    final partials = StreamController<String>();
    final reply = (_ollama ??= NeuraOllamaChat())
        .reply(
          system: system,
          messages: messages,
          cancel: generation,
          onPartial: partials.add,
          tools: tools,
          cue: cue,
          maxTokens: maxTokens,
        )
        .whenComplete(partials.close);
    reply.ignore(); // Awaited below; avoid an unhandled-error report meanwhile.
    var released = '';
    var finished = false;
    try {
      String? blocked;
      await for (final soFar in partials.stream) {
        final end = sentenceReleaseEnd(soFar, released.length);
        if (end <= released.length) continue;
        final candidate = soFar.substring(0, end);
        blocked = await _checkOwnText(candidate);
        cancel.throwIfCancelled();
        if (blocked != null) break;
        yield candidate.substring(released.length);
        released = candidate;
      }
      if (blocked != null) {
        generation.cancel();
        try {
          await reply;
        } catch (_) {
          // The stopped request's outcome is irrelevant to the safe reply.
        }
        cancel.throwIfCancelled();
        finished = true;
        yield released.isEmpty ? blocked : '\n\n$blocked';
        return;
      }
      final raw = await reply;
      cancel.throwIfCancelled();
      // With tools the native reply is an envelope; partials were its text.
      final turn = tools.isEmpty
          ? NeuraOllamaTurn(raw, const [])
          : NeuraOllamaTurn.parse(raw);
      final text = turn.text;
      // A reply cut at the token cap ends at its last complete sentence, and
      // may drop a cut-off lead-in line that was already released.
      if (!text.startsWith(released) && !released.startsWith(text)) {
        throw StateError('Offline reply changed while streaming.');
      }
      final postBlocked = await _checkOwnText(text);
      cancel.throwIfCancelled();
      finished = true;
      if (postBlocked != null) {
        // A blocked reply never hands its tool calls to the caller.
        yield released.isEmpty ? postBlocked : '\n\n$postBlocked';
      } else {
        if (text.length > released.length) {
          yield text.substring(released.length);
        }
        onTurn?.call(turn);
      }
    } finally {
      // A listener that stops early must not leave native generation running.
      if (!finished) generation.cancel();
    }
  }

  /// How long a mood check-in counts as recent evidence of distress.
  static const _recentMoodWindow = Duration(days: 7);

  /// Screens text Neura wrote. Crisis language and the other rules still
  /// block it, but the person's low check-ins say nothing about her words:
  /// "it makes sense that you feel overwhelmed" must reach them.
  Future<String?> _checkOwnText(String text) => _checkGuardrails(
        [NeuraChatTurn(isUser: true, text: text)],
        ownText: true,
      );

  /// Runs the newest turn of [history] through Guardrails: a person's message
  /// before it reaches the model, or, with [ownText], text Neura generated
  /// before it is shown (see [_checkOwnText]). Streamed cloud chat replies are
  /// not screened here. Returns a safe alternative to show instead if blocked.
  Future<String?> _checkGuardrails(
    List<NeuraChatTurn> history, {
    bool ownText = false,
  }) async {
    if (history.isEmpty) return null;
    final lastMessage = history.last.text;
    final scan = CrisisTextScan.of(lastMessage);
    if (ownText) {
      // Rules for what Neura herself may say. Pure text checks: nothing is
      // read or written, so this is safe before any profile check.
      final issue = NeuraReplyCheck.of(lastMessage);
      if (issue != null) return NeuraReplyCheck.safeReply(issue);
    }

    if (LocalProfileService.instance.enabled) {
      // Only the current message and selected age group. No installation-wide
      // mood, focus, audience or storm-event read/write enters this path.
      if (!LocalProfileService.instance.canUseSession) {
        throw StateError('Profile session expired.');
      }
      final decision = Guardrails().evaluate(
          context: NeuraContextSnapshot(
              now: DateTime.now(),
              userInFocusMode: false,
              isMinor: LocalProfileService.instance.active!.audience !=
                  NeuraAudience.adult,
              distressScore: scan.crisis ? 0.95 : 0.1),
          proposal: NeuraProposal(
              type: ProposalType.prompt,
              id: 'profile_chat_message',
              message: lastMessage,
              options: const ['send', 'no_thanks']));
      if (decision.allow) return null;
      return '${decision.safeAlternative?.message ?? decision.reason}'
          '${scan.crisis ? '\n\n${SupportResources.forLocale(PlatformDispatcher.instance.locale.toLanguageTag(), youth: LocalProfileService.instance.active!.audience != NeuraAudience.adult)}' : ''}';
    }
    final moodEntries = await MoodStore.instance.getAll();
    if (LocalProfileService.instance.enabled) {
      throw StateError('Profile boundary changed.');
    }
    final now = DateTime.now();
    final since = now.subtract(_recentMoodWindow);
    final currentEntries = moodEntries
        .where((e) => e.timestamp.isAfter(since) && !e.timestamp.isAfter(now))
        .toList();
    final recentEntries = currentEntries.length > 10
        ? currentEntries.sublist(currentEntries.length - 10)
        : currentEntries;
    final recentMoods = recentEntries
        .map((e) => ((e.mood0to10 - 5) / 2.5).round().clamp(-2, 2).toInt())
        .toList(growable: false);
    final signal = DistressDetector().detect(
      recentMoods: recentMoods,
      appOpensLastHour: 0,
      lotsOfNegativeWords: scan.distress,
    );
    // Support comes first, once. After that the person gets a real answer
    // instead of the same fixed text every time they say how they feel.
    // Explicit crisis language is separate and always gets the fixed text.
    final distressed = signal.active &&
        !ownText &&
        !history.any((turn) =>
            !turn.isUser &&
            turn.text.contains(GuardrailRules.supportModeMessage));

    await NeuraAudienceService.instance.load();
    final isMinor =
        NeuraAudienceService.instance.currentAudience != NeuraAudience.adult;

    final snapshot = NeuraContextSnapshot(
      now: DateTime.now(),
      // Focus modes suppress Neura's own proactive interruptions. A message
      // the person chose to send is never one, so a focus mode must not turn
      // every reply into "I can save this for later."
      userInFocusMode: false,
      isMinor: isMinor,
      distressScore: scan.crisis ? 0.95 : (distressed ? 0.9 : 0.1),
    );

    final proposal = NeuraProposal(
      type: ProposalType.prompt,
      id: 'chat_message',
      message: lastMessage,
      options: const ['send', 'no_thanks'],
    );

    final decision = Guardrails().evaluate(
      context: snapshot,
      proposal: proposal,
    );
    if (decision.allow) return null;

    final supportMode = scan.crisis || distressed;
    if (supportMode && !LocalProfileService.instance.enabled) {
      try {
        await WeeklySnapshotBridge.instance.logStormEvent(
          StormEvent(
            id: const Uuid().v4(),
            timestamp: DateTime.now(),
            intensity: 'medium',
            primaryFeeling: 'distressed',
            shortSummary: 'Distress detected during a chat conversation.',
            needNow: 'support',
            safetyRisk: true,
            meta: {
              'source': 'chat_guardrail',
              'reasons': [
                if (scan.crisis) 'Explicit crisis language detected.',
                ...signal.reasons,
              ],
            },
          ),
        );
      } catch (_) {
        // Local event persistence must never prevent an immediate support
        // response from reaching the person.
      }
    }

    var message = decision.safeAlternative?.message ?? decision.reason;
    final reasonLower = decision.reason.toLowerCase();
    final isSupportDecision = supportMode ||
        reasonLower.contains('distress') ||
        reasonLower.contains('support');
    if (isSupportDecision) {
      message += '\n\nIf you need immediate help: '
          '${SupportResources.forLocale(PlatformDispatcher.instance.locale.toLanguageTag(), youth: isMinor)}';
      final playbook = CrisisPlaybookSurface.select(scan, lastMessage);
      if (playbook != null) {
        message += '\n\n${CrisisPlaybookSurface.format(playbook)}';
      }
    }
    return message;
  }
}

class NeuraApiException implements Exception {
  final String message;
  final int? statusCode;

  NeuraApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class NeuraGuardrailBlocked implements Exception {
  final String guardrailMessage;
  NeuraGuardrailBlocked(this.guardrailMessage);
  @override
  String toString() => 'NeuraGuardrailBlocked: $guardrailMessage';
}

/// A practice-conversation reply. [blocked] means a guardrail answered
/// instead, and the practice should stop.
class NeuraRehearsalTurn {
  final String text;
  final bool blocked;

  const NeuraRehearsalTurn(this.text, {this.blocked = false});
}
