part of 'neura_chat_screen.dart';

/// Companion offers: morning reflection, bright spots, worry time,
/// companion tools and on-this-day.
extension _ChatOffers on _NeuraChatScreenState {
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
    final dailyQuestion =
        ValueNotifier<bool>(NeuraDailyQuestion.instance.enabled);
    final breakBuddy = ValueNotifier<bool>(NeuraBreakBuddy.instance.enabled);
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
                Icons.auto_awesome,
                'What lifts you',
                'Patterns in your check-ins: sleep, days, words.',
                const NeuraWhatLiftsYouScreen(),
              ),
              tool(
                Icons.mail_outline,
                'Unsent letter',
                "Write what you'd never send, then let it go.",
                const NeuraUnsentLetterScreen(),
              ),
              tool(
                Icons.favorite_border,
                'Compliment jar',
                'Kind things people said, for harder days.',
                const NeuraComplimentJarScreen(),
              ),
              tool(
                Icons.lock_clock_outlined,
                'Time capsule',
                'Seal a message to open on a day you choose.',
                const NeuraTimeCapsuleScreen(),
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
              ValueListenableBuilder<bool>(
                valueListenable: dailyQuestion,
                builder: (context, value, _) => SwitchListTile(
                  secondary: const Icon(Icons.help_outline),
                  title: const Text('A question each day'),
                  subtitle: const Text(
                    'One thoughtful question; answers become journal '
                    'entries. Skip any day.',
                  ),
                  value: value,
                  onChanged: (next) async {
                    dailyQuestion.value = next;
                    await NeuraDailyQuestion.instance.setEnabled(next);
                  },
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: breakBuddy,
                builder: (context, value, _) => SwitchListTile(
                  secondary: const Icon(Icons.self_improvement),
                  title: const Text('Desk break buddy'),
                  subtitle: const Text(
                    'After 50 minutes with me open, a one-minute stretch '
                    'break. Easy to snooze.',
                  ),
                  value: value,
                  onChanged: (next) async {
                    breakBuddy.value = next;
                    await NeuraBreakBuddy.instance.setEnabled(next);
                  },
                ),
              ),
            ]),
          ),
        );
      },
    );
    onThisDay.dispose();
    dailyQuestion.dispose();
    breakBuddy.dispose();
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
}
