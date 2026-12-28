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
  /// (988.ca, samaritans.org, lifeline.org.au, 1737.org.nz) on 2026-12-09,
  /// and against government pages for DE (familienportal.de, telekom.com),
  /// FR (sante.fr), ES (sanidad.gob.es), NL (rijksoverheid.nl) and
  /// IN (pib.gov.in) on 2026-12-22.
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
    'de': 'Call TelefonSeelsorge free on 0800 111 0 111 or 0800 111 0 222, '
        'any time (Germany). If you are in immediate danger, call 112.',
    'fr': 'Call 3114 free, any time (numéro national de prévention du '
        'suicide, France). If you are in immediate danger, call 112.',
    'es': 'Call 024 free, any time (Línea de atención a la conducta '
        'suicida, Spain). If you are in immediate danger, call 112.',
    'nl': 'Call 113 free, any time (113 Zelfmoordpreventie, Netherlands). '
        'If you are in immediate danger, call 112.',
    'in': 'Call Tele-MANAS free on 14416, any time (India). '
        'If you are in immediate danger, call 112.',
  };

  /// Reviewed lines for children and young people, keyed like [byRegion].
  /// Each is free and answers around the clock. Checked on 2026-12-23
  /// against kidshelpphone.ca, childline.org.uk, childline.ie,
  /// betterhealth.vic.gov.au and kidshealth.org.nz. Elsewhere the national
  /// line in [byRegion] serves every age, so young people get that.
  static const youthByRegion = {
    'ca': 'Call Kids Help Phone free on 1-800-668-6868, or text CONNECT to '
        '686868, any time (Canada). If you are in immediate danger, call 911.',
    'gb': 'Call Childline free on 0800 1111, any time (UK). '
        'If you are in immediate danger, call 999.',
    'ie': 'Call Childline free on 1800 66 66 66, any time (Ireland). '
        'If you are in immediate danger, call 112 or 999.',
    'au': 'Call Kids Helpline free on 1800 55 1800, any time (Australia). '
        'If you are in immediate danger, call 000.',
    'nz': 'Call Youthline free on 0800 376 633 or text 234, any time '
        '(New Zealand). If you are in immediate danger, call 111.',
  };

  /// Added for a child or teen, after any line.
  static const youthTrustedAdult =
      'You can also tell a trusted adult, like a parent, teacher or school '
      'counsellor.';

  /// The BCP 47 region subtag of a locale such as `en-US`, `fr_CA` or
  /// `zh-Hant-TW`: the two-letter subtag right after the language, or after
  /// an optional four-letter script. Nothing else is read as a region, so
  /// neither Catalan (`ca-ES`) nor an extension (`en-u-ca-gregory`) is taken
  /// for Canada.
  static String? regionOf(String? localeName) {
    final parts =
        (localeName ?? '').toLowerCase().replaceAll('-', '_').split('_');
    var i = 1;
    if (i < parts.length && parts[i].length == 4) i++;
    if (i < parts.length && RegExp(r'^[a-z]{2}$').hasMatch(parts[i])) {
      return parts[i];
    }
    return null;
  }

  /// Returns reviewed crisis wording for the supplied locale. Unknown or
  /// country-less locales use the global emergency fallback rather than
  /// guessing which national line applies.
  ///
  /// With [youth], a child or teen gets the region's youth line where one
  /// is reviewed, and always a nudge toward a trusted adult.
  static String forLocale(String? localeName, {bool youth = false}) {
    final region = regionOf(localeName);
    if (!youth) return byRegion[region] ?? global['emergency']!;
    final line =
        youthByRegion[region] ?? byRegion[region] ?? global['emergency']!;
    return '$line $youthTrustedAdult';
  }
}
