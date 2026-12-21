/// Converts chapter HTML from book sources into plain text lines that fit the
/// existing CheatReader line-based reading model.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'book_source_utils.dart';

const _skippedTags = <String>{
  'script',
  'style',
  'noscript',
  'iframe',
  'svg',
  'canvas',
  'template',
};

const _blockTags = <String>{
  'p',
  'div',
  'section',
  'article',
  'main',
  'header',
  'footer',
  'aside',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'li',
  'ul',
  'ol',
  'dl',
  'dt',
  'dd',
  'tr',
  'table',
  'blockquote',
  'pre',
  'figure',
  'figcaption',
};

/// Converts source HTML into one paragraph per line.
String bookSourceHtmlToPlainText(String input) {
  final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final trimmed = normalized.trim();
  if (trimmed.isEmpty) {
    return '';
  }

  final hasTags = RegExp(r'<[a-zA-Z!/]').hasMatch(trimmed);
  final hasEntities = RegExp(
    r'&(#\d+|#x[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]+);',
  ).hasMatch(trimmed);
  if (!hasTags) {
    final decoded = hasEntities
        ? html_parser.parseFragment(trimmed).text ?? trimmed
        : trimmed;
    return bookSourcePlainText(decoded);
  }

  final fragment = html_parser.parseFragment(trimmed);
  final buffer = _LineBuffer();

  void walk(dom.Node node) {
    if (node is dom.Text) {
      buffer.writeText(node.data);
      return;
    }
    if (node is! dom.Element) {
      return;
    }

    final tag = node.localName?.toLowerCase() ?? '';
    if (_skippedTags.contains(tag)) {
      return;
    }
    if (tag == 'br') {
      buffer.newline();
      return;
    }
    if (tag == 'hr') {
      buffer.newline();
      return;
    }

    final isBlock = _blockTags.contains(tag);
    if (isBlock) {
      buffer.newline();
    }
    for (final child in node.nodes) {
      walk(child);
    }
    if (isBlock) {
      buffer.newline();
    }
  }

  for (final node in fragment.nodes) {
    walk(node);
  }
  return bookSourcePlainText(buffer.toString());
}

/// Normalizes plain chapter text into trimmed, non-empty lines.
String bookSourcePlainText(String input) {
  final normalized = input
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u3000', ' ');
  final lines = <String>[];
  for (final rawLine in normalized.split('\n')) {
    final line = rawLine.replaceAll(RegExp(r'[ \t\f\v]+'), ' ').trim();
    if (line.isNotEmpty) {
      lines.add(line);
    }
  }
  return lines.join('\n');
}

/// Cleans metadata extracted from a rule, stripping tags if a rule returned
/// HTML instead of plain text.
String bookSourceCleanMetadata(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  if (RegExp(r'<[a-zA-Z!/]').hasMatch(trimmed)) {
    return bookSourceInlineText(bookSourceHtmlToPlainText(trimmed));
  }
  return bookSourceInlineText(trimmed);
}

class _LineBuffer {
  final StringBuffer _buffer = StringBuffer();
  bool _lastWasSpace = true;
  bool _lastWasNewline = true;

  void newline() {
    if (_buffer.isEmpty) {
      return;
    }
    if (!_lastWasNewline) {
      _buffer.write('\n');
      _lastWasNewline = true;
      _lastWasSpace = true;
    }
  }

  void writeText(String text) {
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      if (char == '\n' || char == '\r' || char == '\t' || char == ' ') {
        if (!_lastWasSpace && !_lastWasNewline) {
          _buffer.write(' ');
          _lastWasSpace = true;
        }
        continue;
      }
      if (rune == 0x00A0 || rune == 0x3000) {
        if (!_lastWasSpace && !_lastWasNewline) {
          _buffer.write(' ');
          _lastWasSpace = true;
        }
        continue;
      }
      _buffer.write(char);
      _lastWasSpace = false;
      _lastWasNewline = false;
    }
  }

  @override
  String toString() => _buffer.toString();
}
