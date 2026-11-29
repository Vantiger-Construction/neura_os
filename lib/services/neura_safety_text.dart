/// Comparison forms for a bounded local safety/detection rule set.
/// Never use this output as the displayed or stored commitment.
abstract final class NeuraSafetyText {
  static const _groups = <String, String>{
    'àáâãäå': 'a',
    'èéêë': 'e',
    'ìíîï': 'i',
    'òóôõö': 'o',
    'ùúûü': 'u',
    'ñ': 'n',
    'ç': 'c',
    'ÿý': 'y',
    'œ': 'oe',
    'æ': 'ae',
    'ß': 'ss',
  };
  static final _combining = RegExp(r'[\u0300-\u036f]');
  static final _space = RegExp(r'\s+');

  static String fold(String value) {
    var text = value.toLowerCase().replaceAll('’', "'").replaceAll('‘', "'");
    for (final entry in _groups.entries) {
      for (final rune in entry.key.runes) {
        text = text.replaceAll(String.fromCharCode(rune), entry.value);
      }
    }
    return text.replaceAll(_combining, '').replaceAll(_space, ' ').trim();
  }
}
