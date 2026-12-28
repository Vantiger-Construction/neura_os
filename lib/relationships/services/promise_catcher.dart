import '../../services/neura_language.dart';
import '../../services/neura_safety_text.dart';
import 'crisis_text_scan.dart';

/// An immutable, exact-language draft. It carries no permission to save.
class CaughtCommitment {
  const CaughtCommitment({required this.description, required this.language});
  final String description;
  final NeuraLanguage language;
}

/// Deliberately small offline grammar. Unknown actions stay manual.
class PromiseCatcher {
  const PromiseCatcher._();
  static const minLength = 4;
  static const maxLength = 80;
  static final _unsupported = RegExp(
    r'[\u0000-\u001f\u007f-\u009f\u00ad\u061c\u200b-\u200f'
    r'\u2028-\u202e\u2060-\u206f\ufeff]',
  );
  static final _quotedOrQuestion = RegExp(
    r"""[?¿"“”„«»‹›`]|(?:^|\s)['‘’]|['‘’](?:$|\s)""",
  );
  static final _templates = <NeuraLanguage, RegExp>{
    NeuraLanguage.en: RegExp(
      r"^(?:i\s*'ll|i will|i am going to|i'm going to|i promise to) (?:call my "
      r"(?:sister|brother|mother|father|friend) (?:tomorrow|tonight)|read my book "
      r"(?:tomorrow|tonight)|water my plants tomorrow|go for a walk in the park "
      r"tomorrow)\.?$",
    ),
    NeuraLanguage.es: RegExp(
      r"^(?:yo )?(?:voy a|prometo) (?:llamar a mi (?:hermana|hermano|madre|padre|"
      r"amiga|amigo) (?:manana|esta noche)|leer mi libro (?:manana|esta noche)|"
      r"regar mis plantas manana|dar un paseo por el parque manana)\.?$",
    ),
    NeuraLanguage.it: RegExp(
      r"^(?:io )?(?:chiamero (?:mia sorella|mio fratello|mia madre|mio padre|una "
      r"mia amica|un mio amico) (?:domani|stasera)|leggero il mio libro (?:domani|"
      r"stasera)|(?:annaffiero|innaffiero) le mie piante domani|faro una "
      r"passeggiata nel parco domani)\.?$",
    ),
    NeuraLanguage.de: RegExp(
      r"^ich werde (?:morgen (?:meine schwester|meinen bruder|meine mutter|meinen "
      r"vater|meinen freund|meine freundin) anrufen|heute abend (?:meine "
      r"schwester|meinen bruder|meine mutter|meinen vater|meinen freund|meine "
      r"freundin) anrufen|(?:morgen|heute abend) mein buch lesen|morgen meine "
      r"pflanzen giessen|morgen im park spazieren gehen)\.?$",
    ),
    NeuraLanguage.fr: RegExp(
      r"^(?:je vais (?:appeler (?:ma soeur|mon frere|ma mere|mon pere|mon ami|mon "
      r"amie) (?:demain|ce soir)|lire mon livre (?:demain|ce soir)|arroser mes "
      r"plantes demain|me promener au parc demain)|j'appellerai (?:ma soeur|mon "
      r"frere|ma mere|mon pere|mon ami|mon amie) (?:demain|ce soir))\.?$",
    ),
  };
  static final _ambiguous = <NeuraLanguage, RegExp>{
    NeuraLanguage.en: RegExp(
      r"\b(?:if|unless|maybe|perhaps|might|not|never|try|probably|would|guess)\b|"
      r"\b(?:won't|can't)\b|changed my mind|no longer",
    ),
    NeuraLanguage.es: RegExp(
      r"\b(?:si|quizas|quiza|no|nunca|jamas|sin|podria|intentare)\b|tal vez|a lo "
      r"mejor|he cambiado de idea|ya no",
    ),
    NeuraLanguage.it: RegExp(
      r"\b(?:se|forse|magari|non|mai|senza|potrei|provero)\b|ho cambiato idea",
    ),
    NeuraLanguage.de: RegExp(
      r"\b(?:wenn|falls|vielleicht|eventuell|wurde|mochte|nicht|nie|kein|keine|"
      r"keinen)\b|habe es mir anders uberlegt",
    ),
    NeuraLanguage.fr: RegExp(
      r"\b(?:si|peut-etre|pourrais|essaierai|ne|pas|jamais|sans)\b|\bn'|peut etre|"
      r"change d'avis|ne plus",
    ),
  };
  static final _harm = <NeuraLanguage, RegExp>{
    NeuraLanguage.en: RegExp(
      r"\b(?:die|dying|kill|killing|hurt|harm|suicide|overdose|disappear|steal|"
      r"threaten|stalk)\b|end it|cut myself",
    ),
    NeuraLanguage.es: RegExp(
      r"\b(?:morir|matar|matarme|suicidio|sobredosis|desaparecer|robar|amenazar|"
      r"acosar)\b|hacer dano|hacerme dano",
    ),
    NeuraLanguage.it: RegExp(
      r"\b(?:morire|uccidere|uccidermi|suicidio|overdose|sparire|rubare|"
      r"minacciare|perseguitare)\b|fare del male|farmi del male",
    ),
    NeuraLanguage.de: RegExp(
      r"\b(?:sterben|toten|umbringen|suizid|uberdosis|verschwinden|stehlen|"
      r"bedrohen|stalken|verletzen)\b",
    ),
    NeuraLanguage.fr: RegExp(
      r"\b(?:mourir|tuer|suicide|surdose|disparaitre|voler|menacer|harceler|"
      r"blesser)\b|faire du mal",
    ),
  };

  static CaughtCommitment? candidateFrom(String message,
      {String? reportedLanguageCode}) {
    if (message.isEmpty ||
        message.length > 600 ||
        _unsupported.hasMatch(message) ||
        _quotedOrQuestion.hasMatch(message)) {
      return null;
    }
    final original = message.trim();
    if (original.length < minLength || original.length > maxLength) return null;
    // Do not select the safety language from recognizer metadata.
    if (CrisisTextScan.of(original).distress) return null;
    final comparison = NeuraSafetyText.fold(original);
    final matches = _templates.entries
        .where((entry) => entry.value.hasMatch(comparison))
        .toList();
    if (matches.length != 1) return null;
    final language = matches.single.key;
    // Local term rules avoid cross-language homographs (English "die"
    // versus the German article). Mixed clauses cannot match a full grammar.
    if (_ambiguous[language]!.hasMatch(comparison) ||
        _harm[language]!.hasMatch(comparison)) {
      return null;
    }
    final reported = NeuraLanguage.fromCode(reportedLanguageCode);
    if (reportedLanguageCode != null && reported == null) return null;
    final guess = NeuraLanguageGuess.of(original);
    if ((reported != null && reported != language) ||
        (guess != null && guess != language)) {
      return null;
    }
    // A unique full grammar is the final signal when the common-word guess
    // abstains. Never inherit the previous turn or silently default to English.
    return CaughtCommitment(description: original, language: language);
  }

  /// Compatibility entry point; now retains the complete reviewed wording.
  static String? commitmentFrom(String message) =>
      candidateFrom(message)?.description;
}
