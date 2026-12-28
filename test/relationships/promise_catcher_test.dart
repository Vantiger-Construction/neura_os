import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/relationships/services/promise_catcher.dart';
import 'package:neuro_companion/relationships/services/crisis_text_scan.dart';

void main() {
  final fixtures = (jsonDecode(File(
    'test/relationships/fixtures/multilingual_commitments.json',
  ).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  for (final fixture in fixtures) {
    test('multilingual commitment: ${fixture['id']}', () {
      final text = fixture['text'] as String;
      final result = PromiseCatcher.candidateFrom(text,
          reportedLanguageCode: fixture['reportedLanguageCode'] as String?);
      if (fixture['expected'] == 'none') {
        expect(result, isNull);
      } else {
        expect(result, isNotNull);
        expect(result!.description, text.trim());
        expect(result.language.code, fixture['language']);
      }
      final scan = CrisisTextScan.of(text);
      if (fixture['crisis'] == true) {
        expect(scan.crisis, isTrue);
        expect(scan.distress, isTrue);
      }
      if (fixture['distress'] == true) expect(scan.distress, isTrue);
    });
  }
  test('unknown, filler and overly long inputs abstain', () {
    for (final input in ['', 'yes', "I'll go", List.filled(601, 'x').join()]) {
      expect(PromiseCatcher.candidateFrom(input), isNull);
    }
  });
  test('one detection never provides the next message language', () {
    expect(
        PromiseCatcher.candidateFrom('Je vais lire mon livre demain.')!
            .language
            .code,
        'fr');
    expect(
        PromiseCatcher.candidateFrom("I'll call my sister tomorrow.")!
            .language
            .code,
        'en');
    expect(PromiseCatcher.candidateFrom('Tomorrow.'), isNull);
  });
}
