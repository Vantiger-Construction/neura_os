part of 'neura_voice_command.dart';

/// Static, reviewed text. No audio, storage, model or device access.
final class NeuraVoiceText {
  const NeuraVoiceText(this.phrases, this.description);
  final List<String> phrases;
  final String description;
  String get phrase => phrases.first;
}

final class NeuraVoiceCommandMatch {
  NeuraVoiceCommandMatch(this.command, Set<NeuraLanguage> languages)
      : languages = Set<NeuraLanguage>.unmodifiable(languages);
  final NeuraVoiceCommand command;
  final Set<NeuraLanguage> languages;
  NeuraLanguage? get language =>
      languages.length == 1 ? languages.single : null;
}

abstract final class NeuraVoiceLexicon {
  static NeuraVoiceText entry(
          NeuraLanguage language, NeuraVoiceCommand command) =>
      entries[language]![command]!;

  /// A cross-command collision is a programming error and must fail CI.
  static Map<String, NeuraVoiceCommandMatch> buildIndex(
      Map<String, NeuraVoiceCommand> legacy) {
    final index = <String, NeuraVoiceCommandMatch>{};
    void add(String phrase, NeuraVoiceCommand command, NeuraLanguage language) {
      final key = NeuraVoiceCommand._normalize(phrase);
      final old = index[key];
      if (old != null && old.command != command) {
        throw StateError('Conflicting static voice-command alias');
      }
      index[key] = NeuraVoiceCommandMatch(command, {
        if (old != null) ...old.languages,
        language,
      });
    }

    for (final language in NeuraLanguage.values) {
      for (final command in NeuraVoiceCommand.values) {
        for (final phrase in entry(language, command).phrases) {
          add(phrase, command, language);
        }
      }
    }
    // Keep every existing English alias and earlier translated spelling.
    for (final alias in legacy.entries) {
      final existing = index[NeuraVoiceCommand._normalize(alias.key)];
      if (existing == null) {
        add(alias.key, alias.value, NeuraLanguage.en);
      } else if (existing.command != alias.value) {
        throw StateError('Legacy voice-command alias changed meaning');
      }
    }
    return Map<String, NeuraVoiceCommandMatch>.unmodifiable(index);
  }

  static const entries =
      <NeuraLanguage, Map<NeuraVoiceCommand, NeuraVoiceText>>{
    NeuraLanguage.en: {
      NeuraVoiceCommand.help: NeuraVoiceText(
        ["voice help"],
        "Show the available voice commands.",
      ),
      NeuraVoiceCommand.stopListening: NeuraVoiceText(
        ["stop listening"],
        "End listening, interrupt the reply and pause notes without saving.",
      ),
      NeuraVoiceCommand.stopSpeaking: NeuraVoiceText(
        ["stop speaking"],
        "End listening, interrupt the reply and pause notes without saving.",
      ),
      NeuraVoiceCommand.muteReplies: NeuraVoiceText(
        ["mute replies"],
        "Mute this chat, end listening and pause notes without saving.",
      ),
      NeuraVoiceCommand.unmuteReplies: NeuraVoiceText(
        ["unmute replies"],
        "Unmute if reply speech is enabled in settings.",
      ),
      NeuraVoiceCommand.chooseCompanion: NeuraVoiceText(
        ["choose companion"],
        "Open the companion picker; tap to choose.",
      ),
      NeuraVoiceCommand.scrollUp: NeuraVoiceText(
        ["scroll up"],
        "Move up through this chat.",
      ),
      NeuraVoiceCommand.scrollDown: NeuraVoiceText(
        ["scroll down"],
        "Move down through this chat.",
      ),
      NeuraVoiceCommand.scrollToTop: NeuraVoiceText(
        ["scroll to top"],
        "Show the first messages in this chat.",
      ),
      NeuraVoiceCommand.scrollToBottom: NeuraVoiceText(
        ["scroll to bottom"],
        "Show the latest messages in this chat.",
      ),
      NeuraVoiceCommand.quietMode: NeuraVoiceText(
        ["quiet mode"],
        "Use brief replies.",
      ),
      NeuraVoiceCommand.balancedMode: NeuraVoiceText(
        ["balanced mode"],
        "Use the default conversational style.",
      ),
      NeuraVoiceCommand.companionMode: NeuraVoiceText(
        ["companion mode"],
        "Use the warmer companion style.",
      ),
      NeuraVoiceCommand.coachMode: NeuraVoiceText(
        ["coach mode"],
        "Use the practical next-step style.",
      ),
      NeuraVoiceCommand.whereAmI: NeuraVoiceText(
        ["where am i"],
        "Show the current Neura room.",
      ),
      NeuraVoiceCommand.openPenthouse: NeuraVoiceText(
        ["open penthouse"],
        "Move to the Penthouse.",
      ),
      NeuraVoiceCommand.openReflectionBay: NeuraVoiceText(
        ["open reflection bay"],
        "Move to Reflection Bay.",
      ),
      NeuraVoiceCommand.openJoyLounge: NeuraVoiceText(
        ["open joy lounge"],
        "Move to the Joy Lounge.",
      ),
      NeuraVoiceCommand.openMoodDen: NeuraVoiceText(
        ["open mood den"],
        "Move to the Mood Den.",
      ),
      NeuraVoiceCommand.openDreamAtrium: NeuraVoiceText(
        ["open dream atrium"],
        "Move to the Dream Atrium.",
      ),
      NeuraVoiceCommand.openLegacyVault: NeuraVoiceText(
        ["open legacy vault"],
        "Move to the Legacy Vault.",
      ),
      NeuraVoiceCommand.openJournal: NeuraVoiceText(
        ["open journal"],
        "Open local journal prompts.",
      ),
      NeuraVoiceCommand.openMood: NeuraVoiceText(
        ["open mood check-in"],
        "Open the mood form; tap Save to record it.",
      ),
      NeuraVoiceCommand.openMoodHistory: NeuraVoiceText(
        ["open mood history"],
        "View saved mood check-ins.",
      ),
      NeuraVoiceCommand.openWeeklyReview: NeuraVoiceText(
        ["open weekly review"],
        "View local reviews; tap Generate to make one.",
      ),
      NeuraVoiceCommand.openDreamJournal: NeuraVoiceText(
        ["open dream journal"],
        "View the dream journal calendar.",
      ),
      NeuraVoiceCommand.openFocus: NeuraVoiceText(
        ["open focus"],
        "Open Focus Office; tap a mode to choose it.",
      ),
      NeuraVoiceCommand.openQuests: NeuraVoiceText(
        ["open quests"],
        "View quests without marking any complete.",
      ),
      NeuraVoiceCommand.openTimeline: NeuraVoiceText(
        ["open timeline"],
        "View your local life timeline.",
      ),
      NeuraVoiceCommand.openNotes: NeuraVoiceText(
        ["open my notes"],
        "View notes you asked Neura to take.",
      ),
      NeuraVoiceCommand.openSettings: NeuraVoiceText(
        ["open settings"],
        "Open Settings.",
      ),
      NeuraVoiceCommand.openVoiceSettings: NeuraVoiceText(
        ["open voice settings"],
        "Open voice and reply-speech settings.",
      ),
      NeuraVoiceCommand.openAccessibility: NeuraVoiceText(
        ["open accessibility"],
        "Open comfort and readability settings.",
      ),
      NeuraVoiceCommand.openThemes: NeuraVoiceText(
        ["open themes"],
        "Open theme and appearance settings.",
      ),
      NeuraVoiceCommand.openPrivacy: NeuraVoiceText(
        ["open privacy"],
        "Open Privacy & Safety settings.",
      ),
      NeuraVoiceCommand.openNotifications: NeuraVoiceText(
        ["open notifications"],
        "Open notification settings without enabling them.",
      ),
      NeuraVoiceCommand.openHelp: NeuraVoiceText(
        ["open help"],
        "Open the Getting Started guide.",
      ),
      NeuraVoiceCommand.guidedSupport: NeuraVoiceText(
        ["help me through this"],
        "Choose a short, local support activity.",
      ),
      NeuraVoiceCommand.removeSelectedContext: NeuraVoiceText(
        ["remove selected context"],
        "Remove the text file selected for the next reply.",
      ),
      NeuraVoiceCommand.excludeMemories: NeuraVoiceText(
        ["exclude memories"],
        "Uncheck memories for the next reply; saved memories stay intact.",
      ),
    },
    NeuraLanguage.es: {
      NeuraVoiceCommand.help: NeuraVoiceText(
        [
          "ayuda de voz",
          "ayuda",
          "qué puedo decir",
          "muéstrame los comandos de voz"
        ],
        "Muestra los comandos de voz.",
      ),
      NeuraVoiceCommand.stopListening: NeuraVoiceText(
        ["deja de escuchar", "para", "detente", "termina la conversación"],
        "Detiene la escucha y la respuesta; pausa las notas sin guardarlas.",
      ),
      NeuraVoiceCommand.stopSpeaking: NeuraVoiceText(
        ["deja de hablar", "cállate", "cancela la respuesta"],
        "Detiene la respuesta y la escucha; pausa las notas sin guardarlas.",
      ),
      NeuraVoiceCommand.muteReplies: NeuraVoiceText(
        ["silencia las respuestas", "silencio", "silencia tus respuestas"],
        "Silencia las respuestas de este chat y detiene la escucha.",
      ),
      NeuraVoiceCommand.unmuteReplies: NeuraVoiceText(
        [
          "activa el sonido de las respuestas",
          "reactiva el sonido de las respuestas"
        ],
        "Activa el sonido de este chat solo si la voz está habilitada en Ajustes.",
      ),
      NeuraVoiceCommand.chooseCompanion: NeuraVoiceText(
        ["elige acompañante", "abre el selector de acompañante"],
        "Abre el selector de acompañante; toca una opción para elegir.",
      ),
      NeuraVoiceCommand.scrollUp: NeuraVoiceText(
        ["sube en el chat", "sube una página"],
        "Sube por los mensajes de este chat.",
      ),
      NeuraVoiceCommand.scrollDown: NeuraVoiceText(
        ["baja en el chat", "baja una página"],
        "Baja por los mensajes de este chat.",
      ),
      NeuraVoiceCommand.scrollToTop: NeuraVoiceText(
        ["ve al primer mensaje", "muestra el primer mensaje"],
        "Muestra los primeros mensajes de este chat.",
      ),
      NeuraVoiceCommand.scrollToBottom: NeuraVoiceText(
        ["ve al último mensaje", "muestra el último mensaje"],
        "Muestra los mensajes más recientes de este chat.",
      ),
      NeuraVoiceCommand.quietMode: NeuraVoiceText(
        ["modo breve", "cambia al modo breve", "modo tranquilo"],
        "Usa respuestas breves; no silencia la voz.",
      ),
      NeuraVoiceCommand.balancedMode: NeuraVoiceText(
        ["modo equilibrado", "cambia al modo equilibrado"],
        "Usa el estilo de conversación habitual.",
      ),
      NeuraVoiceCommand.companionMode: NeuraVoiceText(
        ["modo compañía", "cambia al modo compañía"],
        "Usa un estilo de conversación más cálido.",
      ),
      NeuraVoiceCommand.coachMode: NeuraVoiceText(
        ["modo guía", "cambia al modo guía"],
        "Usa un estilo práctico, centrado en el siguiente paso.",
      ),
      NeuraVoiceCommand.whereAmI: NeuraVoiceText(
        ["dónde estoy", "dónde estamos", "en qué habitación estoy"],
        "Muestra la habitación actual de Neura.",
      ),
      NeuraVoiceCommand.openPenthouse: NeuraVoiceText(
        ["llévame a casa", "abre el ático", "ve al ático"],
        "Va al Penthouse de Neura.",
      ),
      NeuraVoiceCommand.openReflectionBay: NeuraVoiceText(
        ["abre la bahía de reflexión", "llévame a la bahía de reflexión"],
        "Va a Reflection Bay.",
      ),
      NeuraVoiceCommand.openJoyLounge: NeuraVoiceText(
        ["abre el salón de la alegría", "llévame al salón de la alegría"],
        "Va a Joy Lounge.",
      ),
      NeuraVoiceCommand.openMoodDen: NeuraVoiceText(
        [
          "abre el rincón de las emociones",
          "llévame al rincón de las emociones"
        ],
        "Va a Mood Den.",
      ),
      NeuraVoiceCommand.openDreamAtrium: NeuraVoiceText(
        ["abre el atrio de los sueños", "llévame al atrio de los sueños"],
        "Va a Dream Atrium; no abre el diario.",
      ),
      NeuraVoiceCommand.openLegacyVault: NeuraVoiceText(
        ["abre la bóveda del legado", "llévame a la bóveda del legado"],
        "Va a Legacy Vault; no desbloquea ni exporta contenido.",
      ),
      NeuraVoiceCommand.openJournal: NeuraVoiceText(
        ["abre mi diario", "abre el diario"],
        "Abre las propuestas del diario local; guardar sigue siendo una acción aparte.",
      ),
      NeuraVoiceCommand.openMood: NeuraVoiceText(
        ["abre el registro de ánimo", "abre el registro de estado de ánimo"],
        "Abre el formulario de ánimo; toca Guardar para registrarlo.",
      ),
      NeuraVoiceCommand.openMoodHistory: NeuraVoiceText(
        ["abre el historial de ánimo", "muestra mi historial de ánimo"],
        "Muestra los registros de ánimo guardados.",
      ),
      NeuraVoiceCommand.openWeeklyReview: NeuraVoiceText(
        ["abre el resumen semanal", "muestra mi resumen semanal"],
        "Muestra los resúmenes locales; generar uno requiere otra acción.",
      ),
      NeuraVoiceCommand.openDreamJournal: NeuraVoiceText(
        ["abre el diario de sueños", "abre el calendario de sueños"],
        "Muestra el calendario del diario de sueños; no cambia de habitación.",
      ),
      NeuraVoiceCommand.openFocus: NeuraVoiceText(
        ["abre la oficina de concentración", "abre concentración"],
        "Abre Focus Office; elige un modo en pantalla.",
      ),
      NeuraVoiceCommand.openQuests: NeuraVoiceText(
        ["abre mis retos", "muestra mis retos"],
        "Muestra los retos sin marcarlos como completados.",
      ),
      NeuraVoiceCommand.openTimeline: NeuraVoiceText(
        ["abre mi línea de vida", "muestra mi cronología"],
        "Muestra la cronología local sin exportarla.",
      ),
      NeuraVoiceCommand.openNotes: NeuraVoiceText(
        ["abre mis notas", "muestra mis notas"],
        "Muestra las notas que pediste a Neura.",
      ),
      NeuraVoiceCommand.openSettings: NeuraVoiceText(
        ["abre los ajustes", "abre la configuración"],
        "Abre Ajustes sin cambiar opciones.",
      ),
      NeuraVoiceCommand.openVoiceSettings: NeuraVoiceText(
        ["abre los ajustes de voz", "abre la configuración de voz"],
        "Abre las opciones de voz, acento y velocidad sin cambiarlas.",
      ),
      NeuraVoiceCommand.openAccessibility: NeuraVoiceText(
        ["abre accesibilidad", "abre los ajustes de accesibilidad"],
        "Abre las opciones de comodidad y lectura.",
      ),
      NeuraVoiceCommand.openThemes: NeuraVoiceText(
        ["abre los temas", "abre apariencia"],
        "Abre las opciones de apariencia.",
      ),
      NeuraVoiceCommand.openPrivacy: NeuraVoiceText(
        ["abre privacidad", "abre los ajustes de privacidad"],
        "Abre Privacidad y seguridad sin cambiar permisos.",
      ),
      NeuraVoiceCommand.openNotifications: NeuraVoiceText(
        ["abre las notificaciones", "abre los ajustes de notificaciones"],
        "Abre los ajustes de notificaciones sin activarlas.",
      ),
      NeuraVoiceCommand.openHelp: NeuraVoiceText(
        ["abre la guía de inicio", "abre la ayuda"],
        "Abre la guía para empezar.",
      ),
      NeuraVoiceCommand.guidedSupport: NeuraVoiceText(
        ["ayúdame con esto", "necesito un momento", "abre el apoyo guiado"],
        "Abre el apoyo guiado; elige una actividad en pantalla.",
      ),
      NeuraVoiceCommand.removeSelectedContext: NeuraVoiceText(
        ["quita el archivo seleccionado", "quita el contexto seleccionado"],
        "Quita el texto de la próxima respuesta; el archivo no cambia.",
      ),
      NeuraVoiceCommand.excludeMemories: NeuraVoiceText(
        ["no uses recuerdos", "excluye los recuerdos"],
        "Excluye los recuerdos de la próxima respuesta; no los borra ni cambia mensajes anteriores.",
      ),
    },
    NeuraLanguage.it: {
      NeuraVoiceCommand.help: NeuraVoiceText(
        ["aiuto vocale", "aiuto", "cosa posso dire", "mostra i comandi vocali"],
        "Mostra i comandi vocali.",
      ),
      NeuraVoiceCommand.stopListening: NeuraVoiceText(
        ["smetti di ascoltare", "basta", "fermati", "termina la conversazione"],
        "Interrompe ascolto e risposta; mette in pausa gli appunti senza salvarli.",
      ),
      NeuraVoiceCommand.stopSpeaking: NeuraVoiceText(
        ["smetti di parlare", "annulla la risposta"],
        "Interrompe risposta e ascolto; mette in pausa gli appunti senza salvarli.",
      ),
      NeuraVoiceCommand.muteReplies: NeuraVoiceText(
        ["silenzia le risposte", "silenzio"],
        "Disattiva l'audio delle risposte in questa chat e interrompe l'ascolto.",
      ),
      NeuraVoiceCommand.unmuteReplies: NeuraVoiceText(
        ["riattiva l'audio delle risposte", "riattiva le risposte vocali"],
        "Riattiva l'audio della chat solo se la voce è abilitata nelle impostazioni.",
      ),
      NeuraVoiceCommand.chooseCompanion: NeuraVoiceText(
        ["scegli un compagno", "apri il selettore dei compagni"],
        "Apre il selettore; tocca una scelta per confermare.",
      ),
      NeuraVoiceCommand.scrollUp: NeuraVoiceText(
        ["scorri verso l'alto", "sali di una pagina"],
        "Scorre verso l'alto in questa chat.",
      ),
      NeuraVoiceCommand.scrollDown: NeuraVoiceText(
        ["scorri verso il basso", "scendi di una pagina"],
        "Scorre verso il basso in questa chat.",
      ),
      NeuraVoiceCommand.scrollToTop: NeuraVoiceText(
        ["vai al primo messaggio", "mostra il primo messaggio"],
        "Mostra i primi messaggi della chat.",
      ),
      NeuraVoiceCommand.scrollToBottom: NeuraVoiceText(
        ["vai all'ultimo messaggio", "mostra l'ultimo messaggio"],
        "Mostra i messaggi più recenti della chat.",
      ),
      NeuraVoiceCommand.quietMode: NeuraVoiceText(
        ["modalità breve", "passa alla modalità breve", "modalità tranquilla"],
        "Usa risposte brevi; non disattiva la voce.",
      ),
      NeuraVoiceCommand.balancedMode: NeuraVoiceText(
        ["modalità equilibrata", "passa alla modalità equilibrata"],
        "Usa lo stile di conversazione abituale.",
      ),
      NeuraVoiceCommand.companionMode: NeuraVoiceText(
        ["modalità compagnia", "passa alla modalità compagnia"],
        "Usa uno stile di conversazione più caloroso.",
      ),
      NeuraVoiceCommand.coachMode: NeuraVoiceText(
        ["modalità guida", "passa alla modalità guida"],
        "Usa uno stile pratico, orientato al prossimo passo.",
      ),
      NeuraVoiceCommand.whereAmI: NeuraVoiceText(
        ["dove sono", "dove siamo", "in quale stanza sono"],
        "Mostra la stanza attuale di Neura.",
      ),
      NeuraVoiceCommand.openPenthouse: NeuraVoiceText(
        ["portami a casa", "apri l'attico", "vai all'attico"],
        "Va al Penthouse di Neura.",
      ),
      NeuraVoiceCommand.openReflectionBay: NeuraVoiceText(
        [
          "apri la baia della riflessione",
          "portami alla baia della riflessione"
        ],
        "Va a Reflection Bay.",
      ),
      NeuraVoiceCommand.openJoyLounge: NeuraVoiceText(
        ["apri il salotto della gioia", "portami al salotto della gioia"],
        "Va a Joy Lounge.",
      ),
      NeuraVoiceCommand.openMoodDen: NeuraVoiceText(
        ["apri il rifugio delle emozioni", "portami al rifugio delle emozioni"],
        "Va a Mood Den.",
      ),
      NeuraVoiceCommand.openDreamAtrium: NeuraVoiceText(
        ["apri l'atrio dei sogni", "portami all'atrio dei sogni"],
        "Va a Dream Atrium; non apre il diario.",
      ),
      NeuraVoiceCommand.openLegacyVault: NeuraVoiceText(
        ["apri l'archivio dei ricordi", "portami all'archivio dei ricordi"],
        "Va a Legacy Vault; non sblocca né esporta contenuti.",
      ),
      NeuraVoiceCommand.openJournal: NeuraVoiceText(
        ["apri il mio diario", "apri il diario"],
        "Apre gli spunti del diario locale; salvare resta un'azione separata.",
      ),
      NeuraVoiceCommand.openMood: NeuraVoiceText(
        ["apri il registro dell'umore", "apri il check-in dell'umore"],
        "Apre il modulo dell'umore; tocca Salva per registrarlo.",
      ),
      NeuraVoiceCommand.openMoodHistory: NeuraVoiceText(
        ["apri la cronologia dell'umore", "mostra la cronologia dell'umore"],
        "Mostra le registrazioni dell'umore salvate.",
      ),
      NeuraVoiceCommand.openWeeklyReview: NeuraVoiceText(
        ["apri il riepilogo settimanale", "mostra il riepilogo settimanale"],
        "Mostra i riepiloghi locali; crearne uno richiede un'altra azione.",
      ),
      NeuraVoiceCommand.openDreamJournal: NeuraVoiceText(
        ["apri il diario dei sogni", "apri il calendario dei sogni"],
        "Mostra il calendario dei sogni; non cambia stanza.",
      ),
      NeuraVoiceCommand.openFocus: NeuraVoiceText(
        ["apri l'ufficio della concentrazione", "apri concentrazione"],
        "Apre Focus Office; scegli una modalità sullo schermo.",
      ),
      NeuraVoiceCommand.openQuests: NeuraVoiceText(
        ["apri le mie sfide", "mostra le mie sfide"],
        "Mostra le sfide senza segnarle come completate.",
      ),
      NeuraVoiceCommand.openTimeline: NeuraVoiceText(
        ["apri la cronologia della mia vita", "mostra la mia cronologia"],
        "Mostra la cronologia locale senza esportarla.",
      ),
      NeuraVoiceCommand.openNotes: NeuraVoiceText(
        ["apri i miei appunti", "mostra i miei appunti"],
        "Mostra gli appunti che hai chiesto a Neura.",
      ),
      NeuraVoiceCommand.openSettings: NeuraVoiceText(
        ["apri le impostazioni", "apri impostazioni"],
        "Apre le impostazioni senza modificarle.",
      ),
      NeuraVoiceCommand.openVoiceSettings: NeuraVoiceText(
        ["apri le impostazioni vocali", "apri le impostazioni della voce"],
        "Apre le opzioni di voce, accento e velocità senza modificarle.",
      ),
      NeuraVoiceCommand.openAccessibility: NeuraVoiceText(
        ["apri accessibilità", "apri le impostazioni di accessibilità"],
        "Apre le opzioni di comfort e leggibilità.",
      ),
      NeuraVoiceCommand.openThemes: NeuraVoiceText(
        ["apri i temi", "apri l'aspetto"],
        "Apre le opzioni di aspetto.",
      ),
      NeuraVoiceCommand.openPrivacy: NeuraVoiceText(
        ["apri la privacy", "apri le impostazioni di privacy"],
        "Apre Privacy e sicurezza senza cambiare i permessi.",
      ),
      NeuraVoiceCommand.openNotifications: NeuraVoiceText(
        ["apri le notifiche", "apri le impostazioni delle notifiche"],
        "Apre le impostazioni delle notifiche senza attivarle.",
      ),
      NeuraVoiceCommand.openHelp: NeuraVoiceText(
        ["apri la guida introduttiva", "apri la guida"],
        "Apre la guida per iniziare.",
      ),
      NeuraVoiceCommand.guidedSupport: NeuraVoiceText(
        [
          "aiutami ad affrontare questo",
          "ho bisogno di un momento",
          "apri il supporto guidato"
        ],
        "Apre il supporto guidato; scegli un'attività sullo schermo.",
      ),
      NeuraVoiceCommand.removeSelectedContext: NeuraVoiceText(
        ["rimuovi il file selezionato", "rimuovi il contesto selezionato"],
        "Esclude il testo dalla prossima risposta; il file resta invariato.",
      ),
      NeuraVoiceCommand.excludeMemories: NeuraVoiceText(
        ["non usare i ricordi", "escludi i ricordi"],
        "Esclude i ricordi dalla prossima risposta; non li elimina né modifica i messaggi precedenti.",
      ),
    },
    NeuraLanguage.de: {
      NeuraVoiceCommand.help: NeuraVoiceText(
        [
          "sprachhilfe",
          "hilfe",
          "was kann ich sagen",
          "zeige die sprachbefehle"
        ],
        "Zeigt die Sprachbefehle an.",
      ),
      NeuraVoiceCommand.stopListening: NeuraVoiceText(
        [
          "hör auf zuzuhören",
          "stopp",
          "hör auf",
          "beende das gespräch",
          "hoer auf zuzuhoeren"
        ],
        "Beendet Zuhören und Antwort; pausiert Notizen, ohne sie zu speichern.",
      ),
      NeuraVoiceCommand.stopSpeaking: NeuraVoiceText(
        ["hör auf zu reden", "brich die antwort ab", "hoer auf zu reden"],
        "Beendet Antwort und Zuhören; pausiert Notizen, ohne sie zu speichern.",
      ),
      NeuraVoiceCommand.muteReplies: NeuraVoiceText(
        ["schalte die antworten stumm", "stumm"],
        "Schaltet Antworten in diesem Chat stumm und beendet das Zuhören.",
      ),
      NeuraVoiceCommand.unmuteReplies: NeuraVoiceText(
        ["schalte die antworten wieder ein", "hebe die stummschaltung auf"],
        "Schaltet den Chat-Ton nur ein, wenn Sprachantworten in den Einstellungen erlaubt sind.",
      ),
      NeuraVoiceCommand.chooseCompanion: NeuraVoiceText(
        ["wähle einen begleiter", "öffne die begleiterauswahl"],
        "Öffnet die Begleiterauswahl; tippe auf eine Auswahl.",
      ),
      NeuraVoiceCommand.scrollUp: NeuraVoiceText(
        ["scrolle nach oben", "eine seite nach oben"],
        "Blättert in diesem Chat nach oben.",
      ),
      NeuraVoiceCommand.scrollDown: NeuraVoiceText(
        ["scrolle nach unten", "eine seite nach unten"],
        "Blättert in diesem Chat nach unten.",
      ),
      NeuraVoiceCommand.scrollToTop: NeuraVoiceText(
        ["gehe zur ersten nachricht", "zeige die erste nachricht"],
        "Zeigt die ersten Nachrichten im Chat.",
      ),
      NeuraVoiceCommand.scrollToBottom: NeuraVoiceText(
        ["gehe zur letzten nachricht", "zeige die letzte nachricht"],
        "Zeigt die neuesten Nachrichten im Chat.",
      ),
      NeuraVoiceCommand.quietMode: NeuraVoiceText(
        ["kurzer modus", "wechsle in den kurzen modus", "ruhiger modus"],
        "Verwendet kurze Antworten; schaltet die Stimme nicht stumm.",
      ),
      NeuraVoiceCommand.balancedMode: NeuraVoiceText(
        ["ausgewogener modus", "wechsle in den ausgewogenen modus"],
        "Verwendet den üblichen Gesprächsstil.",
      ),
      NeuraVoiceCommand.companionMode: NeuraVoiceText(
        ["begleitmodus", "wechsle in den begleitmodus"],
        "Verwendet einen wärmeren Gesprächsstil.",
      ),
      NeuraVoiceCommand.coachMode: NeuraVoiceText(
        ["coach-modus", "wechsle in den coach-modus", "coach modus"],
        "Verwendet einen praktischen Stil mit nächsten Schritten.",
      ),
      NeuraVoiceCommand.whereAmI: NeuraVoiceText(
        ["wo bin ich", "wo sind wir", "in welchem raum bin ich"],
        "Zeigt Neuras aktuellen Raum an.",
      ),
      NeuraVoiceCommand.openPenthouse: NeuraVoiceText(
        ["bring mich nach hause", "öffne das penthouse", "gehe nach hause"],
        "Wechselt zu Neuras Penthouse.",
      ),
      NeuraVoiceCommand.openReflectionBay: NeuraVoiceText(
        ["öffne die bucht der reflexion", "bring mich zur bucht der reflexion"],
        "Wechselt zu Reflection Bay.",
      ),
      NeuraVoiceCommand.openJoyLounge: NeuraVoiceText(
        ["öffne die lounge der freude", "bring mich zur lounge der freude"],
        "Wechselt zu Joy Lounge.",
      ),
      NeuraVoiceCommand.openMoodDen: NeuraVoiceText(
        ["öffne den raum der gefühle", "bring mich zum raum der gefühle"],
        "Wechselt zu Mood Den.",
      ),
      NeuraVoiceCommand.openDreamAtrium: NeuraVoiceText(
        ["öffne das atrium der träume", "bring mich zum atrium der träume"],
        "Wechselt zu Dream Atrium; öffnet kein Tagebuch.",
      ),
      NeuraVoiceCommand.openLegacyVault: NeuraVoiceText(
        [
          "öffne den tresor des vermächtnisses",
          "bring mich zum tresor des vermächtnisses"
        ],
        "Wechselt zu Legacy Vault; entsperrt und exportiert keine Inhalte.",
      ),
      NeuraVoiceCommand.openJournal: NeuraVoiceText(
        ["öffne mein tagebuch", "öffne das tagebuch"],
        "Öffnet lokale Tagebuchimpulse; Speichern bleibt eine eigene Aktion.",
      ),
      NeuraVoiceCommand.openMood: NeuraVoiceText(
        ["öffne den stimmungseintrag", "öffne den stimmungscheck"],
        "Öffnet das Stimmungsformular; tippe zum Erfassen auf Speichern.",
      ),
      NeuraVoiceCommand.openMoodHistory: NeuraVoiceText(
        ["öffne den stimmungsverlauf", "zeige meinen stimmungsverlauf"],
        "Zeigt gespeicherte Stimmungseinträge an.",
      ),
      NeuraVoiceCommand.openWeeklyReview: NeuraVoiceText(
        ["öffne den wochenrückblick", "zeige meinen wochenrückblick"],
        "Zeigt lokale Rückblicke; Erstellen erfordert eine eigene Aktion.",
      ),
      NeuraVoiceCommand.openDreamJournal: NeuraVoiceText(
        ["öffne das traumtagebuch", "öffne den traumkalender"],
        "Zeigt den Traumkalender; wechselt nicht den Raum.",
      ),
      NeuraVoiceCommand.openFocus: NeuraVoiceText(
        ["öffne das fokusbüro", "öffne fokus"],
        "Öffnet Focus Office; wähle einen Modus auf dem Bildschirm.",
      ),
      NeuraVoiceCommand.openQuests: NeuraVoiceText(
        ["öffne meine aufgaben", "zeige meine aufgaben"],
        "Zeigt Aufgaben, ohne sie als erledigt zu markieren.",
      ),
      NeuraVoiceCommand.openTimeline: NeuraVoiceText(
        ["öffne meine lebenszeitleiste", "zeige meine lebenszeitleiste"],
        "Zeigt die lokale Zeitleiste, ohne sie zu exportieren.",
      ),
      NeuraVoiceCommand.openNotes: NeuraVoiceText(
        ["öffne meine notizen", "zeige meine notizen"],
        "Zeigt die Notizen, um die du Neura gebeten hast.",
      ),
      NeuraVoiceCommand.openSettings: NeuraVoiceText(
        ["öffne die einstellungen", "öffne einstellungen"],
        "Öffnet Einstellungen, ohne sie zu ändern.",
      ),
      NeuraVoiceCommand.openVoiceSettings: NeuraVoiceText(
        ["öffne die spracheinstellungen", "öffne die stimmeinstellungen"],
        "Öffnet Stimme, Akzent und Sprechtempo, ohne sie zu ändern.",
      ),
      NeuraVoiceCommand.openAccessibility: NeuraVoiceText(
        ["öffne barrierefreiheit", "öffne die barrierefreiheitseinstellungen"],
        "Öffnet Einstellungen für Komfort und Lesbarkeit.",
      ),
      NeuraVoiceCommand.openThemes: NeuraVoiceText(
        ["öffne die designs", "öffne das erscheinungsbild"],
        "Öffnet das Erscheinungsbild.",
      ),
      NeuraVoiceCommand.openPrivacy: NeuraVoiceText(
        ["öffne den datenschutz", "öffne die datenschutzeinstellungen"],
        "Öffnet Datenschutz und Sicherheit, ohne Berechtigungen zu ändern.",
      ),
      NeuraVoiceCommand.openNotifications: NeuraVoiceText(
        [
          "öffne die benachrichtigungen",
          "öffne die benachrichtigungseinstellungen"
        ],
        "Öffnet Benachrichtigungseinstellungen, ohne sie einzuschalten.",
      ),
      NeuraVoiceCommand.openHelp: NeuraVoiceText(
        ["öffne die einführung", "öffne die hilfe"],
        "Öffnet die Anleitung für den Einstieg.",
      ),
      NeuraVoiceCommand.guidedSupport: NeuraVoiceText(
        [
          "hilf mir dabei",
          "ich brauche einen moment",
          "öffne die begleitete unterstützung"
        ],
        "Öffnet begleitete Unterstützung; wähle eine Aktivität auf dem Bildschirm.",
      ),
      NeuraVoiceCommand.removeSelectedContext: NeuraVoiceText(
        ["entferne die ausgewählte datei", "entferne den ausgewählten kontext"],
        "Entfernt den Text aus der nächsten Antwort; die Datei bleibt unverändert.",
      ),
      NeuraVoiceCommand.excludeMemories: NeuraVoiceText(
        ["verwende keine erinnerungen", "schließe erinnerungen aus"],
        "Schließt Erinnerungen für die nächste Antwort aus; löscht sie nicht und ändert keine früheren Nachrichten.",
      ),
    },
    NeuraLanguage.fr: {
      NeuraVoiceCommand.help: NeuraVoiceText(
        [
          "aide vocale",
          "aide",
          "que puis-je dire",
          "montre les commandes vocales"
        ],
        "Affiche les commandes vocales.",
      ),
      NeuraVoiceCommand.stopListening: NeuraVoiceText(
        [
          "arrête d'écouter",
          "arrête",
          "arrete d'ecouter",
          "termine la conversation"
        ],
        "Arrête l'écoute et la réponse ; met les notes en pause sans les enregistrer.",
      ),
      NeuraVoiceCommand.stopSpeaking: NeuraVoiceText(
        ["arrête de parler", "annule la réponse", "arrete de parler"],
        "Arrête la réponse et l'écoute ; met les notes en pause sans les enregistrer.",
      ),
      NeuraVoiceCommand.muteReplies: NeuraVoiceText(
        ["coupe le son des réponses", "silence"],
        "Coupe le son des réponses de ce chat et arrête l'écoute.",
      ),
      NeuraVoiceCommand.unmuteReplies: NeuraVoiceText(
        ["rétablis le son des réponses", "remets le son des réponses"],
        "Rétablit le son du chat seulement si la voix est activée dans les réglages.",
      ),
      NeuraVoiceCommand.chooseCompanion: NeuraVoiceText(
        ["choisis un compagnon", "ouvre le sélecteur de compagnon"],
        "Ouvre le sélecteur ; touche une option pour choisir.",
      ),
      NeuraVoiceCommand.scrollUp: NeuraVoiceText(
        ["fais défiler vers le haut", "monte d'une page"],
        "Remonte dans ce chat.",
      ),
      NeuraVoiceCommand.scrollDown: NeuraVoiceText(
        ["fais défiler vers le bas", "descends d'une page"],
        "Descend dans ce chat.",
      ),
      NeuraVoiceCommand.scrollToTop: NeuraVoiceText(
        ["va au premier message", "montre le premier message"],
        "Affiche les premiers messages du chat.",
      ),
      NeuraVoiceCommand.scrollToBottom: NeuraVoiceText(
        ["va au dernier message", "montre le dernier message"],
        "Affiche les messages les plus récents.",
      ),
      NeuraVoiceCommand.quietMode: NeuraVoiceText(
        ["mode bref", "passe en mode bref", "mode calme"],
        "Utilise des réponses brèves ; ne coupe pas la voix.",
      ),
      NeuraVoiceCommand.balancedMode: NeuraVoiceText(
        ["mode équilibré", "passe en mode équilibré"],
        "Utilise le style de conversation habituel.",
      ),
      NeuraVoiceCommand.companionMode: NeuraVoiceText(
        ["mode compagnon", "passe en mode compagnon"],
        "Utilise un style de conversation plus chaleureux.",
      ),
      NeuraVoiceCommand.coachMode: NeuraVoiceText(
        ["mode conseil", "passe en mode conseil"],
        "Utilise un style pratique, centré sur la prochaine étape.",
      ),
      NeuraVoiceCommand.whereAmI: NeuraVoiceText(
        ["où suis-je", "où sommes-nous", "dans quelle pièce suis-je"],
        "Affiche la pièce actuelle de Neura.",
      ),
      NeuraVoiceCommand.openPenthouse: NeuraVoiceText(
        [
          "ramène-moi à la maison",
          "ramène moi à la maison",
          "ouvre le penthouse"
        ],
        "Va au Penthouse de Neura.",
      ),
      NeuraVoiceCommand.openReflectionBay: NeuraVoiceText(
        ["ouvre la baie de réflexion", "emmène-moi à la baie de réflexion"],
        "Va à Reflection Bay.",
      ),
      NeuraVoiceCommand.openJoyLounge: NeuraVoiceText(
        ["ouvre le salon de la joie", "emmène-moi au salon de la joie"],
        "Va à Joy Lounge.",
      ),
      NeuraVoiceCommand.openMoodDen: NeuraVoiceText(
        ["ouvre le refuge des émotions", "emmène-moi au refuge des émotions"],
        "Va à Mood Den.",
      ),
      NeuraVoiceCommand.openDreamAtrium: NeuraVoiceText(
        ["ouvre l'atrium des rêves", "emmène-moi à l'atrium des rêves"],
        "Va à Dream Atrium ; n'ouvre pas le journal.",
      ),
      NeuraVoiceCommand.openLegacyVault: NeuraVoiceText(
        ["ouvre le coffre du patrimoine", "emmène-moi au coffre du patrimoine"],
        "Va à Legacy Vault ; ne déverrouille et n'exporte aucun contenu.",
      ),
      NeuraVoiceCommand.openJournal: NeuraVoiceText(
        ["ouvre mon journal", "ouvre le journal"],
        "Ouvre les propositions du journal local ; enregistrer reste une action distincte.",
      ),
      NeuraVoiceCommand.openMood: NeuraVoiceText(
        ["ouvre le bilan d'humeur", "ouvre le suivi d'humeur"],
        "Ouvre le formulaire d'humeur ; touche Enregistrer pour le conserver.",
      ),
      NeuraVoiceCommand.openMoodHistory: NeuraVoiceText(
        ["ouvre l'historique d'humeur", "montre mon historique d'humeur"],
        "Affiche les bilans d'humeur enregistrés.",
      ),
      NeuraVoiceCommand.openWeeklyReview: NeuraVoiceText(
        ["ouvre le bilan hebdomadaire", "montre mon bilan hebdomadaire"],
        "Affiche les bilans locaux ; en créer un demande une autre action.",
      ),
      NeuraVoiceCommand.openDreamJournal: NeuraVoiceText(
        ["ouvre le journal des rêves", "ouvre le calendrier des rêves"],
        "Affiche le calendrier des rêves ; ne change pas de pièce.",
      ),
      NeuraVoiceCommand.openFocus: NeuraVoiceText(
        ["ouvre le bureau de concentration", "ouvre concentration"],
        "Ouvre Focus Office ; choisis un mode à l'écran.",
      ),
      NeuraVoiceCommand.openQuests: NeuraVoiceText(
        ["ouvre mes défis", "montre mes défis"],
        "Affiche les défis sans les marquer comme terminés.",
      ),
      NeuraVoiceCommand.openTimeline: NeuraVoiceText(
        ["ouvre ma chronologie de vie", "montre ma chronologie"],
        "Affiche la chronologie locale sans l'exporter.",
      ),
      NeuraVoiceCommand.openNotes: NeuraVoiceText(
        ["ouvre mes notes", "montre mes notes"],
        "Affiche les notes que tu as demandées à Neura.",
      ),
      NeuraVoiceCommand.openSettings: NeuraVoiceText(
        ["ouvre les réglages", "ouvre les paramètres"],
        "Ouvre les réglages sans les modifier.",
      ),
      NeuraVoiceCommand.openVoiceSettings: NeuraVoiceText(
        ["ouvre les réglages de la voix", "ouvre les paramètres vocaux"],
        "Ouvre les options de voix, d'accent et de vitesse sans les modifier.",
      ),
      NeuraVoiceCommand.openAccessibility: NeuraVoiceText(
        ["ouvre l'accessibilité", "ouvre les réglages d'accessibilité"],
        "Ouvre les options de confort et de lisibilité.",
      ),
      NeuraVoiceCommand.openThemes: NeuraVoiceText(
        ["ouvre les thèmes", "ouvre l'apparence"],
        "Ouvre les options d'apparence.",
      ),
      NeuraVoiceCommand.openPrivacy: NeuraVoiceText(
        ["ouvre la confidentialité", "ouvre les réglages de confidentialité"],
        "Ouvre Confidentialité et sécurité sans changer les autorisations.",
      ),
      NeuraVoiceCommand.openNotifications: NeuraVoiceText(
        ["ouvre les notifications", "ouvre les réglages des notifications"],
        "Ouvre les réglages des notifications sans les activer.",
      ),
      NeuraVoiceCommand.openHelp: NeuraVoiceText(
        ["ouvre le guide de démarrage", "ouvre l'aide"],
        "Ouvre le guide pour commencer.",
      ),
      NeuraVoiceCommand.guidedSupport: NeuraVoiceText(
        [
          "aide-moi à traverser ça",
          "j'ai besoin d'un moment",
          "ouvre le soutien guidé"
        ],
        "Ouvre le soutien guidé ; choisis une activité à l'écran.",
      ),
      NeuraVoiceCommand.removeSelectedContext: NeuraVoiceText(
        ["retire le fichier sélectionné", "retire le contexte sélectionné"],
        "Retire le texte de la prochaine réponse ; le fichier reste intact.",
      ),
      NeuraVoiceCommand.excludeMemories: NeuraVoiceText(
        ["n'utilise pas les souvenirs", "exclus les souvenirs"],
        "Exclut les souvenirs de la prochaine réponse ; ne les efface pas et ne change pas les messages précédents.",
      ),
    },
  };
}
