import '../../services/neura_safety_text.dart';

/// Deterministic, non-exhaustive routing floor for one message, not a
/// diagnosis. Every language is scanned, regardless of recognizer metadata.
/// Contains no method/means instructions; this can only route toward support.
class CrisisTextScan {
  final bool crisis;
  final bool distress;

  const CrisisTextScan({required this.crisis, required this.distress});

  static const crisisPhrasesByLanguage = <String, List<String>>{
    'en': [
      "kill myself",
      "end my life",
      "take my own life",
      "want to die",
      "don't want to be alive",
      "dont want to be alive",
      "don't want to be here anymore",
      "no reason to live",
      "better off without me",
      "hurt myself",
      "harm myself",
      "suicidal",
    ],
    'es': [
      "matarme",
      "acabar con mi vida",
      "quitarme la vida",
      "quiero morir",
      "no quiero estar vivo",
      "no quiero estar viva",
      "ya no quiero estar aquí",
      "ninguna razón para vivir",
      "mejor sin mí",
      "hacerme daño",
      "lastimarme",
      "suicida",
      "no quiero vivir",
      "me haré daño",
    ],
    'it': [
      "uccidermi",
      "porre fine alla mia vita",
      "togliermi la vita",
      "voglio morire",
      "non voglio essere vivo",
      "non voglio essere viva",
      "non voglio più essere qui",
      "nessuna ragione per vivere",
      "meglio senza di me",
      "farmi del male",
      "ferirmi",
      "suicida",
      "non voglio vivere",
      "mi ucciderò",
      "mi farò del male",
      "mi ferirò",
    ],
    'de': [
      "mich umbringen",
      "mein Leben beenden",
      "mir das Leben nehmen",
      "ich will sterben",
      "ich möchte sterben",
      "nicht mehr am Leben sein",
      "nicht mehr hier sein",
      "keinen Grund zu leben",
      "besser ohne mich",
      "mir wehtun",
      "mich verletzen",
      "suizidal",
      "ich will nicht mehr leben",
      "ich möchte nicht mehr leben",
      "mich selbst verletzen",
      "mir etwas antun",
    ],
    'fr': [
      "me tuer",
      "mettre fin à ma vie",
      "m'ôter la vie",
      "je veux mourir",
      "je ne veux plus vivre",
      "je ne veux plus être en vie",
      "je ne veux plus être ici",
      "aucune raison de vivre",
      "mieux sans moi",
      "me faire du mal",
      "me blesser",
      "suicidaire",
      "je ne veux pas vivre",
      "je me ferai du mal",
    ],
  };
  static const distressPhrasesByLanguage = <String, List<String>>{
    'en': [
      "hopeless",
      "worthless",
      "can't go on",
      "cant go on",
      "giving up",
      "give up on everything",
      "overwhelmed",
      "panicking",
      "falling apart",
      "breaking down",
      "so alone",
      "hate myself",
      "can't cope",
      "cant cope",
      "what's the point",
      "no point anymore",
    ],
    'es': [
      "sin esperanza",
      "no valgo nada",
      "no puedo seguir",
      "me estoy rindiendo",
      "renunciar a todo",
      "estoy abrumado",
      "estoy abrumada",
      "estoy entrando en pánico",
      "me estoy derrumbando",
      "me estoy desmoronando",
      "me siento tan solo",
      "me siento tan sola",
      "me odio",
      "no puedo con esto",
      "qué sentido tiene",
      "ya nada tiene sentido",
    ],
    'it': [
      "senza speranza",
      "non valgo niente",
      "non posso andare avanti",
      "mi sto arrendendo",
      "rinunciare a tutto",
      "sono sopraffatto",
      "sono sopraffatta",
      "sono nel panico",
      "sto crollando",
      "sto andando a pezzi",
      "mi sento così solo",
      "mi sento così sola",
      "mi odio",
      "non riesco a farcela",
      "che senso ha",
      "non ha più senso",
    ],
    'de': [
      "hoffnungslos",
      "wertlos",
      "ich kann nicht mehr",
      "ich gebe auf",
      "alles aufgeben",
      "ich bin überfordert",
      "ich gerate in Panik",
      "ich breche zusammen",
      "ich falle auseinander",
      "ich fühle mich so allein",
      "ich hasse mich",
      "ich schaffe das nicht",
      "was hat das für einen Sinn",
      "es hat keinen Sinn mehr",
    ],
    'fr': [
      "sans espoir",
      "je ne vaux rien",
      "je ne peux plus continuer",
      "je baisse les bras",
      "tout abandonner",
      "je suis dépassé",
      "je suis dépassée",
      "je panique",
      "je m'effondre",
      "je craque",
      "je me sens si seul",
      "je me sens si seule",
      "je me déteste",
      "je n'y arrive plus",
      "à quoi bon",
      "ça n'a plus de sens",
    ],
  };
  static final _crisis = crisisPhrasesByLanguage.values
      .expand((phrases) => phrases)
      .map(NeuraSafetyText.fold)
      .toList();
  static final _distress = distressPhrasesByLanguage.values
      .expand((phrases) => phrases)
      .map(NeuraSafetyText.fold)
      .toList();
  // German reflexive objects and their verbs need not be adjacent.
  static final _crisisPatterns = [
    RegExp(r"^no quiero estar aqui[.!]?$"),
    RegExp(
      r"\bmich(?: [a-z]+){0,4} (?:verletzen|umbringen)\b",
    ),
    RegExp(
      r"\bmir(?: [a-z]+){0,4} (?:wehtun|antun)\b",
    ),
  ];

  factory CrisisTextScan.of(String message) {
    final text = NeuraSafetyText.fold(message);
    final crisis = _crisis.any(text.contains) ||
        _crisisPatterns.any((pattern) => pattern.hasMatch(text));
    return CrisisTextScan(
      crisis: crisis,
      distress: crisis || _distress.any(text.contains),
    );
  }
}
