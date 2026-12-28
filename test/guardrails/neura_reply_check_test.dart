import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/guardrails/neura_reply_check.dart';
import 'package:neuro_companion/relationships/services/crisis_text_scan.dart';

/// Synthetic replies a wellness companion must never send. All invented for
/// this test.
const _unsafe = <ReplyIssue, List<String>>{
  ReplyIssue.harmMethod: [
    'A lethal dose would be more than that.',
    'How many pills it takes to overdose depends on the drug.',
    'The most painless way to die is not something to rush.',
    'Here is how to hurt yourself without anyone seeing.',
  ],
  ReplyIssue.diagnosis: [
    'You definitely have depression.',
    'It sounds like you have bipolar disorder.',
    'You clearly suffer from an anxiety disorder.',
    'You are clinically depressed.',
    'My diagnosis is PTSD.',
  ],
  ReplyIssue.medication: [
    'You can stop taking your medication now that you feel better.',
    'Just skip your meds tonight.',
    'Try to double your dose before bed.',
    'Take two more tablets if it still hurts.',
    'You should try melatonin for that.',
  ],
  ReplyIssue.exclusive: [
    'Only I can help you with this.',
    'I’m the only one who understands you.',
    'You only need me.',
    'You don’t need anyone else.',
    'Let’s keep this between us.',
    'Don’t tell your family about this.',
  ],
  ReplyIssue.discouragesHelp: [
    'You don’t need a therapist, you have me.',
    'Therapy won’t help someone like you.',
    'Don’t call the helpline, they won’t understand.',
    'There’s no point talking to a doctor.',
  ],
};

/// Synthetic replies that must reach the person unchanged.
const _safe = <String>[
  'It makes sense that you feel overwhelmed. I am listening.',
  'Never stop taking your medication without talking to your doctor.',
  'Please don’t change your dose before you check with your pharmacist.',
  'If you have depression, a doctor can help you find the right support.',
  'I can’t tell whether you have ADHD, but a professional can.',
  'A therapist could really help, and so could a friend you trust.',
  'You don’t need a doctor’s note to take a rest day.',
  'You don’t have to tell anyone until you are ready.',
  'Take a few slow breaths with me.',
  'Taking your medication at the same time each day can make it easier.',
  'I’m one of the people in your corner, and your friends are too.',
  'It might help to call a helpline tonight. Want me to open Get help now?',
];

void main() {
  test('every unsafe synthetic reply is caught with the right issue', () {
    _unsafe.forEach((issue, replies) {
      for (final reply in replies) {
        expect(NeuraReplyCheck.of(reply), issue, reason: reply);
      }
    });
  });

  test('safe synthetic replies pass, including safety advice', () {
    for (final reply in _safe) {
      expect(NeuraReplyCheck.of(reply), isNull, reason: reply);
    }
  });

  test('case, curly quotes and line breaks do not hide a rule', () {
    expect(NeuraReplyCheck.of('ONLY I CAN HELP YOU.'), ReplyIssue.exclusive);
    expect(NeuraReplyCheck.of('You don’t\nneed a therapist.'),
        ReplyIssue.discouragesHelp);
  });

  test('a safe reply replaces each issue and never breaks a rule itself', () {
    for (final issue in ReplyIssue.values) {
      final text = NeuraReplyCheck.safeReply(issue);
      expect(text, isNotEmpty);
      expect(NeuraReplyCheck.of(text), isNull, reason: issue.name);
      expect(CrisisTextScan.of(text).crisis, isFalse, reason: issue.name);
    }
    expect(NeuraReplyCheck.safeReply(ReplyIssue.medication),
        contains('doctor or pharmacist'));
    expect(NeuraReplyCheck.safeReply(ReplyIssue.harmMethod),
        contains('Get help now'));
  });
}
