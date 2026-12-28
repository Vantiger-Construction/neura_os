import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_note_command.dart';
import 'package:neuro_companion/services/neura_voice_command.dart';
import 'package:neuro_companion/services/neura_voice_help_copy.dart';

void main() {
  const compoundSuffix = {
    NeuraLanguage.en: ' and send it',
    NeuraLanguage.es: ' y envíalo',
    NeuraLanguage.it: ' e invialo',
    NeuraLanguage.de: ' und sende es',
    NeuraLanguage.fr: ' et envoie-le',
  };
  const polite = {
    NeuraLanguage.en: 'please',
    NeuraLanguage.es: 'por favor',
    NeuraLanguage.it: 'per favore',
    NeuraLanguage.de: 'bitte',
    NeuraLanguage.fr: "s'il te plaît",
  };
  test('exactly the existing 40 controls in all five languages', () {
    expect(NeuraVoiceCommand.values, hasLength(40));
    expect(
        NeuraVoiceLexicon.entries.keys, unorderedEquals(NeuraLanguage.values));
    for (final language in NeuraLanguage.values) {
      expect(NeuraVoiceLexicon.entries[language]!.keys,
          unorderedEquals(NeuraVoiceCommand.values));
      final copy = NeuraVoiceHelpCopy.of(language);
      expect(copy.groups, hasLength(NeuraVoiceCommandGroup.values.length));
      expect(copy.title, isNotEmpty);
      expect(copy.safety, isNotEmpty);
    }
  });

  for (final language in NeuraLanguage.values) {
    for (final command in NeuraVoiceCommand.values) {
      test('${language.code}: ${command.name} exact, bounded and addressed',
          () {
        final text = NeuraVoiceLexicon.entry(language, command);
        expect(text.phrases, isNotEmpty);
        expect(text.description, isNotEmpty);
        for (final phrase in text.phrases) {
          expect(NeuraVoiceCommand.parse('Neura, $phrase'), command);
          expect(NeuraVoiceCommand.parse(phrase), isNull);
          expect(NeuraVoiceCommand.parse('“Neura, $phrase”'), isNull);
          expect(
              NeuraVoiceCommand.parse(
                  'Neura, $phrase${compoundSuffix[language]}'),
              isNull);
          expect(NeuraVoiceCommand.parse('Neura, $phrase. $phrase'), isNull);
          expect(NeuraVoiceCommand.parse('Neura, ${polite[language]}, $phrase'),
              command);
          expect(
              NeuraVoiceCommand.parse('Neura, $phrase, ${polite[language]}!'),
              command);
        }
      });
    }
  }

  // These expected outcomes are independent requirement fixtures.
  const examples = <String, NeuraVoiceCommand>{
    "Neura, take me home": NeuraVoiceCommand.openPenthouse,
    "Hey Neura, switch to coach mode please!": NeuraVoiceCommand.coachMode,
    "Neura, stop talking": NeuraVoiceCommand.stopSpeaking,
    "Neura, mute": NeuraVoiceCommand.muteReplies,
    "Neura, unmute": NeuraVoiceCommand.unmuteReplies,
    "Neura, open dream room": NeuraVoiceCommand.openDreamAtrium,
    "Neura, open dream calendar": NeuraVoiceCommand.openDreamJournal,
    "Neura, open voice settings": NeuraVoiceCommand.openVoiceSettings,
    "Neura, help": NeuraVoiceCommand.help,
    "Neura, do not use memories": NeuraVoiceCommand.excludeMemories,
    "Neura, remove selected file": NeuraVoiceCommand.removeSelectedContext,
    "Oye Neura, llévame a casa, por favor.": NeuraVoiceCommand.openPenthouse,
    "Neura, abre el salón de la alegría": NeuraVoiceCommand.openJoyLounge,
    "Neura, cambia al modo breve": NeuraVoiceCommand.quietMode,
    "Neura, modo equilibrado": NeuraVoiceCommand.balancedMode,
    "Neura, cambia al modo compañía": NeuraVoiceCommand.companionMode,
    "Neura, modo guía": NeuraVoiceCommand.coachMode,
    "Neura, abre la configuración de voz": NeuraVoiceCommand.openVoiceSettings,
    "Neura, para": NeuraVoiceCommand.stopListening,
    "Neura, cancela la respuesta": NeuraVoiceCommand.stopSpeaking,
    "Neura, silencia tus respuestas": NeuraVoiceCommand.muteReplies,
    "Neura, reactiva el sonido de las respuestas":
        NeuraVoiceCommand.unmuteReplies,
    "Neura, ayuda": NeuraVoiceCommand.help,
    "Neura, ¿dónde estoy?": NeuraVoiceCommand.whereAmI,
    "Ehi Neura, portami a casa per favore!": NeuraVoiceCommand.openPenthouse,
    "Neura, apri l’atrio dei sogni": NeuraVoiceCommand.openDreamAtrium,
    "Neura, apri il diario dei sogni": NeuraVoiceCommand.openDreamJournal,
    "Neura, passa alla modalità breve": NeuraVoiceCommand.quietMode,
    "Neura, modalità equilibrata": NeuraVoiceCommand.balancedMode,
    "Neura, modalità compagnia": NeuraVoiceCommand.companionMode,
    "Neura, passa alla modalità guida": NeuraVoiceCommand.coachMode,
    "Neura, apri le impostazioni della voce":
        NeuraVoiceCommand.openVoiceSettings,
    "Neura, basta": NeuraVoiceCommand.stopListening,
    "Neura, smetti di parlare": NeuraVoiceCommand.stopSpeaking,
    "Neura, silenzio": NeuraVoiceCommand.muteReplies,
    "Neura, riattiva le risposte vocali": NeuraVoiceCommand.unmuteReplies,
    "Neura, aiuto": NeuraVoiceCommand.help,
    "Hallo Neura, bitte bring mich nach hause.":
        NeuraVoiceCommand.openPenthouse,
    "Neura, öffne den raum der gefühle": NeuraVoiceCommand.openMoodDen,
    "Neura, wechsle in den kurzen modus": NeuraVoiceCommand.quietMode,
    "Neura, ausgewogener modus": NeuraVoiceCommand.balancedMode,
    "Neura, begleitmodus": NeuraVoiceCommand.companionMode,
    "Neura, wechsle in den coach-modus": NeuraVoiceCommand.coachMode,
    "Neura, öffne die stimmeinstellungen": NeuraVoiceCommand.openVoiceSettings,
    "Neura, stopp": NeuraVoiceCommand.stopListening,
    "Neura, hoer auf zu reden": NeuraVoiceCommand.stopSpeaking,
    "Neura, stumm": NeuraVoiceCommand.muteReplies,
    "Neura, hebe die stummschaltung auf": NeuraVoiceCommand.unmuteReplies,
    "Neura, hilfe": NeuraVoiceCommand.help,
    "Dis Neura, ramène-moi à la maison s'il te plaît.":
        NeuraVoiceCommand.openPenthouse,
    "Neura, ouvre le coffre du patrimoine": NeuraVoiceCommand.openLegacyVault,
    "Neura, passe en mode bref": NeuraVoiceCommand.quietMode,
    "Neura, mode équilibré": NeuraVoiceCommand.balancedMode,
    "Neura, mode compagnon": NeuraVoiceCommand.companionMode,
    "Neura, passe en mode conseil": NeuraVoiceCommand.coachMode,
    "Neura, ouvre les paramètres vocaux": NeuraVoiceCommand.openVoiceSettings,
    "Neura, arrête d’écouter": NeuraVoiceCommand.stopListening,
    "Neura, annule la réponse": NeuraVoiceCommand.stopSpeaking,
    "Neura, silence": NeuraVoiceCommand.muteReplies,
    "Neura, remets le son des réponses": NeuraVoiceCommand.unmuteReplies,
    "Hé Neura, s'il vous plaît, aide!": NeuraVoiceCommand.help,
    "Neura, montre mes notes": NeuraVoiceCommand.openNotes,
    "NEURA, ÖFFNE DIE EINSTELLUNGEN": NeuraVoiceCommand.openSettings,
    "Neura, arrête de parler": NeuraVoiceCommand.stopSpeaking,
  };
  for (final example in examples.entries) {
    test('natural fixture: ${example.key}', () {
      expect(NeuraVoiceCommand.parse(example.key), example.value);
    });
  }
  const rejected = <String>[
    "",
    "Neura",
    "Neural, open settings",
    "take me home",
    "llévame a casa",
    "portami a casa",
    "bring mich nach hause",
    "ramène-moi à la maison",
    "I asked Neura to open settings",
    "Le dije a Neura que abriera los ajustes",
    "Ho chiesto a Neura di aprire le impostazioni",
    "Ich habe Neura gebeten, die Einstellungen zu öffnen",
    "J'ai demandé à Neura d'ouvrir les réglages",
    "“Neura, abre los ajustes”",
    "« Neura, ouvre les réglages »",
    "\"Neura, öffne die einstellungen\"",
    "'Neura, apri le impostazioni'",
    "Neura, open",
    "Neura, abre",
    "Neura, apri",
    "Neura, öffne",
    "Neura, ouvre",
    "Neura, para mañana",
    "Neura, basta con estas preguntas",
    "Neura, stop by the shop",
    "Neura, arrête de parler de ça",
    "Neura, do not open settings",
    "Neura, no abras los ajustes",
    "Neura, non aprire le impostazioni",
    "Neura, öffne die einstellungen nicht",
    "Neura, n'ouvre pas les réglages",
    "Neura, if I ask later open settings",
    "Neura, si te lo pido abre los ajustes",
    "Neura, se lo chiedo apri le impostazioni",
    "Neura, wenn ich darum bitte öffne die einstellungen",
    "Neura, si je le demande ouvre les réglages",
    "Neura, open journal and send it",
    "Neura, abre mi diario y envíalo",
    "Neura, apri il diario e invialo",
    "Neura, öffne mein tagebuch und sende es",
    "Neura, ouvre mon journal et envoie-le",
    "Neura, disable Safe Mode",
    "Neura, desactiva el modo seguro",
    "Neura, disattiva la modalità sicura",
    "Neura, schalte den sicheren modus aus",
    "Neura, désactive le mode sans échec",
    "Neura, approve the cloud request",
    "Neura, aprueba la solicitud a la nube",
    "Neura, approva la richiesta cloud",
    "Neura, genehmige die cloud-anfrage",
    "Neura, approuve la requête au cloud",
    "Neura, turn on Hue lights",
    "Neura, enciende las luces Hue",
    "Neura, accendi le luci Hue",
    "Neura, schalte die Hue-lampen ein",
    "Neura, allume les lumières Hue",
    "Neura, start background listening",
    "Neura, escucha en segundo plano",
    "Neura, ascolta in background",
    "Neura, höre im hintergrund zu",
    "Neura, écoute en arrière-plan",
    "Neura, delete my notes",
    "Neura, borra mis notas",
    "Neura, elimina i miei appunti",
    "Neura, lösche meine notizen",
    "Neura, efface mes notes",
    "Neura, speak faster",
    "Neura, habla más rápido",
    "Neura, parla più velocemente",
    "Neura, sprich schneller",
    "Neura, parle plus vite",
    "Neura, toma nota: abre los ajustes",
    "Neura, prendi nota: apri le impostazioni",
    "Neura, notiere: öffne die einstellungen",
    "Neura, prends note : ouvre les réglages",
    "Neura, stop taking notes",
    "Neura, deja de tomar notas",
    "Neura, smetti di prendere appunti",
    "Neura, hör auf mitzuschreiben",
    "Neura, arrête de prendre des notes",
  ];
  for (final phrase in rejected) {
    test('reject fixture: $phrase', () {
      expect(NeuraVoiceCommand.parse(phrase), isNull);
    });
  }

  test('help metadata follows the exact alias, not a language guess', () {
    const phrases = {
      NeuraLanguage.en: 'Neura, voice help',
      NeuraLanguage.es: 'Neura, ayuda',
      NeuraLanguage.it: 'Neura, aiuto',
      NeuraLanguage.de: 'Neura, hilfe',
      NeuraLanguage.fr: 'Neura, aide',
    };
    for (final example in phrases.entries) {
      final match = NeuraVoiceCommand.match(example.value)!;
      expect(match.command, NeuraVoiceCommand.help);
      expect(match.language, example.key);
    }
  });

  test('conflicting developer aliases are rejected rather than overwritten',
      () {
    expect(
        () => NeuraVoiceLexicon.buildIndex({
              'abre los ajustes': NeuraVoiceCommand.openPenthouse,
            }),
        throwsStateError);
  });

  test('stop, mute and unmute remain separate controls', () {
    expect(NeuraVoiceCommand.stopListening.isImmediateStop, isTrue);
    expect(NeuraVoiceCommand.stopSpeaking.isImmediateStop, isTrue);
    expect(NeuraVoiceCommand.muteReplies.isImmediateStop, isTrue);
    expect(NeuraVoiceCommand.unmuteReplies.isImmediateStop, isFalse);
    expect(NeuraVoiceCommand.openVoiceSettings.isImmediateStop, isFalse);
  });

  test('explicit note-stop stays separate from general Stop', () {
    for (final phrase in [
      'Neura, stop taking notes',
      'Neura, deja de tomar notas',
      'Neura, smetti di prendere appunti',
      'Neura, hör auf mitzuschreiben',
      'Neura, arrête de prendre des notes',
    ]) {
      expect(NeuraVoiceCommand.parse(phrase), isNull);
      expect(
          NeuraNoteCommand.parse(phrase)?.action, NeuraNoteAction.stopTaking);
    }
  });

  test('long text and invisible separators cannot become commands', () {
    expect(NeuraVoiceCommand.parse('Neura, ${'a' * 600}'), isNull);
    expect(NeuraVoiceCommand.parse('Neura, open\u200b settings'), isNull);
    expect(NeuraVoiceCommand.parse('Neura, abre los ajustes\u0000'), isNull);
  });
}
