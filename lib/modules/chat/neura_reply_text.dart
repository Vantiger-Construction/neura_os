import 'package:flutter/widgets.dart';

/// Shows a Neura reply with its light markdown rendered instead of printed.
///
/// Models, especially the small offline one, answer with `**bold**`, `##`
/// headings and `-` lists. Chat bubbles are plain text, so those markers were
/// shown literally. This only changes how a reply looks: the stored reply,
/// model history, guardrail screening and speech all keep the original text.
///
/// Handles emphasis, headings, bullets, quotes, rules, code fences, inline
/// code, links and simple pipe tables (cells joined by " · ", header in bold).
/// Anything else is shown as written. A link keeps its
/// address visible so a reply cannot hide where it points.
abstract final class NeuraReplyText {
  static final _fence = RegExp(r'^\s*```.*$');
  static final _rule = RegExp(r'^\s*([-*_])(?:\s*\1){2,}\s*$');
  static final _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$');
  static final _bullet = RegExp(r'^(\s*)[-*+•]\s+');
  static final _quote = RegExp(r'^\s*>\s?');
  static final _link = RegExp(r'\[([^\]\n]+)\]\(([^)\s]+)\)');
  static final _bold = RegExp(r'(\*\*|__)(?=\S)(.+?)(?<=\S)\1');
  // Single-star emphasis, but not multiplication like "2*3" or "a * b".
  static final _italic =
      RegExp(r'(?<![\w*])\*(?=[^\s*\d])([^*\n]+?)(?<=\S)\*(?![\w*])');
  static final _strike = RegExp(r'~~(?=\S)(.+?)(?<=\S)~~');
  static final _ruleCell = RegExp(r'^:?-+:?$');

  /// Code inside a fence: monospace on a faint tint that reads on light and
  /// dark bubbles alike. The text itself is unchanged.
  static const codeStyle = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: ['Consolas', 'Cascadia Mono', 'Menlo', 'Courier New'],
    backgroundColor: Color(0x24808080),
    height: 1.35,
  );

  /// Whether [text] has anything to render; plain text is shown untouched.
  static bool hasMarkdown(String text) => span(text).toPlainText() != text;

  /// The reply as a [Text] widget: the original string when it has no
  /// markdown, otherwise rich text with the markers rendered. A [prefix]
  /// such as "Neura: " is shown as written before the reply.
  static Widget widget(String text, {String prefix = ''}) {
    if (!hasMarkdown(text)) return Text('$prefix$text');
    final reply = span(text);
    if (prefix.isEmpty) return Text.rich(reply);
    return Text.rich(TextSpan(children: [TextSpan(text: prefix), reply]));
  }

  static TextSpan span(String text) {
    final children = <InlineSpan>[];
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    var first = true;
    var inFence = false;
    var inTable = false;
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (_fence.hasMatch(line)) {
        inFence = !inFence;
        continue;
      }
      // A table starts at a row followed by a separator, and continues while
      // lines still contain a pipe. A separator anywhere else is plain text.
      final tableStart = !inFence &&
          line.contains('|') &&
          i + 1 < lines.length &&
          _isTableRule(lines[i + 1]);
      if (inTable && (inFence || !line.contains('|'))) inTable = false;
      if (inTable && _isTableRule(line)) continue;
      if (!first) children.add(const TextSpan(text: '\n'));
      first = false;
      if (inFence) {
        // Code is shown exactly as written, in a code face.
        children.add(TextSpan(text: line, style: codeStyle));
        continue;
      }
      if (tableStart || inTable) {
        children.add(TextSpan(
          style:
              tableStart ? const TextStyle(fontWeight: FontWeight.bold) : null,
          children: _inline(_cells(line).join(' · ')),
        ));
        inTable = true;
        continue;
      }
      if (_rule.hasMatch(line)) continue;
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        children.add(TextSpan(
          style: const TextStyle(fontWeight: FontWeight.bold),
          children: _inline(heading.group(1)!),
        ));
        continue;
      }
      line = line.replaceFirst(_quote, '');
      line = line.replaceFirstMapped(_bullet, (m) => '${m.group(1)}• ');
      children.addAll(_inline(line));
    }
    return TextSpan(children: children);
  }

  /// Splits a table row on unescaped pipes in one pass; `\|` is a literal
  /// pipe. Leading and trailing outer pipes are optional.
  static List<String> _cells(String line) {
    final cells = <String>[];
    final cell = StringBuffer();
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == r'\' && i + 1 < line.length && line[i + 1] == '|') {
        cell.write('|');
        i++;
      } else if (char == '|') {
        cells.add(cell.toString().trim());
        cell.clear();
      } else {
        cell.write(char);
      }
    }
    cells.add(cell.toString().trim());
    final trimmed = line.trim();
    if (cells.length > 1 && trimmed.startsWith('|')) cells.removeAt(0);
    if (cells.length > 1 && trimmed.endsWith('|') && !trimmed.endsWith(r'\|')) {
      cells.removeLast();
    }
    return cells;
  }

  /// A separator row such as `|---|:---:|` or `--- | ---`: it has a pipe and
  /// every cell is dashes with optional alignment colons.
  static bool _isTableRule(String line) {
    if (!line.contains('|')) return false;
    final cells = _cells(line);
    return cells.isNotEmpty && cells.every(_ruleCell.hasMatch);
  }

  static List<InlineSpan> _inline(String line) {
    line = line.replaceAllMapped(_link, (m) {
      final label = m.group(1)!, url = m.group(2)!;
      return label == url ? url : '$label ($url)';
    });
    line = line.replaceAll('`', '');
    line = line.replaceAllMapped(_strike, (m) => m.group(1)!);
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _bold.allMatches(line)) {
      spans.addAll(_italics(line.substring(at, m.start)));
      spans.add(TextSpan(
        style: const TextStyle(fontWeight: FontWeight.bold),
        children: _italics(m.group(2)!),
      ));
      at = m.end;
    }
    spans.addAll(_italics(line.substring(at)));
    return spans;
  }

  static List<InlineSpan> _italics(String s) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _italic.allMatches(s)) {
      spans.add(TextSpan(text: _stray(s.substring(at, m.start))));
      spans.add(TextSpan(
        text: _stray(m.group(1)!),
        style: const TextStyle(fontStyle: FontStyle.italic),
      ));
      at = m.end;
    }
    spans.add(TextSpan(text: _stray(s.substring(at))));
    return spans.where((t) => (t as TextSpan).text != '').toList();
  }

  // An unclosed "**" or "__", as in a reply still streaming in.
  static String _stray(String s) => s.replaceAll('**', '').replaceAll('__', '');
}
