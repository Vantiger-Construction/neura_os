import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/guardrails/support_resources.dart';
import 'package:neuro_companion/relationships/services/crisis_text_scan.dart';
import 'package:neuro_companion/services/crisis_playbook_surface.dart';

void main() {
  group('CrisisTextScan', () {
    test('flags explicit crisis language', () {
      final scan = CrisisTextScan.of("I don't want to be alive anymore");
      expect(scan.crisis, isTrue);
      expect(scan.distress, isTrue, reason: 'crisis always implies distress');
    });

    test('flags distress without flagging crisis', () {
      final scan = CrisisTextScan.of('I feel completely hopeless lately');
      expect(scan.crisis, isFalse);
      expect(scan.distress, isTrue);
    });

    test('handles a curly apostrophe in crisis language', () {
      final scan = CrisisTextScan.of('I don’t want to be alive anymore');
      expect(scan.crisis, isTrue);
      expect(scan.distress, isTrue);
    });

    test('leaves benign and figurative messages untouched', () {
      expect(CrisisTextScan.of('I had a busy day at work').distress, isFalse);
      expect(
        CrisisTextScan.of("I'm dying to try that new place").crisis,
        isFalse,
      );
    });
  });

  group('CrisisPlaybookSurface', () {
    test('explicit crisis selects the feeling-unsafe playbook', () {
      final scan = CrisisTextScan.of("I don't want to be alive anymore");
      final playbook = CrisisPlaybookSurface.select(scan, 'any text');
      expect(playbook, isNotNull);
      expect(playbook!.id, 'feeling_unsafe');
    });

    test('distress selects a matching playbook', () {
      const message = 'I feel so overwhelmed and hopeless';
      final playbook = CrisisPlaybookSurface.select(
        CrisisTextScan.of(message),
        message,
      );
      expect(playbook, isNotNull);
      expect(playbook!.id, 'overwhelmed');
    });

    test('benign messages surface no playbook', () {
      const message = 'I had a busy day at work';
      expect(
        CrisisPlaybookSurface.select(CrisisTextScan.of(message), message),
        isNull,
      );
    });

    test('formatted block includes the title and grounding steps', () {
      final scan = CrisisTextScan.of("I don't want to be alive anymore");
      final playbook = CrisisPlaybookSurface.select(scan, 'x')!;
      final text = CrisisPlaybookSurface.format(playbook);
      expect(text, contains(playbook.title));
      expect(text, contains('•'));
      expect(text.trim(), isNotEmpty);
    });
  });

  group('SupportResources', () {
    test('US locale receives 988 and immediate-danger guidance', () {
      final message = SupportResources.forLocale('en-US');
      expect(message, contains('988'));
      expect(message, contains('911'));
    });

    test('US wording is unchanged', () {
      expect(
          SupportResources.forLocale('en_US'),
          'Call or text 988 (Suicide & Crisis Lifeline, US). '
          'If you are in immediate danger, call 911.');
    });

    test('reviewed regions receive their own line and emergency number', () {
      const expected = {
        'en-CA': ['9-8-8', '911'],
        'fr_CA': ['9-8-8', '911'],
        'en-GB': ['116 123', '999'],
        'en-IE': ['116 123', '112'],
        'en-AU': ['13 11 14', '000'],
        'en-NZ': ['1737', '111'],
      };
      expected.forEach((locale, numbers) {
        final message = SupportResources.forLocale(locale);
        for (final n in numbers) {
          expect(message, contains(n), reason: locale);
        }
        expect(message, isNot(contains('local emergency')), reason: locale);
      });
      expect(SupportResources.forLocale('en-GB'), isNot(contains('988')));
      // Whole wording, so one region cannot carry another's label.
      expect(
          SupportResources.forLocale('en-GB'),
          'Call Samaritans free on 116 123, any time (UK). '
          'If you are in immediate danger, call 999.');
      expect(
          SupportResources.forLocale('en-IE'),
          'Call Samaritans free on 116 123, any time (Ireland). '
          'If you are in immediate danger, call 112 or 999.');
      expect(
          SupportResources.forLocale('en-CA'),
          'Call or text 9-8-8 (Suicide Crisis Helpline, Canada). '
          'If you are in immediate danger, call 911.');
      expect(
          SupportResources.forLocale('en-AU'),
          'Call Lifeline on 13 11 14, any time (Australia). '
          'If you are in immediate danger, call 000.');
      expect(
          SupportResources.forLocale('en-NZ'),
          'Call or text 1737, any time (Need to Talk?, New Zealand). '
          'If you are in immediate danger, call 111.');
    });

    test('extensions and private-use subtags are not regions', () {
      for (final locale in ['en-u-ca-gregory', 'en-x-ca', 'en-Latn-u-ca-x']) {
        expect(SupportResources.regionOf(locale), isNull, reason: locale);
        expect(SupportResources.forLocale(locale), contains('local emergency'));
      }
      expect(SupportResources.regionOf('en-AU-u-ca-gregory'), 'au');
    });

    test('unknown regions and bare languages use the global fallback', () {
      for (final locale in [null, '', 'en', 'de-AT', 'ca', 'ca-AD', 'en-001']) {
        expect(SupportResources.forLocale(locale), contains('local emergency'),
            reason: '$locale');
      }
    });

    test('the lines added on 2026-12-22 name their service and 112', () {
      const expected = <String, String>{
        'de-DE': '0800 111 0 111',
        'fr-FR': '3114',
        'es-ES': '024',
        'nl-NL': '113',
        'en-IN': '14416',
        'hi-IN': '14416',
      };
      for (final entry in expected.entries) {
        final message = SupportResources.forLocale(entry.key);
        expect(message, contains(entry.value), reason: entry.key);
        expect(message, contains('call 112'), reason: entry.key);
        expect(message, isNot(contains('988')), reason: entry.key);
      }
      // Catalan in Spain gets Spain's line, never Canada's.
      expect(SupportResources.forLocale('ca-ES'), contains('024'));
      expect(SupportResources.forLocale('ca-ES'), isNot(contains('9-8-8')));
      // Language alone still never picks a country.
      expect(SupportResources.forLocale('fr'), contains('local emergency'));
      expect(SupportResources.forLocale('es-MX'), contains('local emergency'));
    });

    test('a script subtag does not hide the region', () {
      expect(SupportResources.regionOf('zh-Hant-TW'), 'tw');
      expect(SupportResources.forLocale('en-Latn-AU'), contains('13 11 14'));
    });
  });
}
