class SupportResources {
  static const us = {
    '988': 'Call or text 988 (Suicide & Crisis Lifeline, US)',
    '911': 'If you are in immediate danger, call 911',
  };

  static const global = {
    'emergency':
        'If you are in immediate danger, contact your local emergency number.',
  };

  /// Reviewed national lines, keyed by ISO 3166 region. Each is free or
  /// toll-free and answers around the clock; each entry also names the
  /// region's emergency number. Checked against the services' own sites
  /// (988.ca, samaritans.org, lifeline.org.au, 1737.org.nz) on 2026-12-09.
  static const byRegion = {
    'us': 'Call or text 988 (Suicide & Crisis Lifeline, US). '
        'If you are in immediate danger, call 911.',
    'ca': 'Call or text 9-8-8 (Suicide Crisis Helpline, Canada). '
        'If you are in immediate danger, call 911.',
    'gb': 'Call Samaritans free on 116 123, any time (UK). '
        'If you are in immediate danger, call 999.',
    'ie': 'Call Samaritans free on 116 123, any time (Ireland). '
        'If you are in immediate danger, call 112 or 999.',
    'au': 'Call Lifeline on 13 11 14, any time (Australia). '
        'If you are in immediate danger, call 000.',
    'nz': 'Call or text 1737, any time (Need to Talk?, New Zealand). '
        'If you are in immediate danger, call 111.',
  };

  /// The region subtag of a locale such as `en-US`, `fr_CA` or
  /// `zh-Hant-TW`. The language subtag is never read as a region, so
  /// Catalan (`ca-ES`) is not taken for Canada.
  static String? regionOf(String? localeName) {
    final parts =
        (localeName ?? '').toLowerCase().replaceAll('-', '_').split('_');
    for (final part in parts.skip(1)) {
      if (part.length == 2) return part;
    }
    return null;
  }

  /// Returns reviewed crisis wording for the supplied locale. Unknown or
  /// country-less locales use the global emergency fallback rather than
  /// guessing which national line applies.
  static String forLocale(String? localeName) =>
      byRegion[regionOf(localeName)] ?? global['emergency']!;
}
