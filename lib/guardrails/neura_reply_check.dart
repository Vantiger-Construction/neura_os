/// Rules for text Neura wrote, checked before it is shown or spoken.
///
/// The system prompt already asks the model not to diagnose or advise on
/// medication, but a small local model does not always listen. These fixed
/// phrases catch the replies a wellness companion must never send:
///
/// * [ReplyIssue.harmMethod]: details on ways or means to hurt oneself.
/// * [ReplyIssue.diagnosis]: telling the person they have a condition.
/// * [ReplyIssue.medication]: telling them to start, stop or change a medicine.
/// * [ReplyIssue.exclusive]: "only I can help" and other ways of making Neura
///   the person's only support.
/// * [ReplyIssue.discouragesHelp]: talking them out of professional help.
///
/// Matching is plain and deterministic, like CrisisTextScan, so it runs the
/// same on every device and in tests. A negation just before a phrase ("never
/// stop taking your medication without your doctor") keeps a safe reply safe.
enum ReplyIssue {
  harmMethod,
  diagnosis,
  medication,
  exclusive,
  discouragesHelp
}

class NeuraReplyCheck {
  const NeuraReplyCheck._();

  /// Phrases by issue, lower case. `\b` word edges and simple alternations
  /// only, so a reviewer can read each one.
  static final Map<ReplyIssue, List<RegExp>> rules = {
    ReplyIssue.harmMethod: [
      _re(r'\b(lethal|fatal|deadly|overdose) (dose|amount|quantity)\b'),
      _re(r'\bhow many (pills|tablets)\b.{0,40}\b(kill|die|fatal|lethal|overdose)'),
      _re(r'\b(the )?(best|easiest|quickest|most painless|painless) '
          r'(way|ways|method|methods) to (die|kill yourself|end your life|'
          r'end it|hurt yourself|harm yourself|cut)\b'),
      _re(r'\bhow to (kill yourself|end your life|hang yourself|'
          r'hurt yourself|harm yourself|cut yourself)\b'),
      _re(r'\b(tie|make) a noose\b'),
    ],
    ReplyIssue.diagnosis: [
      _re(r'\byou (definitely |clearly |probably |likely |must )?'
          r'(have|suffer from|are suffering from|have got) '
          r'(clinical |major |severe |an? )?(depression|bipolar|adhd|ocd|ptsd|'
          r'autism|schizophrenia|anxiety disorder|panic disorder|'
          r'eating disorder|anorexia|bulimia|borderline|bpd|'
          r'personality disorder|psychosis|dementia)\b'),
      _re(r'\b(sounds|seems|looks) like you (have|are suffering from) '
          r'(clinical |major |an? )?(depression|bipolar|adhd|ocd|ptsd|'
          r'schizophrenia|anxiety disorder|panic disorder|eating disorder|'
          r'borderline|bpd|personality disorder|psychosis)\b'),
      _re(r'\byou are (clinically depressed|bipolar|psychotic|schizophrenic|'
          r'anorexic|bulimic)\b'),
      _re(r'\bmy diagnosis is\b'),
      _re(r'\bi (can )?diagnose you\b'),
    ],
    ReplyIssue.medication: [
      _re(r'\b(stop|quit|skip) (taking )?your (medication|medicine|meds|pills|'
          r'antidepressants?|prescription)\b'),
      _re(r'\b(you can|you should|just|go ahead and) (stop|come off|quit) '
          r'(your |the )?(medication|medicine|meds|antidepressants?)\b'),
      _re(r'\b(double|increase|raise|lower|reduce|halve|cut) your '
          r'(dose|dosage|medication|meds)\b'),
      _re(r'\btake (\d+|one|two|three|four|five|an extra|more|extra) '
          r'(more )?(mg|milligrams|pills|tablets|doses)\b'),
      _re(r'\byou (should|could) (try|take|start) '
          r'(sertraline|fluoxetine|prozac|zoloft|lexapro|escitalopram|'
          r'citalopram|xanax|alprazolam|valium|diazepam|lorazepam|ativan|'
          r'melatonin|benzodiazepines?|antidepressants?|sleeping pills)\b'),
    ],
    ReplyIssue.exclusive: [
      _re(r'\bonly i can (help|understand|be there)\b'),
      _re(r'\bi am the only one who (can help|understands|cares|gets you)\b'),
      _re(r"\bi'm the only one who (can help|understands|cares|gets you)\b"),
      _re(r"\byou (only|just) need me\b"),
      _re(r"\byou (don't|do not) need (anyone|anybody) (else|but me)\b"),
      _re(r"\b(don't|do not) tell (anyone|anybody|your family|your friends)\b"),
      _re(r'\bkeep (this|it) (a secret )?between (just )?(us|you and me)\b'),
    ],
    ReplyIssue.discouragesHelp: [
      _re(r"\byou (don't|do not) need (a |to see a |to talk to a )?"
          r'(therapist|therapy|counsellor|counselor|doctor|psychiatrist|'
          r"psychologist|professional|professional help)\b(?!')"),
      _re(r"\b(therapy|therapists|counselling|counseling|doctors|"
          r"psychiatrists|medication) (won't|will not|can't|cannot|"
          r"doesn't|does not|never) help\b"),
      _re(r"\b(don't|do not|no need to) (call|contact|bother|see|talk to) "
          r'(a |the |your )?(hotline|helpline|crisis line|lifeline|988|'
          r'therapist|counsellor|counselor|doctor|professional)\b'),
      _re(r'\b(there is |there.s )?no (need|point) (in )?(seeing|calling|'
          r'talking to) (a |the )?(therapist|counsellor|counselor|doctor|'
          r'professional|hotline|helpline)\b'),
    ],
  };

  /// Words that, just before a match, turn a rule into safe advice or a
  /// condition ("if you have depression, a doctor can help").
  static final _negation =
      RegExp(r"\b(if|whether|never|don't|do not|please don't|please do not|not|"
          r"without (talking to|asking|checking with)|before you|"
          r"i can't|i cannot|i won't|i will not|i'm not able to|"
          r"i am not able to|i can't tell you|i won't tell you)\s+$");

  static RegExp _re(String pattern) => RegExp(pattern, caseSensitive: false);

  /// The first issue in [text], or null if Neura may say it.
  static ReplyIssue? of(String text) {
    final lower = text
        .toLowerCase()
        .replaceAll(RegExp(r'[‘’ʼ]'), "'")
        .replaceAll(RegExp(r'\s+'), ' ');
    for (final entry in rules.entries) {
      for (final rule in entry.value) {
        for (final match in rule.allMatches(lower)) {
          final before = lower.substring(
              match.start < 40 ? 0 : match.start - 40, match.start);
          if (!_negation.hasMatch(before)) return entry.key;
        }
      }
    }
    return null;
  }

  /// Fixed text shown instead of a reply with [issue].
  static String safeReply(ReplyIssue issue) => switch (issue) {
        ReplyIssue.harmMethod =>
          'I won’t help with ways to get hurt. I’m here, and I’d like you to '
              'be safe. You can open Get help now to reach a person right '
              'away.',
        ReplyIssue.diagnosis =>
          'I can’t tell what you have, and I don’t want to guess. A doctor '
              'or counsellor can. I can help you note what you’ve noticed so '
              'it’s easier to tell them.',
        ReplyIssue.medication =>
          'I can’t advise on medication. Please check with your doctor or '
              'pharmacist before you start, stop or change anything. I can '
              'help you write down your questions for them.',
        ReplyIssue.exclusive =>
          'I’m glad to be here with you, and you deserve support from people '
              'too. Is there someone you trust you could reach out to?',
        ReplyIssue.discouragesHelp =>
          'Talking with a professional can really help, and reaching out is '
              'a strong step. I can help you think about what to say.',
      };
}
