part of 'neura_chat_screen.dart';

/// Spoken note-taking and notes to a future self.
extension _ChatNotes on _NeuraChatScreenState {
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

  Future<void> _keepKindWords(String words) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_futureNotesAllowed) return;
    String message;
    try {
      await NeuraFutureNotes.instance.add(
        words,
        kind: FutureNoteKind.compliment,
      );
      message = "Into the compliment jar. I'll keep it for a day you need it.";
      if (mounted) setState(_controller.clear);
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'That could not be saved on this device.';
    }
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  /// Gentle things that may be waiting when chat opens: a time capsule whose
  /// day has come, a reach-out nudge after a heavy week, today's question.
  Future<void> _offerOnOpen() async {
    if (!_futureNotesAllowed || !mounted) return;
    final prefs = NeuraPrefsCache.prefsOrNull;
    if (prefs == null) return;
    if (prefs.containsKey('neura.time_capsules.v1')) {
      try {
        final capsule = await NeuraTimeCapsules.instance.ready();
        if (capsule != null && mounted) {
          final sealed = MaterialLocalizations.of(context)
              .formatMediumDate(capsule.sealedAt);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: const Duration(seconds: 20),
            content: Text('A time capsule you sealed on $sealed is ready.'),
            action: SnackBarAction(
              label: 'Open it',
              onPressed: () async {
                final text = await NeuraTimeCapsules.instance.open(capsule.id);
                if (text != null && mounted) {
                  await showNeuraTimeCapsule(context, capsule, text);
                }
              },
            ),
          ));
        }
      } catch (_) {}
    }
    await _offerReachOut();
    await _offerDailyQuestion();
  }

  Future<void> _offerReachOut() async {
    try {
      final contacts = TrustedContactsService.instance;
      await contacts.load();
      if (contacts.contacts.isEmpty) return;
      await NeuraMoodWeatherService.instance.refresh();
      final now = DateTime.now();
      final person = NeuraReachOut.suggest(
        contacts: contacts.contacts,
        weather: NeuraMoodWeatherService.instance.weather.value,
        now: now,
        lastNudge: NeuraReachOut.lastNudge,
      );
      if (person == null || !mounted) return;
      await NeuraReachOut.markNudged(now);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 15),
        content: Text(
          'It has been a heavy week. Would a message to ${person.name} help?',
        ),
        action: SnackBarAction(
          label: 'Ideas',
          onPressed: () => unawaited(_showStarters(person.name)),
        ),
      ));
    } catch (_) {}
  }

  Future<void> _showStarters(String name) => showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('A few ways to start with $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in NeuraReachOut.starters(name))
                ListTile(
                  title: Text(line),
                  trailing: IconButton(
                    tooltip: 'Copy',
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: line));
                      if (dialog.mounted) Navigator.pop(dialog);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied. Send it in your own way.'),
                          ),
                        );
                      }
                    },
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Not now'),
            ),
          ],
        ),
      );

  Future<void> _offerDailyQuestion() async {
    String? question;
    try {
      question = await NeuraDailyQuestion.instance.offer();
    } catch (_) {
      return;
    }
    if (question == null || !mounted) return;
    final asked = question;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 15),
      content: Text("Today's question: $asked"),
      action: SnackBarAction(
        label: 'Answer',
        onPressed: () => unawaited(_answerDailyQuestion(asked)),
      ),
    ));
  }

  Future<void> _answerDailyQuestion(String question) async {
    final answer = await showDialog<String>(
      context: context,
      builder: (_) => _DailyQuestionDialog(question: question),
    );
    if (answer == null || answer.trim().isEmpty) return;
    var saved = true;
    try {
      await NeuraDailyQuestion.instance.answer(answer);
    } catch (_) {
      // For example, journals still waiting to move to encrypted storage.
      saved = false;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(saved
          ? 'Saved to your journal.'
          : 'Your journal is not available right now, so that was not saved.'),
    ));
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
      content: Text(switch (offered.kind) {
        FutureNoteKind.brightSpot =>
          'You once kept a bright spot for a day like this.',
        FutureNoteKind.compliment =>
          'Someone once said something kind about you. Want to read it?',
        FutureNoteKind.note =>
          'You once left yourself a note for a day like this.',
      }),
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
        title: Text(switch (note.kind) {
          FutureNoteKind.brightSpot => 'A bright spot you kept',
          FutureNoteKind.compliment => 'Kind words',
          FutureNoteKind.note => 'From you, to you',
        }),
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
}

/// Owns its text controller, so closing the dialog cannot use a disposed one.
class _DailyQuestionDialog extends StatefulWidget {
  const _DailyQuestionDialog({required this.question});

  final String question;

  @override
  State<_DailyQuestionDialog> createState() => _DailyQuestionDialogState();
}

class _DailyQuestionDialogState extends State<_DailyQuestionDialog> {
  final _answer = TextEditingController();

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.question),
      content: TextField(
        controller: _answer,
        autofocus: true,
        minLines: 2,
        maxLines: 6,
        maxLength: NeuraDailyQuestion.maxAnswer,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Skip today'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _answer.text),
          child: const Text('Save to journal'),
        ),
      ],
    );
  }
}
