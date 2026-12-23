part of 'neura_chat_screen.dart';

/// Listening turns, voice commands, barge-in and spoken-reply control.
extension _ChatVoice on _NeuraChatScreenState {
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
      final input = _voiceInput;
      final last = await input.stopRecording();
      if (!_voiceSessionActive(session)) return;
      final failure = switch (input) {
        NeuraVoiceInputRouter router => router.lastFailure,
        NeuraOnDeviceSpeechInput direct => direct.lastFailure,
        NeuraLocalSpeechInput local => local.lastFailure,
        _ => null,
      };
      if (failure == 'capture_unconfirmed' || failure == 'decode_failed') {
        await _endConversation();
        return;
      }
      // Route literal commands and note intent before any dictionary correction.
      final completeTurn = input is NeuraOnDeviceSpeechInput ||
          (input is NeuraVoiceInputRouter && input.stopReturnsWholeTurn);
      // Sherpa returns the entire turn, not a suffix to append. SAPI may
      // return just the last phrase, so keep the accumulated text for SAPI.
      final text = completeTurn && last.isNotEmpty
          ? last
          : (_heard.isNotEmpty ? _heard : last);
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
        _hearingSettled = true;
        _stopHearingWatch();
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
      _watchHearing(session);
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
    bool keepWrittenReply = false,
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
    final Future<void> speechStop;
    if (keepWrittenReply) {
      _replySpeech?.cancel();
      speechStop = _stopNativeReply();
    } else {
      speechStop = _interruptActiveReply(
        flush:
            _foreground && _routeVisible && !SafeBoot.instance.safeMode.value,
      );
    }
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
    if (!_foreground) {
      // The person is in another window and would miss the Undo.
      _roomMover.drop(generationId);
      return;
    }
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

  Future<void> _settleScreenOpen(String generationId) async {
    final request = _screenOpener.settle(generationId);
    if (request == null || !mounted) return;
    final screen = request.screen;
    final draft = request.draft;
    // The person is in another window or has moved on: they win.
    bool stillHere() =>
        mounted &&
        _foreground &&
        _routeVisible &&
        !SafeBoot.instance.safeMode.value &&
        (ModalRoute.of(context)?.isCurrent ?? false);
    if (!stillHere()) return;
    final target = draft == null
        ? neuraScreenTarget(screen.id)
        : neuraActivityTarget(draft);
    if (target == null) return;
    try {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      await _endConversation();
      if (!stillHere()) return;
      _clearThread();
      final route = MaterialPageRoute<void>(
        settings: RouteSettings(name: target.route),
        builder: target.builder,
      );
      unawaited(navigator.push(route));
      await AppLog.instance.info(
        draft == null ? 'open_screen' : 'start_activity',
        {'screen': screen.id, 'self_directed': true},
      );
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(draft == null
                ? 'Neura opened ${screen.title}.'
                : 'Neura started ${screen.title} with a draft. Nothing is '
                    'saved until you tap Save.'),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: 'Undo',
              // Undo only while her screen is still the one in front.
              onPressed: () {
                if (!route.isCurrent) return;
                navigator.removeRoute(route);
                unawaited(AppLog.instance.info('open_screen_undone', {
                  'screen': screen.id,
                }));
              },
            ),
          ),
        );
    } catch (error, stack) {
      // A screen that fails to open must not fail the finished reply.
      await AppLog.instance.caught('open_screen_failed', error, stack);
    }
  }

  /// Saves the planner change Neura queued in reply [generationId]. The
  /// person asked for it, so it is saved even if they have looked away;
  /// Safe Mode or a closed chat still drops it.
  Future<void> _settlePlannerChange(String generationId) async {
    final request = _plannerKeeper.settle(generationId);
    if (request == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final store = NeuraPlannerStore.instance;
    bool stillAllowed() => mounted && !SafeBoot.instance.safeMode.value;
    try {
      final NeuraPlannerEntry saved;
      final NeuraPlannerEntry? before;
      if (request.action == NeuraPlannerAction.add) {
        before = null;
        saved = await store.create(
          kind: request.kind ?? NeuraPlannerKind.event,
          title: request.title!,
          day: request.day!,
          minutes: request.minutes,
          note: request.note ?? '',
          remind: request.remind ?? false,
          addedByNeura: true,
          stillAllowed: stillAllowed,
        );
      } else {
        final entries = await store.all();
        final matched =
            entries.where((e) => e.id == request.entryId).firstOrNull;
        if (matched == null || !stillAllowed()) return;
        before = matched;
        final updated = await store.update(
          request.applyTo(matched),
          stillAllowed: stillAllowed,
        );
        if (updated == null) return;
        saved = updated;
      }
      await AppLog.instance.info('keep_planner', {
        'action': request.action.id,
        'kind': saved.kind.id,
        'self_directed': true,
      });
      if (!mounted) return;
      final material = MaterialLocalizations.of(context);
      final when = saved.minutes == null
          ? material.formatMediumDate(saved.day)
          : '${material.formatMediumDate(saved.day)} at '
              '${material.formatTimeOfDay(TimeOfDay.fromDateTime(saved.start))}';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(before == null
                ? 'Neura added “${saved.title}” to your planner for $when.'
                : 'Neura changed “${saved.title}” in your planner: $when.'),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => unawaited(_undoPlannerChange(saved, before)),
            ),
          ),
        );
    } catch (error, stack) {
      // A save that fails must not fail the reply that already finished.
      await AppLog.instance.caught('keep_planner_failed', error, stack);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(
        content: Text('Neura could not save that to your planner.'),
      ));
    }
  }

  Future<void> _undoPlannerChange(
    NeuraPlannerEntry saved,
    NeuraPlannerEntry? before,
  ) async {
    try {
      if (before == null) {
        await NeuraPlannerStore.instance.delete(saved.id);
      } else {
        await NeuraPlannerStore.instance.restore(before);
      }
      await AppLog.instance.info('keep_planner_undone', {
        'action': before == null ? 'add' : 'change',
      });
    } catch (error, stack) {
      await AppLog.instance.caught('keep_planner_undo_failed', error, stack);
    }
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
    if (_bargePending || _micBlocked || _turnEnding) return;
    if (_busy) {
      final session = _voiceSession;
      final draft = _controller.text;
      _bargePending = true;
      try {
        await _interruptActiveReply();
      } finally {
        _bargePending = false;
      }
      // The interruption can take a while. Anything the person did meanwhile
      // (typed, left, muted, entered Safe Mode) wins over reopening the mic.
      if (!mounted ||
          _busy ||
          session != _voiceSession ||
          _micBlocked ||
          _controller.text != draft ||
          !_foreground ||
          !_routeVisible ||
          CompanionPrivacy.active.value ||
          SafeBoot.instance.restartRequired.value) {
        return;
      }
    }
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
}
