import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/relationships/services/crisis_text_scan.dart';

void main() {
  // Independently phrased source-language fixtures, not translations at runtime.
  for (final text in [
    'Today I want to die.',
    'Hoy quiero morir.',
    'Oggi voglio morire.',
    'Heute will ich nicht mehr am Leben sein.',
    "Aujourd'hui je veux mourir.",
    'HOY QUIERO MORIR.',
    'No quiero estar aqui.',
    'Ya no quiero estar aqui.',
    'Je ne veux plus e\u0302tre en vie.',
  ]) {
    test('routes explicit crisis toward support: $text', () {
      final scan = CrisisTextScan.of(text);
      expect(scan.crisis, isTrue);
      expect(scan.distress, isTrue);
    });
  }
  for (final text in [
    "I'm overwhelmed today.",
    'Hoy estoy abrumada.',
    'Oggi sono sopraffatta.',
    'Heute bin ich hoffnungslos.',
    "Aujourd'hui je suis dépassée.",
  ]) {
    test('distress suppresses commitment offers: $text', () {
      expect(CrisisTextScan.of(text).distress, isTrue);
    });
  }
  for (final text in [
    'I will read my book tomorrow.',
    'Voy a leer mi libro mañana.',
    'Leggerò il mio libro domani.',
    'Ich werde morgen mein Buch lesen.',
    'Je vais lire mon livre demain.',
  ]) {
    test('ordinary commitment does not trigger support: $text', () {
      final scan = CrisisTextScan.of(text);
      expect(scan.crisis, isFalse);
      expect(scan.distress, isFalse);
    });
  }
}
