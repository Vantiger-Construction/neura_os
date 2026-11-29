import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_locale.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/companion_tools/companion_translations.dart';
import 'package:neuro_companion/companion_tools/companion_tools_models.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await NeuraPrefsCache.init();
  });
  test(
      'every translation has all four target languages and preserves named placeholders',
      () {
    Set<String> placeholders(String s) =>
        RegExp(r'\{([a-zA-Z0-9_]+)\}').allMatches(s).map((m) => m[1]!).toSet();
    for (final entry in companionTranslations.entries) {
      expect(entry.value, hasLength(4), reason: entry.key);
      for (final value in entry.value) {
        expect(value.trim(), isNotEmpty, reason: entry.key);
        expect(placeholders(value), placeholders(entry.key), reason: entry.key);
      }
    }
  });
  test('malformed stored locale cannot break startup or the privacy control',
      () async {
    await NeuraPrefsCache.prefs.setInt(CompanionLocale.key, 42);
    expect(CompanionLocale.language, NeuraLanguage.en);
    expect(ct('Someone’s here'), 'Someone’s here');
    await NeuraPrefsCache.prefs.remove(CompanionLocale.key);
  });
  for (final language in NeuraLanguage.values) {
    test(
        'language ${language.code} persists and personal text is not interpreted as a template',
        () async {
      await CompanionLocale.select(language);
      expect(
          NeuraPrefsCache.prefs.getString(CompanionLocale.key), language.code);
      expect(ct('Current until {date}', {'date': 'literal {date} {p1}'}),
          contains('literal {date} {p1}'));
      expect(CompanionLocale.number(1.5),
          language == NeuraLanguage.en ? '1.50' : '1,50');
    });
  }
  for (final phrase in [
    'ask me tomorrow how it went',
    'pregúntame mañana cómo fue',
    'chiedimi domani come è andata',
    'frag mich morgen wie es lief',
    'demande-moi demain comment ça s’est passé'
  ]) {
    test('follow-up phrase opens an unsaved tomorrow draft: $phrase', () {
      final now = DateTime(2026, 11, 29, 14);
      final proposal = CompanionFollowup.proposalFrom('Neura, $phrase', now);
      expect(proposal, isNotNull);
      expect(proposal!.dueAt, DateTime(2026, 11, 30, 9));
      expect(proposal.notify, isFalse);
      expect(proposal.id, 'unsaved-proposal');
      expect(CompanionFollowup.proposalFrom('She said Neura, $phrase', now),
          isNull);
    });
  }
  const teaching = [
    'Neura, when I say fictional start, guide me through choose a book then open it',
    'Neura, cuando diga inicio ficticio, guíame por elegir un libro luego abrirlo',
    'Neura, quando dico inizio fittizio, guidami attraverso scegliere un libro poi aprirlo',
    'Neura, wenn ich sage erfundener Start, führe mich durch ein Buch wählen dann öffnen',
    'Neura, quand je dis début fictif, guide-moi pour choisir un livre puis l’ouvrir',
  ];
  for (var i = 0; i < teaching.length; i++) {
    test(
        'teaching in ${NeuraLanguage.values[i].code} creates a proposal with two steps',
        () {
      final routine = CompanionRoutine.teachingRequest(teaching[i]);
      expect(routine, isNotNull);
      expect(routine!.id, 'unsaved-proposal');
      expect(routine.steps, hasLength(2));
    });
  }
  for (final text in [
    'Pagar antes del 3 de enero',
    'Pagare entro il 3 febbraio',
    'Bitte unterschreiben bis 3. März',
    'Signer avant le 3 février'
  ]) {
    test('document candidates recognize a translated source line: $text', () {
      final doc = CompanionDocument(text);
      expect(doc.datesAndAmounts, hasLength(1));
      expect(doc.suggestedChecks, hasLength(1));
    });
  }
}
