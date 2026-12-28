part of 'neura_chat_screen.dart';

/// The chat screen layout: the talk shortcut and the widget tree.
extension _ChatView on _NeuraChatScreenState {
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

  Widget _buildChat(BuildContext context) {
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
                        textInputAction: _NeuraChatScreenState._desktopComposer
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

  /// Shown from saved chat history. Never sent to a model.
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
