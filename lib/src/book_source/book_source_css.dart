/// A small jsoup-flavoured CSS selector evaluator built on package:html.
///
/// package:html covers the basic CSS3 selectors, but jsoup book source rules
/// commonly rely on `:eq(n)`, `:lt(n)`, `:gt(n)`, `:contains(text)`,
/// `:containsOwn(text)`, `:has(selector)` and full `An+B` `:nth-child(...)`.
/// This evaluator implements those on top of the same DOM.
library;

import 'dart:collection';

import 'package:html/dom.dart' as dom;

import 'book_source_utils.dart';

class BookSourceCssException implements Exception {
  const BookSourceCssException(this.message);

  final String message;

  @override
  String toString() => message;
}

class BookSourceCss {
  BookSourceCss._();

  static final Map<String, _SelectorList> _parseCache =
      <String, _SelectorList>{};
  static final Expando<_ElementOrder> _orderCache = Expando<_ElementOrder>();

  static List<dom.Element> query(
    dom.Node root,
    String selector, {
    bool includeSelf = true,
  }) {
    final normalized = selector.trim();
    if (normalized.isEmpty) {
      return const <dom.Element>[];
    }

    final _SelectorList parsed;
    try {
      parsed = _parseCache.putIfAbsent(
        normalized,
        () => _parseSelectorList(normalized),
      );
    } on FormatException catch (error) {
      throw BookSourceCssException(
        '无效的 CSS 选择器 "$normalized"：${error.message}',
      );
    }

    final rootNode = _rootNodeOf(root);
    final order = _orderCache[rootNode] ??= _ElementOrder(rootNode);
    final results = <dom.Element>[];
    final seen = HashSet<dom.Element>.identity();
    for (final complex in parsed.selectors) {
      final matched = _evaluateComplex(
        root,
        complex,
        includeSelf: includeSelf,
        order: order,
      );
      for (final element in matched) {
        if (seen.add(element)) {
          results.add(element);
        }
      }
    }
    order.sort(results);
    return results;
  }

  static List<dom.Element> queryDescendants(dom.Node root, String selector) {
    return query(root, selector, includeSelf: false);
  }

  static List<dom.Element> _evaluateComplex(
    dom.Node root,
    _ComplexSelector complex, {
    required bool includeSelf,
    required _ElementOrder order,
  }) {
    var current = <dom.Element>[];
    for (var stepIndex = 0; stepIndex < complex.steps.length; stepIndex += 1) {
      final step = complex.steps[stepIndex];
      List<dom.Element> candidates;
      if (stepIndex == 0) {
        candidates = <dom.Element>[
          if (includeSelf && root is dom.Element) root,
          ..._descendants(root),
        ];
      } else {
        candidates = _related(current, step.combinator!);
      }
      candidates = _dedupe(candidates);
      order.sort(candidates);
      current = _applyCompound(candidates, step.compound);
      if (current.isEmpty) {
        return current;
      }
    }
    return current;
  }

  static List<dom.Element> _applyCompound(
    List<dom.Element> candidates,
    _CompoundSelector compound,
  ) {
    var current = candidates
        .where((element) => _matchesBasics(element, compound))
        .toList();
    for (final pseudo in compound.pseudos) {
      switch (pseudo.name) {
        case 'eq':
          final index = int.tryParse(pseudo.argument ?? '');
          if (index == null) {
            throw BookSourceCssException(
              '无效的 :eq() 参数：${pseudo.argument ?? ''}',
            );
          }
          final resolved = index < 0 ? current.length + index : index;
          current = resolved >= 0 && resolved < current.length
              ? <dom.Element>[current[resolved]]
              : <dom.Element>[];
          break;
        case 'lt':
          final index = int.tryParse(pseudo.argument ?? '');
          if (index == null) {
            throw BookSourceCssException(
              '无效的 :lt() 参数：${pseudo.argument ?? ''}',
            );
          }
          final resolved = index < 0 ? current.length + index : index;
          current = current.take(resolved.clamp(0, current.length)).toList();
          break;
        case 'gt':
          final index = int.tryParse(pseudo.argument ?? '');
          if (index == null) {
            throw BookSourceCssException(
              '无效的 :gt() 参数：${pseudo.argument ?? ''}',
            );
          }
          final start = (index + 1).clamp(0, current.length);
          current = current.skip(start).toList();
          break;
        case 'first':
          current = current.isEmpty ? current : <dom.Element>[current.first];
          break;
        case 'last':
          current = current.isEmpty ? current : <dom.Element>[current.last];
          break;
        default:
          current = current
              .where((element) => _matchesPseudo(element, pseudo))
              .toList();
          break;
      }
    }
    return current;
  }

  static bool _matchesBasics(dom.Element element, _CompoundSelector compound) {
    final tag = compound.tag;
    if (tag != null && tag != '*' && element.localName?.toLowerCase() != tag) {
      return false;
    }
    final id = compound.id;
    if (id != null && element.id != id) {
      return false;
    }
    for (final className in compound.classes) {
      if (!element.classes.contains(className)) {
        return false;
      }
    }
    for (final attribute in compound.attributes) {
      if (!_matchesAttribute(element, attribute)) {
        return false;
      }
    }
    return true;
  }

  static bool _matchesAttribute(
    dom.Element element,
    _AttributeSelector attribute,
  ) {
    final actual = element.attributes[attribute.name.toLowerCase()];
    final operator = attribute.operator;
    if (operator == null) {
      return actual != null;
    }
    if (operator == '!=') {
      return actual == null || actual != attribute.value;
    }
    if (actual == null) {
      return false;
    }

    var left = actual;
    var right = attribute.value;
    if (attribute.caseInsensitive) {
      left = left.toLowerCase();
      right = right.toLowerCase();
    }

    return switch (operator) {
      '=' => left == right,
      '~=' => left.split(RegExp(r'\s+')).any((part) => part == right),
      '|=' => left == right || left.startsWith('$right-'),
      '^=' => right.isNotEmpty && left.startsWith(right),
      r'$=' => right.isNotEmpty && left.endsWith(right),
      '*=' => right.isNotEmpty && left.contains(right),
      _ => false,
    };
  }

  static bool _matchesPseudo(dom.Element element, _PseudoSelector pseudo) {
    final argument = pseudo.argument ?? '';
    switch (pseudo.name) {
      case 'first-child':
        return element.previousElementSibling == null;
      case 'last-child':
        return element.nextElementSibling == null;
      case 'only-child':
        return element.previousElementSibling == null &&
            element.nextElementSibling == null;
      case 'empty':
        return element.nodes.every((node) {
          if (node is dom.Element) {
            return false;
          }
          return node is dom.Text ? node.data.isEmpty : true;
        });
      case 'root':
        return element.parentNode is dom.Document || element.parentNode == null;
      case 'nth-child':
        final siblings = _elementSiblings(element);
        final index = siblings.indexOf(element) + 1;
        return _matchesAnPlusB(argument, index);
      case 'nth-last-child':
        final siblings = _elementSiblings(element);
        final index = siblings.length - siblings.indexOf(element);
        return _matchesAnPlusB(argument, index);
      case 'contains':
        final needle = _unquote(argument).toLowerCase();
        return bookSourceInlineText(
          element.text,
        ).toLowerCase().contains(needle);
      case 'containsOwn':
        final needle = _unquote(argument).toLowerCase();
        return _ownText(element).toLowerCase().contains(needle);
      case 'matches':
        final pattern = _parseRegexArgument(argument);
        return pattern.hasMatch(bookSourceInlineText(element.text));
      case 'has':
        final inner = argument.trim();
        if (inner.isEmpty) {
          return false;
        }
        return BookSourceCss.query(
          element,
          inner,
          includeSelf: false,
        ).isNotEmpty;
      case 'not':
        return !_matchesSelector(element, argument.trim());
      default:
        throw BookSourceCssException('暂不支持 CSS 伪类 :${pseudo.name}');
    }
  }

  static bool _matchesSelector(dom.Element element, String selector) {
    if (selector.isEmpty) {
      return false;
    }
    final _SelectorList parsed;
    try {
      parsed = _parseCache.putIfAbsent(
        selector,
        () => _parseSelectorList(selector),
      );
    } on FormatException {
      return false;
    }

    if (parsed.selectors.length == 1 &&
        parsed.selectors.first.steps.length == 1) {
      final compound = parsed.selectors.first.steps.first.compound;
      if (!_matchesBasics(element, compound)) {
        return false;
      }
      for (final pseudo in compound.pseudos) {
        if (pseudo.name == 'eq' ||
            pseudo.name == 'lt' ||
            pseudo.name == 'gt' ||
            pseudo.name == 'first' ||
            pseudo.name == 'last') {
          return false;
        }
        if (!_matchesPseudo(element, pseudo)) {
          return false;
        }
      }
      return true;
    }

    final root = _rootNodeOf(element);
    return BookSourceCss.query(
      root,
      selector,
      includeSelf: true,
    ).any((candidate) => identical(candidate, element));
  }

  static List<dom.Element> _elementSiblings(dom.Element element) {
    final parent = element.parentNode;
    if (parent == null) {
      return <dom.Element>[element];
    }
    return parent.nodes.whereType<dom.Element>().toList();
  }

  static bool _matchesAnPlusB(String expression, int index) {
    final normalized = expression.replaceAll(' ', '').toLowerCase();
    if (normalized == 'odd') {
      return index.isOdd;
    }
    if (normalized == 'even') {
      return index.isEven;
    }
    final literal = int.tryParse(normalized);
    if (literal != null) {
      return index == literal;
    }
    final match = RegExp(r'^([+-]?\d*)n([+-]\d+)?$').firstMatch(normalized);
    if (match == null) {
      return false;
    }
    final coefficientText = match.group(1) ?? '';
    final a = coefficientText.isEmpty || coefficientText == '+'
        ? 1
        : coefficientText == '-'
        ? -1
        : int.parse(coefficientText);
    final b = int.tryParse(match.group(2) ?? '0') ?? 0;
    if (a == 0) {
      return index == b;
    }
    final difference = index - b;
    if (difference % a != 0) {
      return false;
    }
    return difference ~/ a >= 0;
  }

  static String _ownText(dom.Element element) {
    final buffer = StringBuffer();
    for (final node in element.nodes) {
      if (node is dom.Text) {
        buffer.write(node.data);
      }
    }
    return bookSourceInlineText(buffer.toString());
  }

  static RegExp _parseRegexArgument(String rawArgument) {
    final argument = rawArgument.trim();
    if (argument.length >= 2 && argument.startsWith('/')) {
      final lastSlash = argument.lastIndexOf('/');
      if (lastSlash > 0) {
        final pattern = argument.substring(1, lastSlash);
        final flags = argument.substring(lastSlash + 1);
        return RegExp(
          pattern,
          caseSensitive: !flags.contains('i'),
          multiLine: flags.contains('m'),
          dotAll: flags.contains('s'),
        );
      }
    }
    return RegExp(_unquote(argument));
  }

  static Iterable<dom.Element> _descendants(dom.Node root) sync* {
    for (final node in root.nodes) {
      if (node is dom.Element) {
        yield node;
        yield* _descendants(node);
      }
    }
  }

  static List<dom.Element> _related(
    List<dom.Element> current,
    _Combinator combinator,
  ) {
    final result = <dom.Element>[];
    for (final element in current) {
      switch (combinator) {
        case _Combinator.descendant:
          result.addAll(_descendants(element));
          break;
        case _Combinator.child:
          result.addAll(element.children);
          break;
        case _Combinator.adjacentSibling:
          final sibling = element.nextElementSibling;
          if (sibling != null) {
            result.add(sibling);
          }
          break;
        case _Combinator.generalSibling:
          var sibling = element.nextElementSibling;
          while (sibling != null) {
            result.add(sibling);
            sibling = sibling.nextElementSibling;
          }
          break;
      }
    }
    return result;
  }

  static List<dom.Element> _dedupe(List<dom.Element> elements) {
    final seen = HashSet<dom.Element>.identity();
    final result = <dom.Element>[];
    for (final element in elements) {
      if (seen.add(element)) {
        result.add(element);
      }
    }
    return result;
  }

  static dom.Node _rootNodeOf(dom.Node node) {
    var current = node;
    while (current.parentNode != null) {
      current = current.parentNode!;
    }
    return current;
  }

  static String _unquote(String value) {
    final trimmed = value.trim();
    if (trimmed.length >= 2) {
      final first = trimmed[0];
      final last = trimmed[trimmed.length - 1];
      if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
        return trimmed.substring(1, trimmed.length - 1);
      }
    }
    return trimmed;
  }

  static _SelectorList _parseSelectorList(String selector) {
    final groups = splitBookSourceTopLevel(
      selector,
      ',',
    ).map((group) => group.trim()).where((group) => group.isNotEmpty).toList();
    if (groups.isEmpty) {
      throw const FormatException('选择器为空');
    }
    return _SelectorList(
      groups.map(_parseComplexSelector).toList(growable: false),
    );
  }

  static _ComplexSelector _parseComplexSelector(String selector) {
    final steps = <_SelectorStep>[];
    var index = 0;
    _Combinator? pendingCombinator;

    while (index < selector.length) {
      final parsed = _parseCompound(selector, index);
      steps.add(
        _SelectorStep(combinator: pendingCombinator, compound: parsed.compound),
      );
      index = parsed.nextIndex;

      var sawWhitespace = false;
      while (index < selector.length && _isWhitespace(selector[index])) {
        sawWhitespace = true;
        index += 1;
      }
      if (index >= selector.length) {
        break;
      }

      final char = selector[index];
      if (char == '>' || char == '+' || char == '~') {
        pendingCombinator = switch (char) {
          '>' => _Combinator.child,
          '+' => _Combinator.adjacentSibling,
          _ => _Combinator.generalSibling,
        };
        index += 1;
        while (index < selector.length && _isWhitespace(selector[index])) {
          index += 1;
        }
      } else if (sawWhitespace) {
        pendingCombinator = _Combinator.descendant;
      } else {
        throw FormatException('意外的字符 "$char"');
      }
    }

    if (steps.isEmpty) {
      throw const FormatException('选择器为空');
    }
    return _ComplexSelector(steps);
  }

  static _CompoundParseResult _parseCompound(String selector, int start) {
    var index = start;
    String? tag;
    String? id;
    final classes = <String>[];
    final attributes = <_AttributeSelector>[];
    final pseudos = <_PseudoSelector>[];

    while (index < selector.length) {
      final char = selector[index];
      if (_isWhitespace(char) || char == '>' || char == '+' || char == '~') {
        break;
      }
      if (char == '*') {
        tag = '*';
        index += 1;
        continue;
      }
      if (char == '#') {
        final ident = _readIdentifier(selector, index + 1);
        if (ident.value.isEmpty) {
          throw FormatException('无效的 id 选择器');
        }
        id = ident.value;
        index = ident.nextIndex;
        continue;
      }
      if (char == '.') {
        final ident = _readIdentifier(selector, index + 1);
        if (ident.value.isEmpty) {
          throw FormatException('无效的 class 选择器');
        }
        classes.add(ident.value);
        index = ident.nextIndex;
        continue;
      }
      if (char == '[') {
        final balanced = _readBalanced(selector, index, '[', ']');
        attributes.add(_parseAttribute(balanced.content));
        index = balanced.nextIndex;
        continue;
      }
      if (char == ':') {
        var cursor = index + 1;
        var pseudoElement = false;
        if (cursor < selector.length && selector[cursor] == ':') {
          pseudoElement = true;
          cursor += 1;
        }
        final name = _readIdentifier(selector, cursor);
        if (name.value.isEmpty) {
          throw FormatException('无效的伪类选择器');
        }
        cursor = name.nextIndex;
        String? argument;
        if (cursor < selector.length && selector[cursor] == '(') {
          final balanced = _readBalanced(selector, cursor, '(', ')');
          argument = balanced.content;
          cursor = balanced.nextIndex;
        }
        if (!pseudoElement) {
          pseudos.add(
            _PseudoSelector(name.value.toLowerCase(), argument?.trim()),
          );
        }
        index = cursor;
        continue;
      }
      if (_isIdentifierChar(char) || char == '\\') {
        final ident = _readIdentifier(selector, index);
        if (ident.value.isEmpty) {
          throw FormatException('无效的标签选择器');
        }
        tag = ident.value.toLowerCase();
        index = ident.nextIndex;
        continue;
      }
      throw FormatException('意外的字符 "$char"');
    }

    if (index == start ||
        (tag == null &&
            id == null &&
            classes.isEmpty &&
            attributes.isEmpty &&
            pseudos.isEmpty)) {
      throw const FormatException('选择器为空');
    }

    return _CompoundParseResult(
      _CompoundSelector(
        tag: tag,
        id: id,
        classes: classes,
        attributes: attributes,
        pseudos: pseudos,
      ),
      index,
    );
  }

  static _IdentifierResult _readIdentifier(String selector, int start) {
    final buffer = StringBuffer();
    var index = start;
    while (index < selector.length) {
      final char = selector[index];
      if (char == '\\' && index + 1 < selector.length) {
        buffer.write(selector[index + 1]);
        index += 2;
        continue;
      }
      if (!_isIdentifierChar(char)) {
        break;
      }
      buffer.write(char);
      index += 1;
    }
    return _IdentifierResult(buffer.toString(), index);
  }

  static bool _isIdentifierChar(String char) {
    if (_isWhitespace(char)) {
      return false;
    }
    return !const <String>{
      '#',
      '.',
      '[',
      ']',
      ':',
      '>',
      '+',
      '~',
      ',',
      '(',
      ')',
      '*',
      '=',
      '"',
      "'",
    }.contains(char);
  }

  static _BalancedResult _readBalanced(
    String selector,
    int start,
    String open,
    String close,
  ) {
    var depth = 0;
    var index = start;
    String? quote;
    while (index < selector.length) {
      final char = selector[index];
      if (quote != null) {
        if (char == '\\' && index + 1 < selector.length) {
          index += 2;
          continue;
        }
        if (char == quote) {
          quote = null;
        }
        index += 1;
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
        index += 1;
        continue;
      }
      if (char == open) {
        depth += 1;
        index += 1;
        continue;
      }
      if (char == close) {
        depth -= 1;
        if (depth == 0) {
          return _BalancedResult(
            selector.substring(start + 1, index),
            index + 1,
          );
        }
        index += 1;
        continue;
      }
      index += 1;
    }
    throw FormatException('缺少配对的 "$close"');
  }

  static _AttributeSelector _parseAttribute(String content) {
    final match = RegExp(
      r'''^\s*([^\s~|^$*!=]+)\s*(?:([~|^$*!]?=)\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^\s\]]+))(?:\s+([iIsS]))?)?\s*$''',
    ).firstMatch(content);
    if (match == null) {
      throw FormatException('无效的属性选择器：[$content]');
    }
    final rawValue = match.group(3) ?? match.group(4) ?? match.group(5) ?? '';
    final value = rawValue
        .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1) ?? '')
        .replaceAll(r'\"', '"')
        .replaceAll(r"\'", "'");
    return _AttributeSelector(
      name: match.group(1)!.toLowerCase(),
      operator: match.group(2),
      value: value,
      caseInsensitive: match.group(6)?.toLowerCase() == 'i',
    );
  }

  static bool _isWhitespace(String char) {
    return char.trim().isEmpty;
  }
}

class _SelectorList {
  const _SelectorList(this.selectors);

  final List<_ComplexSelector> selectors;
}

class _ComplexSelector {
  const _ComplexSelector(this.steps);

  final List<_SelectorStep> steps;
}

class _SelectorStep {
  const _SelectorStep({required this.combinator, required this.compound});

  final _Combinator? combinator;
  final _CompoundSelector compound;
}

enum _Combinator { descendant, child, adjacentSibling, generalSibling }

class _CompoundSelector {
  const _CompoundSelector({
    required this.tag,
    required this.id,
    required this.classes,
    required this.attributes,
    required this.pseudos,
  });

  final String? tag;
  final String? id;
  final List<String> classes;
  final List<_AttributeSelector> attributes;
  final List<_PseudoSelector> pseudos;
}

class _AttributeSelector {
  const _AttributeSelector({
    required this.name,
    required this.operator,
    required this.value,
    required this.caseInsensitive,
  });

  final String name;
  final String? operator;
  final String value;
  final bool caseInsensitive;
}

class _PseudoSelector {
  const _PseudoSelector(this.name, this.argument);

  final String name;
  final String? argument;
}

class _CompoundParseResult {
  const _CompoundParseResult(this.compound, this.nextIndex);

  final _CompoundSelector compound;
  final int nextIndex;
}

class _IdentifierResult {
  const _IdentifierResult(this.value, this.nextIndex);

  final String value;
  final int nextIndex;
}

class _BalancedResult {
  const _BalancedResult(this.content, this.nextIndex);

  final String content;
  final int nextIndex;
}

class _ElementOrder {
  _ElementOrder(dom.Node root) {
    var index = 0;
    void visit(dom.Node node) {
      if (node is dom.Element) {
        _positions[node] = index++;
      }
      for (final child in node.nodes) {
        visit(child);
      }
    }

    visit(root);
  }

  final Map<dom.Element, int> _positions = Map<dom.Element, int>.identity();

  void sort(List<dom.Element> elements) {
    elements.sort((a, b) {
      final left = _positions[a] ?? 1 << 30;
      final right = _positions[b] ?? 1 << 30;
      return left.compareTo(right);
    });
  }
}
