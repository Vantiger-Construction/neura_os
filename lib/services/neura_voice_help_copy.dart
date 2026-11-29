import 'neura_language.dart';
import 'neura_voice_command.dart';

final class NeuraVoiceHelpCopy {
  const NeuraVoiceHelpCopy({
    required this.title,
    required this.languageLabel,
    required this.intro,
    required this.safety,
    required this.notesTitle,
    required this.noteOne,
    required this.noteOneDescription,
    required this.noteStart,
    required this.noteStartDescription,
    required this.languages,
    required this.groups,
  });
  final String title;
  final String languageLabel;
  final String intro;
  final String safety;
  final String notesTitle;
  final String noteOne;
  final String noteOneDescription;
  final String noteStart;
  final String noteStartDescription;
  final String languages;
  final List<String> groups;
  String group(NeuraVoiceCommandGroup value) => groups[value.index];

  static NeuraVoiceHelpCopy of(NeuraLanguage language) => _copies[language]!;
  static const _copies = <NeuraLanguage, NeuraVoiceHelpCopy>{
    NeuraLanguage.en: NeuraVoiceHelpCopy(
      title: "Voice commands",
      languageLabel: "Help language",
      intro:
          "Tap the chat mic, then say “Neura” followed by one complete command. These controls run on this device. Each command ends listening; tap the mic again to continue. Help language does not change your listening language, voice, accent or speaking speed.",
      safety:
          "Commands cannot approve cloud requests, save journal entries, unlock private content, enable devices or turn on background listening. Safe Mode keeps the microphone off. Stop is acted on when a complete addressed command is recognized; the on-screen Stop control remains available.",
      notesTitle: "Notes",
      noteOne: "Neura, take a note: water the fictional plant",
      noteOneDescription:
          "An explicit one-note request uses the existing local note workflow and its checks.",
      noteStart: "Neura, start taking notes",
      noteStartDescription:
          "Requires the existing on-screen confirmation that everyone nearby knows. “Neura, stop taking notes” stops and saves. General Stop or Mute pauses notes without saving; Save and Discard remain on screen. Pause notes before using other controls.",
      languages:
          "English, Español, Italiano, Deutsch, Français. Recognition still needs an installed local engine for the listening language. Missing support is reported; it does not enable cloud processing.",
      groups: [
        "Chat controls",
        "Conversation style",
        "Neura rooms",
        "Open a screen",
        "Next reply context"
      ],
    ),
    NeuraLanguage.es: NeuraVoiceHelpCopy(
      title: "Comandos de voz",
      languageLabel: "Idioma de la ayuda",
      intro:
          "Toca el micrófono del chat y di «Neura» seguido de un solo comando completo. Estos controles funcionan en este dispositivo. Cada comando termina la escucha; toca el micrófono para continuar. El idioma de la ayuda no cambia el idioma de escucha, la voz, el acento ni la velocidad.",
      safety:
          "Los comandos no pueden aprobar solicitudes a la nube, guardar entradas del diario, desbloquear contenido privado, activar dispositivos ni iniciar escucha en segundo plano. El modo seguro mantiene el micrófono apagado. La orden de parar actúa al reconocerse el comando completo dirigido a Neura; el botón de detener sigue disponible.",
      notesTitle: "Notas",
      noteOne: "Neura, toma nota: regar la planta ficticia",
      noteOneDescription:
          "Una petición explícita de una nota usa el proceso local existente y sus comprobaciones.",
      noteStart: "Neura, empieza a tomar notas",
      noteStartDescription:
          "Requiere confirmar en pantalla que todos los presentes lo saben. «Neura, deja de tomar notas» detiene y guarda. Una orden general de parar o silenciar pausa las notas sin guardarlas; Guardar y Descartar siguen en pantalla. Pausa las notas antes de usar otros controles.",
      languages:
          "English, Español, Italiano, Deutsch, Français. El reconocimiento necesita un motor local instalado para el idioma de escucha. Si falta, se indica; no se activa la nube.",
      groups: [
        "Controles del chat",
        "Estilo de conversación",
        "Habitaciones de Neura",
        "Abrir una pantalla",
        "Contexto de la próxima respuesta"
      ],
    ),
    NeuraLanguage.it: NeuraVoiceHelpCopy(
      title: "Comandi vocali",
      languageLabel: "Lingua dell'aiuto",
      intro:
          "Tocca il microfono della chat e di’ «Neura» seguito da un solo comando completo. Questi controlli funzionano sul dispositivo. Ogni comando termina l’ascolto; tocca il microfono per continuare. La lingua dell’aiuto non cambia lingua di ascolto, voce, accento o velocità.",
      safety:
          "I comandi non possono approvare richieste al cloud, salvare pagine del diario, sbloccare contenuti privati, attivare dispositivi o avviare l’ascolto in background. La modalità sicura tiene il microfono spento. Lo stop agisce quando viene riconosciuto il comando completo rivolto a Neura; il pulsante di arresto resta disponibile.",
      notesTitle: "Appunti",
      noteOne: "Neura, prendi nota: annaffiare la pianta immaginaria",
      noteOneDescription:
          "Una richiesta esplicita di un appunto usa il processo locale esistente e i suoi controlli.",
      noteStart: "Neura, inizia a prendere appunti",
      noteStartDescription:
          "Richiede la conferma sullo schermo che tutti i presenti ne siano informati. «Neura, smetti di prendere appunti» interrompe e salva. Un comando generale di stop o silenziamento mette gli appunti in pausa senza salvarli; Salva e Scarta restano disponibili. Metti in pausa gli appunti prima di usare altri controlli.",
      languages:
          "English, Español, Italiano, Deutsch, Français. Il riconoscimento richiede un motore locale installato per la lingua di ascolto. Il supporto mancante viene segnalato; non si attiva il cloud.",
      groups: [
        "Controlli della chat",
        "Stile di conversazione",
        "Stanze di Neura",
        "Apri una schermata",
        "Contesto della prossima risposta"
      ],
    ),
    NeuraLanguage.de: NeuraVoiceHelpCopy(
      title: "Sprachbefehle",
      languageLabel: "Sprache der Hilfe",
      intro:
          "Tippe auf das Chat-Mikrofon und sage „Neura“, gefolgt von einem vollständigen Befehl. Diese Befehle laufen auf diesem Gerät. Jeder Befehl beendet das Zuhören; tippe zum Fortfahren erneut auf das Mikrofon. Die Hilfesprache ändert weder Erkennungssprache noch Stimme, Akzent oder Sprechtempo.",
      safety:
          "Befehle können keine Cloud-Anfragen genehmigen, Tagebucheinträge speichern, private Inhalte entsperren, Geräte aktivieren oder Hintergrundaufnahme einschalten. Im sicheren Modus bleibt das Mikrofon aus. Stopp wirkt, sobald ein vollständiger, an Neura gerichteter Befehl erkannt wurde; die Stopp-Schaltfläche bleibt verfügbar.",
      notesTitle: "Notizen",
      noteOne: "Neura, notiere: die erfundene Pflanze gießen",
      noteOneDescription:
          "Eine ausdrückliche Bitte um eine einzelne Notiz nutzt den bestehenden lokalen Ablauf mit seinen Prüfungen.",
      noteStart: "Neura, fang an mitzuschreiben",
      noteStartDescription:
          "Erfordert die Bestätigung auf dem Bildschirm, dass alle Anwesenden Bescheid wissen. „Neura, hör auf mitzuschreiben“ beendet und speichert. Allgemeines Stopp oder Stummschalten pausiert Notizen ohne Speichern; Speichern und Verwerfen bleiben verfügbar. Pausiere Notizen vor anderen Befehlen.",
      languages:
          "English, Español, Italiano, Deutsch, Français. Die Erkennung braucht eine installierte lokale Engine für die Erkennungssprache. Fehlende Unterstützung wird gemeldet; die Cloud wird nicht aktiviert.",
      groups: [
        "Chat-Steuerung",
        "Gesprächsstil",
        "Neuras Räume",
        "Bildschirm öffnen",
        "Kontext der nächsten Antwort"
      ],
    ),
    NeuraLanguage.fr: NeuraVoiceHelpCopy(
      title: "Commandes vocales",
      languageLabel: "Langue de l'aide",
      intro:
          "Touche le micro du chat, puis dis « Neura » suivi d’une seule commande complète. Ces commandes fonctionnent sur cet appareil. Chaque commande arrête l’écoute ; touche le micro pour continuer. La langue de l’aide ne change ni la langue d’écoute, ni la voix, l’accent ou la vitesse.",
      safety:
          "Les commandes ne peuvent pas approuver les requêtes au cloud, enregistrer le journal, déverrouiller des contenus privés, activer des appareils ou lancer l’écoute en arrière-plan. Le mode sans échec garde le micro éteint. L’arrêt agit quand la commande complète adressée à Neura est reconnue ; le bouton d’arrêt reste disponible.",
      notesTitle: "Notes",
      noteOne: "Neura, prends note : arroser la plante imaginaire",
      noteOneDescription:
          "Une demande explicite de note unique utilise le processus local existant et ses vérifications.",
      noteStart: "Neura, commence à prendre des notes",
      noteStartDescription:
          "Demande la confirmation à l’écran que toutes les personnes présentes sont au courant. « Neura, arrête de prendre des notes » arrête et enregistre. Un arrêt général ou la coupure du son met les notes en pause sans les enregistrer ; Enregistrer et Abandonner restent disponibles. Mets les notes en pause avant les autres commandes.",
      languages:
          "English, Español, Italiano, Deutsch, Français. La reconnaissance nécessite un moteur local installé pour la langue d’écoute. Toute absence est signalée ; le cloud n’est pas activé.",
      groups: [
        "Commandes du chat",
        "Style de conversation",
        "Pièces de Neura",
        "Ouvrir un écran",
        "Contexte de la prochaine réponse"
      ],
    ),
  };
}
