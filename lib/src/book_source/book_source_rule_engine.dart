import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'book_source_css.dart';
import 'book_source_utils.dart';

class BookSourceRuleException implements Exception {
  const BookSourceRuleException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Parsed HTTP payload plus the URL it came from.
class BookSourceDocument {
  BookSourceDocument({required this.rawText, required this.baseUri});

  final String rawText;
  final Uri baseUri;

  dom.Document? _htmlDocument;
  Object? _jsonValue;
  bool _jsonParsed = false;

  dom.Document get htmlDocument {
    return _htmlDocument ??= html_parser.parse(rawText);
  }

  bool get hasJson {
    _ensureJsonParsed();
    return _jsonValue is Map || _jsonValue is List;
  }

  Object? get jsonValue {
    _ensureJsonParsed();
    return _jsonValue;
  }

  void _ensureJsonParsed() {
    if (_jsonParsed) {
      return;
    }
    _jsonParsed = true;
    final trimmed = rawText.trimLeft();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      return;
    }
    try {
      final decoded = jsonDecode(rawText);
      if (decoded is Map || decoded is List) {
        _jsonValue = decoded;
      }
    } catch (_) {
      // Not JSON; HTML rules will be used instead.
    }
  }
}

/// Evaluates Legado-style declarative extraction rules.
///
/// Supported rule families:
/// * jsoup default syntax (`class.x@tag.a.0@href`, `id.list@tag.dd@tag.a`)
/// * CSS selectors (`@css:`, `@@`, or bare CSS) with jsoup extensions
/// * JSONPath (`@json:`, `$...`)
/// * All-in-one regex (`:pattern`) and `##regex##replacement###` cleanup
/// * `||`, `&&`, `%%`, `@@` composition
///
/// XPath and JavaScript rules raise a [BookSourceRuleException] with a clear
/// message so the UI can show which source needs them.
class BookSourceRuleEngine {
  const BookSourceRuleEngine();

  List<Object?> evaluateList(
    BookSourceDocument document,
    String rule, {
    Object? scope,
  }) {
    var workingRule = rule.trim();
    if (workingRule.isEmpty) {
      return const <Object?>[];
    }

    var reverse = false;
    if (workingRule.startsWith('-') && !workingRule.startsWith('--')) {
      reverse = true;
      workingRule = workingRule.substring(1).trim();
    }

    final values = <Object?>[];
    for (final value in _evaluateRule(
      document,
      scope,
      workingRule,
      wantList: true,
    )) {
      if (value is List) {
        values.addAll(value);
      } else {
        values.add(value);
      }
    }
    final cleaned = values
        .where(
          (value) =>
              value != null && (value is! String || value.trim().isNotEmpty),
        )
        .toList(growable: false);
    return reverse ? cleaned.reversed.toList(growable: false) : cleaned;
  }

  String evaluateString(
    BookSourceDocument document,
    String rule, {
    Object? scope,
  }) {
    final values = _evaluateRule(document, scope, rule.trim(), wantList: false);
    for (final value in values) {
      final text = _stringifyValue(value).trim();
      if (text.isNotEmpty) {
        return text;
      }
    }
    return '';
  }

  /// Evaluates a rule and joins every non-empty result with [separator].
  ///
  /// Useful for chapter content rules that match several paragraph elements.
  String evaluateJoinedString(
    BookSourceDocument document,
    String rule, {
    Object? scope,
    String separator = '\n',
  }) {
    final values = _evaluateRule(document, scope, rule.trim(), wantList: false);
    final parts = <String>[];
    for (final value in values) {
      final text = _stringifyValue(value).trim();
      if (text.isNotEmpty) {
        parts.add(text);
      }
    }
    return parts.join(separator);
  }

  /// Evaluates a rule into a list of non-empty strings, resolving anchors.
  List<String> evaluateStringList(
    BookSourceDocument document,
    String rule, {
    Object? scope,
  }) {
    final results = <String>[];
    for (final value in evaluateList(document, rule, scope: scope)) {
      String text;
      if (value is dom.Element) {
        final attribute =
            value.attributes['href'] ??
            value.attributes['value'] ??
            value.attributes['src'] ??
            '';
        if (attribute.trim().isNotEmpty) {
          text = resolveBookSourceUrl(attribute, document.baseUri);
        } else {
          text = bookSourceInlineText(value.text);
        }
      } else {
        text = _stringifyValue(value).trim();
      }
      if (text.isNotEmpty) {
        results.add(text);
      }
    }
    return results;
  }

  List<Object?> _evaluateRule(
    BookSourceDocument document,
    Object? scope,
    String rawRule, {
    required bool wantList,
  }) {
    final rule = rawRule.trim();
    if (rule.isEmpty) {
      return const <Object?>[];
    }

    final split = _splitRegexTail(rule);
    final core = split.core.trim();
    final regexSpec = split.tail == null
        ? null
        : parseBookSourceRegexSpec(split.tail!);

    if (core.isEmpty) {
      final input = _rawTextForScope(scope, document);
      if (regexSpec == null) {
        return <Object?>[input.trim()];
      }
      final transformed = regexSpec.onlyFirst
          ? extractBookSourceFirstRegexMatch(input, regexSpec)
          : applyBookSourceRegexSpec(input, regexSpec);
      return <Object?>[transformed.trim()];
    }

    if (_containsScriptRule(core)) {
      throw BookSourceRuleException('该规则使用了暂不支持的 JavaScript：$core');
    }

    final alternatives = splitBookSourceTopLevel(core, '||');
    if (wantList) {
      for (final alternative in alternatives) {
        final values = _evaluateAlternative(
          document,
          scope,
          alternative,
          wantList: true,
        );
        final transformed = regexSpec == null
            ? values
            : _applyRegexToList(values, regexSpec);
        final filtered = transformed
            .where(
              (value) =>
                  value != null &&
                  (value is! String || value.trim().isNotEmpty),
            )
            .toList(growable: false);
        if (filtered.isNotEmpty) {
          return filtered;
        }
      }
      return const <Object?>[];
    }

    List<Object?> firstValues = const <Object?>[];
    var hasFirst = false;
    for (final alternative in alternatives) {
      final values = _evaluateAlternative(
        document,
        scope,
        alternative,
        wantList: false,
      );
      final transformed = regexSpec == null
          ? values
          : _applyRegexToList(values, regexSpec);
      if (!hasFirst) {
        firstValues = transformed;
        hasFirst = true;
      }
      if (transformed.any(
        (value) =>
            value != null && (value is! String || value.trim().isNotEmpty),
      )) {
        return transformed;
      }
    }
    return firstValues;
  }

  List<Object?> _evaluateAlternative(
    BookSourceDocument document,
    Object? scope,
    String alternative, {
    required bool wantList,
  }) {
    final pieces = splitBookSourceOperators(alternative, const <String>[
      '&&',
      '%%',
    ]);
    var combined = <Object?>[];

    for (final piece in pieces) {
      final text = piece.text.trim();
      if (text.isEmpty) {
        continue;
      }
      final values = _evaluatePipeline(
        document,
        scope,
        text,
        wantList: wantList,
      );
      if (combined.isEmpty) {
        combined = List<Object?>.from(values);
        continue;
      }

      if (piece.operator == '&&') {
        if (wantList) {
          combined = <Object?>[...combined, ...values];
        } else {
          combined = <Object?>[_joinScalarLists(combined, values)];
        }
      } else {
        if (wantList) {
          combined = _interleave(combined, values);
        } else {
          combined = <Object?>[_joinScalarLists(combined, values)];
        }
      }
    }
    return combined;
  }

  List<Object?> _evaluatePipeline(
    BookSourceDocument document,
    Object? scope,
    String rawRule, {
    required bool wantList,
  }) {
    final rule = rawRule.trim();
    if (rule.isEmpty) {
      return const <Object?>[];
    }

    if (rule.startsWith('@@')) {
      return _evaluateCssPipeline(
        document,
        scope,
        rule.substring(2).trim(),
        wantList: wantList,
      );
    }

    final chain = rule.contains('@@')
        ? splitBookSourceTopLevel(rule, '@@')
        : <String>[rule];
    if (chain.length > 1) {
      final first = _evaluatePipeline(
        document,
        scope,
        chain.first.trim(),
        wantList: true,
      );
      final tail = chain
          .skip(1)
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .join('@@');
      final results = <Object?>[];
      for (final item in first) {
        results.addAll(
          _evaluatePipeline(document, item, tail, wantList: wantList),
        );
      }
      return results;
    }

    final lower = rule.toLowerCase();
    if (lower.startsWith('@get:') || lower.startsWith('@put:')) {
      throw const BookSourceRuleException('暂不支持 @get / @put 变量规则');
    }
    if (lower.startsWith('@css:')) {
      return _evaluateCssPipeline(
        document,
        scope,
        rule.substring(5).trim(),
        wantList: wantList,
      );
    }
    if (lower.startsWith('@json:')) {
      return _evaluateJsonPipeline(
        document,
        scope,
        rule.substring(6).trim(),
        wantList: wantList,
      );
    }
    if (lower.startsWith('@xpath:') ||
        rule.startsWith('//') ||
        lower.startsWith('/html')) {
      throw BookSourceRuleException('暂不支持 XPath 规则：$rule');
    }
    if (lower.startsWith('@js:') || _containsScriptRule(rule)) {
      throw BookSourceRuleException('暂不支持 JavaScript 规则：$rule');
    }
    if (rule.startsWith(':') && !rule.startsWith('::')) {
      return _evaluateAllInOne(
        document,
        scope,
        rule.substring(1),
        wantList: wantList,
      );
    }
    if (rule == r'$' ||
        rule.startsWith(r'$.') ||
        rule.startsWith(r'$[') ||
        rule.startsWith(r'$..')) {
      return _evaluateJsonPipeline(document, scope, rule, wantList: wantList);
    }
    if (_isAccessorOnly(rule)) {
      return _evaluateAccessorOnly(document, scope, rule, wantList: wantList);
    }
    if (_looksLikeDefaultRule(rule)) {
      return _evaluateDefaultPipeline(
        document,
        scope,
        rule,
        wantList: wantList,
      );
    }
    if (_isJsonScope(scope) && _looksLikeJsonKeyRule(rule)) {
      return _evaluateJsonPipeline(
        document,
        scope,
        '\$.$rule',
        wantList: wantList,
      );
    }
    return _evaluateCssPipeline(document, scope, rule, wantList: wantList);
  }

  // ---------------------------------------------------------------------------
  // CSS / jsoup default rules
  // ---------------------------------------------------------------------------

  List<Object?> _evaluateCssPipeline(
    BookSourceDocument document,
    Object? scope,
    String selectorRule, {
    required bool wantList,
  }) {
    final body = selectorRule.trim();
    if (body.isEmpty) {
      return const <Object?>[];
    }

    final segments = splitBookSourceTopLevel(body, '@');
    String selector;
    String? accessor;
    if (segments.length > 1) {
      selector = segments.sublist(0, segments.length - 1).join('@').trim();
      final rawAccessor = segments.last.trim();
      accessor = rawAccessor.isEmpty ? null : rawAccessor;
    } else {
      selector = body;
    }

    if (selector.isEmpty) {
      return accessor == null
          ? const <Object?>[]
          : _evaluateAccessorOnly(
              document,
              scope,
              '@$accessor',
              wantList: wantList,
            );
    }

    final elements = _queryHtml(document, scope, selector);
    if (accessor != null) {
      return _extractAccessor(document, elements, accessor);
    }
    if (wantList) {
      return elements.cast<Object?>();
    }
    return _extractAccessor(document, elements, 'text');
  }

  List<dom.Element> _queryHtml(
    BookSourceDocument document,
    Object? scope,
    String selector,
  ) {
    if (scope == null || scope is BookSourceDocument) {
      return BookSourceCss.query(
        document.htmlDocument,
        selector,
        includeSelf: false,
      );
    }
    final effectiveScope = scope;
    if (effectiveScope is dom.Element) {
      return BookSourceCss.query(effectiveScope, selector, includeSelf: true);
    }
    if (effectiveScope is dom.Document) {
      return BookSourceCss.query(effectiveScope, selector, includeSelf: false);
    }
    if (effectiveScope is String) {
      final fragment = html_parser.parseFragment(effectiveScope);
      return BookSourceCss.query(fragment, selector, includeSelf: false);
    }
    throw const BookSourceRuleException('当前响应不是 HTML，请检查书源规则');
  }

  List<Object?> _evaluateAccessorOnly(
    BookSourceDocument document,
    Object? scope,
    String rule, {
    required bool wantList,
  }) {
    final accessor = rule.startsWith('@')
        ? rule.substring(1).trim()
        : rule.trim();
    if (accessor.isEmpty) {
      return const <Object?>[];
    }

    if (scope is dom.Element) {
      return _extractAccessor(document, <dom.Element>[scope], accessor);
    }
    if (scope is dom.Document) {
      final root = scope.documentElement;
      return root == null
          ? const <Object?>[]
          : _extractAccessor(document, <dom.Element>[root], accessor);
    }
    if (scope is String) {
      final lower = accessor.toLowerCase();
      if (lower == 'html' ||
          lower == 'innerhtml' ||
          lower == 'outerhtml' ||
          lower == 'outherhtml' ||
          lower == 'all') {
        return <Object?>[scope.trim()];
      }
      final fragment = html_parser.parseFragment(scope);
      final rootElements = fragment.nodes.whereType<dom.Element>().toList();
      if (lower == 'text' || lower == 'owntext' || lower == 'textnodes') {
        if (rootElements.isEmpty) {
          return <Object?>[bookSourceInlineText(fragment.text ?? '')];
        }
        return _extractAccessor(document, rootElements, accessor);
      }
      if (rootElements.isEmpty) {
        return const <Object?>[];
      }
      return _extractAccessor(document, rootElements, accessor);
    }
    if (scope == null || scope is BookSourceDocument) {
      final root = document.htmlDocument.documentElement;
      if (root == null) {
        return accessor.toLowerCase() == 'text'
            ? <Object?>[bookSourceInlineText(document.rawText)]
            : const <Object?>[];
      }
      return _extractAccessor(document, <dom.Element>[root], accessor);
    }
    return const <Object?>[];
  }

  List<Object?> _evaluateDefaultPipeline(
    BookSourceDocument document,
    Object? scope,
    String rule, {
    required bool wantList,
  }) {
    final tokens = splitBookSourceTopLevel(
      rule,
      '@',
    ).map((token) => token.trim()).toList();
    if (tokens.isEmpty || tokens.first.isEmpty) {
      return _evaluateCssPipeline(document, scope, rule, wantList: wantList);
    }

    var stepTokens = tokens;
    String? accessor;
    if (tokens.length > 1 && !_isDefaultSelectionStep(tokens.last)) {
      accessor = tokens.last;
      stepTokens = tokens.sublist(0, tokens.length - 1);
    }

    var current = <dom.Element>[];
    for (var index = 0; index < stepTokens.length; index += 1) {
      final token = stepTokens[index];
      if (token.isEmpty) {
        continue;
      }

      final lowerToken = token.toLowerCase();
      final bareIndexToken = token.startsWith('[') && token.endsWith(']')
          ? token.substring(1, token.length - 1)
          : token;
      if (_isIndexExpression(bareIndexToken)) {
        if (index == 0) {
          throw BookSourceRuleException('无效的默认规则步骤：$token');
        }
        current = _applyDefaultIndex(current, bareIndexToken);
        continue;
      }
      if (lowerToken == 'children' || lowerToken.startsWith('children.')) {
        final children = index == 0
            ? _defaultChildrenOfScope(document, scope)
            : _dedupeElements(current.expand((element) => element.children));
        final indexExpression = lowerToken == 'children'
            ? null
            : token.substring('children.'.length);
        current = indexExpression == null
            ? children
            : _applyDefaultIndex(children, indexExpression);
        continue;
      }

      final parsed = _parseDefaultSelectionStep(token);
      List<dom.Element> next;
      if (index == 0) {
        next = _queryHtmlForDefaultStep(
          document,
          scope,
          parsed.selector,
          includeSelf: true,
        );
      } else {
        if (current.isEmpty) {
          return const <Object?>[];
        }
        final collected = <dom.Element>[];
        for (final parent in current) {
          collected.addAll(
            BookSourceCss.query(parent, parsed.selector, includeSelf: false),
          );
        }
        next = _dedupeElements(collected);
      }
      current = parsed.index == null
          ? next
          : _applyDefaultIndex(next, parsed.index!);
      if (current.isEmpty && index < stepTokens.length - 1) {
        return const <Object?>[];
      }
    }

    if (accessor != null) {
      return _extractAccessor(document, current, accessor);
    }
    if (wantList) {
      return current.cast<Object?>();
    }
    return _extractAccessor(document, current, 'text');
  }

  List<dom.Element> _queryHtmlForDefaultStep(
    BookSourceDocument document,
    Object? scope,
    String selector, {
    required bool includeSelf,
  }) {
    if (scope is dom.Element) {
      return BookSourceCss.query(scope, selector, includeSelf: includeSelf);
    }
    if (scope is dom.Document) {
      return BookSourceCss.query(scope, selector, includeSelf: false);
    }
    if (scope == null || scope is BookSourceDocument) {
      return BookSourceCss.query(
        document.htmlDocument,
        selector,
        includeSelf: false,
      );
    }
    if (scope is String) {
      final fragment = html_parser.parseFragment(scope);
      return BookSourceCss.query(fragment, selector, includeSelf: false);
    }
    throw const BookSourceRuleException('当前响应不是 HTML，请检查书源规则');
  }

  List<dom.Element> _defaultChildrenOfScope(
    BookSourceDocument document,
    Object? scope,
  ) {
    if (scope is dom.Element) {
      return List<dom.Element>.from(scope.children);
    }
    if (scope is String) {
      final fragment = html_parser.parseFragment(scope);
      return fragment.nodes.whereType<dom.Element>().toList();
    }
    if (scope is dom.Document) {
      final root = scope.documentElement;
      return root == null
          ? <dom.Element>[]
          : List<dom.Element>.from(root.children);
    }
    if (scope == null || scope is BookSourceDocument) {
      final root = document.htmlDocument.documentElement;
      return root == null
          ? <dom.Element>[]
          : List<dom.Element>.from(root.children);
    }
    return const <dom.Element>[];
  }

  _DefaultStep _parseDefaultSelectionStep(String token) {
    final lower = token.toLowerCase();
    String? prefix;
    for (final candidate in const <String>['class.', 'id.', 'tag.', 'text.']) {
      if (lower.startsWith(candidate)) {
        prefix = candidate.substring(0, candidate.length - 1);
        break;
      }
    }
    if (prefix == null) {
      throw BookSourceRuleException('无效的默认规则步骤：$token');
    }

    var rest = token.substring(prefix.length + 1);
    String? indexExpression;

    final bracketMatch = RegExp(r'\[([^\[\]]+)\]\s*$').firstMatch(rest);
    if (bracketMatch != null && _isIndexExpression(bracketMatch.group(1)!)) {
      indexExpression = bracketMatch.group(1)!;
      rest = rest.substring(0, bracketMatch.start);
    } else {
      final dotMatch = RegExp(
        r'\.(!?(?:-?\d+(?::-?\d*){0,2}(?:,-?\d+)*))\s*$',
      ).firstMatch(rest);
      if (dotMatch != null) {
        indexExpression = dotMatch.group(1)!;
        rest = rest.substring(0, dotMatch.start);
      }
    }
    rest = rest.trim();

    final selector = switch (prefix) {
      'class' => rest.isEmpty ? '*' : '.$rest',
      'id' => rest.isEmpty ? '*' : '#$rest',
      'tag' => rest.isEmpty ? '*' : rest,
      'text' => rest.isEmpty ? '*' : '*:containsOwn($rest)',
      _ => '*',
    };
    return _DefaultStep(selector: selector, index: indexExpression);
  }

  List<dom.Element> _applyDefaultIndex(
    List<dom.Element> elements,
    String expression,
  ) {
    final indices = _resolveIndexExpression(elements.length, expression);
    return <dom.Element>[
      for (final index in indices)
        if (index >= 0 && index < elements.length) elements[index],
    ];
  }

  List<int> _resolveIndexExpression(int length, String rawExpression) {
    final expression = rawExpression.trim();
    if (expression.isEmpty) {
      return <int>[for (var index = 0; index < length; index += 1) index];
    }

    if (expression.startsWith('!')) {
      final excluded = _resolveIndexExpression(
        length,
        expression.substring(1),
      ).toSet();
      return <int>[
        for (var index = 0; index < length; index += 1)
          if (!excluded.contains(index)) index,
      ];
    }

    if (expression.contains(',')) {
      final seen = <int>{};
      final result = <int>[];
      for (final part in expression.split(',')) {
        for (final index in _resolveIndexExpression(length, part)) {
          if (seen.add(index)) {
            result.add(index);
          }
        }
      }
      return result;
    }

    if (expression.contains(':')) {
      return _resolveSliceExpression(length, expression);
    }

    final parsed = int.tryParse(expression);
    if (parsed == null) {
      throw BookSourceRuleException('无效的索引规则：$rawExpression');
    }
    final index = parsed < 0 ? length + parsed : parsed;
    return index >= 0 && index < length ? <int>[index] : const <int>[];
  }

  List<int> _resolveSliceExpression(int length, String expression) {
    final parts = expression.split(':');
    if (parts.length < 2 || parts.length > 3) {
      throw BookSourceRuleException('无效的切片规则：$expression');
    }
    final rawStart = parts[0].trim();
    final rawEnd = parts[1].trim();
    final rawStep = parts.length == 3 ? parts[2].trim() : null;

    int parsePart(String value) {
      final parsed = int.tryParse(value);
      if (parsed == null) {
        throw BookSourceRuleException('无效的切片规则：$expression');
      }
      return parsed;
    }

    if (rawStep == null) {
      var start = rawStart.isEmpty ? 0 : parsePart(rawStart);
      var end = rawEnd.isEmpty ? length : parsePart(rawEnd);
      if (start < 0) start += length;
      if (end < 0) end += length;

      if (rawStart.isNotEmpty && rawEnd.isNotEmpty && start > end) {
        final high = start.clamp(-1, length - 1);
        final low = end.clamp(-1, length - 1);
        return <int>[
          for (var index = high; index >= low && index >= 0; index -= 1) index,
        ];
      }
      final low = start.clamp(0, length);
      final high = end.clamp(0, length);
      return <int>[for (var index = low; index < high; index += 1) index];
    }

    final step = parsePart(rawStep);
    if (step == 0) {
      throw BookSourceRuleException('无效的切片规则：$expression');
    }

    final indices = <int>[];
    if (step > 0) {
      var start = rawStart.isEmpty ? 0 : parsePart(rawStart);
      var end = rawEnd.isEmpty ? length : parsePart(rawEnd);
      if (start < 0) start += length;
      if (end < 0) end += length;
      start = start.clamp(0, length);
      end = end.clamp(0, length);
      for (var index = start; index < end; index += step) {
        indices.add(index);
      }
    } else {
      var start = rawStart.isEmpty ? length - 1 : parsePart(rawStart);
      var end = rawEnd.isEmpty ? -1 : parsePart(rawEnd);
      if (rawStart.isNotEmpty && start < 0) start += length;
      if (rawEnd.isNotEmpty && end < 0) end += length;
      start = start.clamp(-1, length - 1);
      end = end.clamp(-1, length - 1);
      for (var index = start; index > end; index += step) {
        if (index >= 0 && index < length) {
          indices.add(index);
        }
      }
    }
    return indices;
  }

  List<Object?> _extractAccessor(
    BookSourceDocument document,
    List<dom.Element> elements,
    String rawAccessor,
  ) {
    final token = rawAccessor.trim().startsWith('@')
        ? rawAccessor.trim().substring(1).trim()
        : rawAccessor.trim();
    if (token.isEmpty || elements.isEmpty) {
      return const <Object?>[];
    }

    final lower = token.toLowerCase();
    if (lower == 'all') {
      return <Object?>[
        elements.map((element) => element.outerHtml).join('\n').trim(),
      ];
    }

    String? attributeName;
    if (lower.startsWith('attr(') && token.endsWith(')')) {
      attributeName = token.substring(5, token.length - 1).trim();
    } else if (lower != 'text' &&
        lower != 'textnodes' &&
        lower != 'owntext' &&
        lower != 'html' &&
        lower != 'innerhtml' &&
        lower != 'outerhtml' &&
        lower != 'outherhtml') {
      attributeName = token;
    }

    final values = <Object?>[];
    for (final element in elements) {
      String value;
      if (lower == 'text') {
        value = bookSourceInlineText(element.text);
      } else if (lower == 'owntext') {
        final buffer = StringBuffer();
        for (final node in element.nodes) {
          if (node is dom.Text) {
            buffer.write(node.data);
          }
        }
        value = bookSourceInlineText(buffer.toString());
      } else if (lower == 'textnodes') {
        final buffer = StringBuffer();
        void collect(dom.Node node) {
          for (final child in node.nodes) {
            if (child is dom.Text) {
              buffer.write(child.data);
            } else if (child is dom.Element) {
              collect(child);
            }
          }
        }

        collect(element);
        value = bookSourceInlineText(buffer.toString());
      } else if (lower == 'html' || lower == 'innerhtml') {
        value = element.innerHtml.trim();
      } else if (lower == 'outerhtml' || lower == 'outherhtml') {
        value = element.outerHtml.trim();
      } else {
        final name = attributeName ?? token;
        final normalizedName = name.toLowerCase();
        var attribute =
            element.attributes[normalizedName] ??
            element.attributes[name] ??
            '';
        if (normalizedName == 'href' ||
            normalizedName == 'src' ||
            normalizedName == 'action') {
          attribute = resolveBookSourceUrl(attribute, document.baseUri);
        }
        value = attribute.trim();
      }

      if (value.isNotEmpty) {
        values.add(value);
      }
    }
    return values;
  }

  // ---------------------------------------------------------------------------
  // JSONPath rules
  // ---------------------------------------------------------------------------

  List<Object?> _evaluateJsonPipeline(
    BookSourceDocument document,
    Object? scope,
    String rawPath, {
    required bool wantList,
  }) {
    var path = rawPath.trim();
    if (path.toLowerCase().startsWith('@json:')) {
      path = path.substring(6).trim();
    }
    if (path.isEmpty) {
      path = r'$';
    }

    final root = _jsonRootFor(document, scope);
    final values = _evaluateJsonPath(root, path);
    if (wantList) {
      final flattened = <Object?>[];
      for (final value in values) {
        if (value is List) {
          flattened.addAll(value);
        } else {
          flattened.add(value);
        }
      }
      return flattened;
    }
    return values;
  }

  Object? _jsonRootFor(BookSourceDocument document, Object? scope) {
    if (scope is Map || scope is List || scope is num || scope is bool) {
      return scope;
    }
    if (scope is String) {
      try {
        final decoded = jsonDecode(scope);
        if (decoded is Map || decoded is List) {
          return decoded;
        }
      } catch (_) {
        // Fall through to a clear error below.
      }
    }
    if (document.hasJson) {
      return document.jsonValue;
    }
    throw const BookSourceRuleException('响应不是有效的 JSON，无法应用 JSONPath 规则');
  }

  List<Object?> _evaluateJsonPath(Object? root, String rawPath) {
    final steps = _parseJsonPath(rawPath);
    var current = <Object?>[root];

    for (final step in steps) {
      final next = <Object?>[];
      if (step is _JsonPropertyStep) {
        for (final value in current) {
          _collectJsonProperty(
            value,
            step.name,
            next,
            recursive: step.recursive,
          );
        }
      } else if (step is _JsonWildcardStep) {
        for (final value in current) {
          _collectJsonWildcard(value, next, recursive: step.recursive);
        }
      } else if (step is _JsonIndexStep) {
        for (final value in current) {
          if (value is List) {
            final index = step.index < 0
                ? value.length + step.index
                : step.index;
            if (index >= 0 && index < value.length) {
              next.add(value[index]);
            }
          }
        }
      } else if (step is _JsonSliceStep) {
        for (final value in current) {
          if (value is List) {
            next.addAll(_sliceJsonList(value, step));
          }
        }
      } else if (step is _JsonUnionStep) {
        for (final value in current) {
          for (final item in step.items) {
            if (item is int && value is List) {
              final index = item < 0 ? value.length + item : item;
              if (index >= 0 && index < value.length) {
                next.add(value[index]);
              }
            } else if (item is String && value is Map) {
              if (value.containsKey(item)) {
                next.add(value[item]);
              }
            }
          }
        }
      } else if (step is _JsonFilterStep) {
        for (final value in current) {
          if (value is List) {
            for (final item in value) {
              if (_evaluateJsonFilterExpression(item, step.expression)) {
                next.add(item);
              }
            }
          } else if (value is Map) {
            for (final item in value.values) {
              if (_evaluateJsonFilterExpression(item, step.expression)) {
                next.add(item);
              }
            }
          }
        }
      }
      current = next;
      if (current.isEmpty) {
        break;
      }
    }
    return current;
  }

  void _collectJsonProperty(
    Object? value,
    String name,
    List<Object?> output, {
    required bool recursive,
  }) {
    if (value is Map) {
      if (value.containsKey(name)) {
        output.add(value[name]);
      }
      if (recursive) {
        for (final child in value.values) {
          _collectJsonProperty(child, name, output, recursive: true);
        }
      }
    } else if (value is List) {
      for (final child in value) {
        _collectJsonProperty(child, name, output, recursive: recursive);
      }
    }
  }

  void _collectJsonWildcard(
    Object? value,
    List<Object?> output, {
    required bool recursive,
  }) {
    if (value is Map) {
      for (final child in value.values) {
        output.add(child);
        if (recursive) {
          _collectJsonWildcard(child, output, recursive: true);
        }
      }
    } else if (value is List) {
      for (final child in value) {
        output.add(child);
        if (recursive) {
          _collectJsonWildcard(child, output, recursive: true);
        }
      }
    }
  }

  List<Object?> _sliceJsonList(List<dynamic> values, _JsonSliceStep step) {
    final length = values.length;
    final stepValue = step.step ?? 1;
    if (stepValue == 0) {
      throw const BookSourceRuleException('JSONPath 切片步长不能为 0');
    }
    final result = <Object?>[];
    if (stepValue > 0) {
      var start = step.start ?? 0;
      var end = step.end ?? length;
      if (start < 0) start += length;
      if (end < 0) end += length;
      start = start.clamp(0, length);
      end = end.clamp(0, length);
      for (var index = start; index < end; index += stepValue) {
        result.add(values[index]);
      }
    } else {
      var start = step.start ?? length - 1;
      var end = step.end ?? -1;
      if (step.start != null && start < 0) start += length;
      if (step.end != null && end < 0) end += length;
      start = start.clamp(-1, length - 1);
      end = end.clamp(-1, length - 1);
      for (var index = start; index > end; index += stepValue) {
        if (index >= 0 && index < length) {
          result.add(values[index]);
        }
      }
    }
    return result;
  }

  List<_JsonStep> _parseJsonPath(String rawPath) {
    var path = rawPath.trim();
    if (path == r'$') {
      return const <_JsonStep>[];
    }
    if (path.startsWith('.')) {
      path = '\$$path';
    } else if (path.startsWith('[')) {
      path = '\$$path';
    } else if (!path.startsWith(r'$')) {
      path = '\$.$path';
    }

    final steps = <_JsonStep>[];
    var index = 1;
    while (index < path.length) {
      if (path[index] == '.') {
        var recursive = false;
        index += 1;
        if (index < path.length && path[index] == '.') {
          recursive = true;
          index += 1;
        }
        if (index < path.length && path[index] == '[') {
          final balanced = _readJsonBracket(path, index);
          final bracketStep = _parseJsonBracketContent(balanced.content);
          if (recursive) {
            if (bracketStep is _JsonPropertyStep) {
              steps.add(
                _JsonPropertyStep(name: bracketStep.name, recursive: true),
              );
            } else if (bracketStep is _JsonWildcardStep) {
              steps.add(const _JsonWildcardStep(recursive: true));
            } else {
              throw BookSourceRuleException('不支持的 JSONPath：$rawPath');
            }
          } else {
            steps.add(bracketStep);
          }
          index = balanced.nextIndex;
          continue;
        }
        if (index < path.length && path[index] == '*') {
          steps.add(_JsonWildcardStep(recursive: recursive));
          index += 1;
          continue;
        }
        final start = index;
        while (index < path.length &&
            path[index] != '.' &&
            path[index] != '[') {
          index += 1;
        }
        final name = path.substring(start, index).trim();
        if (name.isEmpty) {
          throw BookSourceRuleException('无效的 JSONPath：$rawPath');
        }
        steps.add(
          _JsonPropertyStep(name: _unquoteJsonKey(name), recursive: recursive),
        );
        continue;
      }

      if (path[index] == '[') {
        final balanced = _readJsonBracket(path, index);
        steps.add(_parseJsonBracketContent(balanced.content));
        index = balanced.nextIndex;
        continue;
      }

      throw BookSourceRuleException('无效的 JSONPath：$rawPath');
    }
    return steps;
  }

  _JsonBracketResult _readJsonBracket(String path, int start) {
    var depth = 0;
    var index = start;
    String? quote;
    while (index < path.length) {
      final char = path[index];
      if (quote != null) {
        if (char == '\\' && index + 1 < path.length) {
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
      if (char == '[') {
        depth += 1;
        index += 1;
        continue;
      }
      if (char == ']') {
        depth -= 1;
        if (depth == 0) {
          return _JsonBracketResult(
            path.substring(start + 1, index),
            index + 1,
          );
        }
        index += 1;
        continue;
      }
      index += 1;
    }
    throw BookSourceRuleException('无效的 JSONPath：$path');
  }

  _JsonStep _parseJsonBracketContent(String rawContent) {
    final content = rawContent.trim();
    if (content == '*') {
      return const _JsonWildcardStep(recursive: false);
    }
    if (content.startsWith('?(') && content.endsWith(')')) {
      return _JsonFilterStep(content.substring(2, content.length - 1).trim());
    }

    final parts = splitBookSourceTopLevel(content, ',');
    if (parts.length > 1) {
      final items = <Object>[];
      for (final part in parts) {
        final trimmed = part.trim();
        final parsedInt = int.tryParse(trimmed);
        if (parsedInt != null) {
          items.add(parsedInt);
        } else {
          items.add(_unquoteJsonKey(trimmed));
        }
      }
      return _JsonUnionStep(items);
    }

    if (content.contains(':')) {
      final sliceParts = content.split(':');
      if (sliceParts.length > 3) {
        throw BookSourceRuleException('无效的 JSONPath 切片：[$content]');
      }
      int? parseOptional(String value) {
        final trimmed = value.trim();
        if (trimmed.isEmpty) {
          return null;
        }
        final parsed = int.tryParse(trimmed);
        if (parsed == null) {
          throw BookSourceRuleException('无效的 JSONPath 切片：[$content]');
        }
        return parsed;
      }

      return _JsonSliceStep(
        start: parseOptional(sliceParts[0]),
        end: sliceParts.length >= 2 ? parseOptional(sliceParts[1]) : null,
        step: sliceParts.length >= 3 ? parseOptional(sliceParts[2]) : null,
      );
    }

    final parsedInt = int.tryParse(content);
    if (parsedInt != null) {
      return _JsonIndexStep(parsedInt);
    }
    return _JsonPropertyStep(name: _unquoteJsonKey(content), recursive: false);
  }

  String _unquoteJsonKey(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= 2) {
      final first = trimmed[0];
      final last = trimmed[trimmed.length - 1];
      if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
        return trimmed
            .substring(1, trimmed.length - 1)
            .replaceAll(r'\"', '"')
            .replaceAll(r"\'", "'")
            .replaceAll(r'\\', r'\');
      }
    }
    return trimmed;
  }

  bool _evaluateJsonFilterExpression(Object? item, String rawExpression) {
    var expression = rawExpression.trim();
    while (expression.startsWith('(') &&
        expression.endsWith(')') &&
        _isWrappedByOuterParens(expression)) {
      expression = expression.substring(1, expression.length - 1).trim();
    }

    final orParts = splitBookSourceTopLevel(expression, '||');
    if (orParts.length > 1) {
      return orParts.any((part) => _evaluateJsonFilterExpression(item, part));
    }
    final andParts = splitBookSourceTopLevel(expression, '&&');
    if (andParts.length > 1) {
      return andParts.every(
        (part) => _evaluateJsonFilterExpression(item, part),
      );
    }
    if (expression.startsWith('!') && !expression.startsWith('!=')) {
      return !_evaluateJsonFilterExpression(item, expression.substring(1));
    }

    final comparison = RegExp(
      r'''^(.+?)\s*(==|!=|>=|<=|>|<|=~)\s*(.+)$''',
    ).firstMatch(expression);
    if (comparison == null) {
      final value = _readJsonFilterValue(item, expression.trim());
      return _isTruthyJsonValue(value);
    }

    final leftExpression = comparison.group(1)!.trim();
    final operator = comparison.group(2)!;
    final rightExpression = comparison.group(3)!.trim();
    final left = _readJsonFilterValue(item, leftExpression);
    final right = _parseJsonFilterLiteral(rightExpression);

    if (operator == '=~') {
      final pattern = right is RegExp
          ? right
          : RegExp(right.toString(), caseSensitive: false);
      return left != null && pattern.hasMatch(left.toString());
    }
    if (operator == '==' || operator == '!=') {
      final equal = _jsonValuesEqual(left, right);
      return operator == '==' ? equal : !equal;
    }
    final leftNumber = left is num
        ? left
        : num.tryParse(left?.toString() ?? '');
    final rightNumber = right is num
        ? right
        : num.tryParse(right?.toString() ?? '');
    if (leftNumber == null || rightNumber == null) {
      return false;
    }
    return switch (operator) {
      '>' => leftNumber > rightNumber,
      '>=' => leftNumber >= rightNumber,
      '<' => leftNumber < rightNumber,
      '<=' => leftNumber <= rightNumber,
      _ => false,
    };
  }

  bool _isWrappedByOuterParens(String expression) {
    var depth = 0;
    String? quote;
    for (var index = 0; index < expression.length; index += 1) {
      final char = expression[index];
      if (quote != null) {
        if (char == '\\') {
          index += 1;
        } else if (char == quote) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '(') {
        depth += 1;
      } else if (char == ')') {
        depth -= 1;
        if (depth == 0 && index < expression.length - 1) {
          return false;
        }
      }
    }
    return depth == 0;
  }

  Object? _readJsonFilterValue(Object? item, String pathExpression) {
    var path = pathExpression.trim();
    if (path == '@') {
      return item;
    }
    if (!path.startsWith('@')) {
      throw BookSourceRuleException('不支持的 JSONPath 过滤器：$pathExpression');
    }
    path = path.substring(1);
    if (path.startsWith('[')) {
      final key = _unquoteJsonKey(path.substring(1, path.length - 1));
      return item is Map ? item[key] : null;
    }
    if (path.startsWith('.')) {
      path = path.substring(1);
    }
    Object? current = item;
    for (final segment in path.split('.')) {
      if (current is Map) {
        final key = _unquoteJsonKey(segment);
        current = current[key];
      } else {
        return null;
      }
    }
    return current;
  }

  Object? _parseJsonFilterLiteral(String raw) {
    final value = raw.trim();
    if (value.length >= 2 &&
        ((value.startsWith("'") && value.endsWith("'")) ||
            (value.startsWith('"') && value.endsWith('"')))) {
      return value.substring(1, value.length - 1);
    }
    if (value.startsWith('/') && value.lastIndexOf('/') > 0) {
      final slash = value.lastIndexOf('/');
      final pattern = value.substring(1, slash);
      final flags = value.substring(slash + 1);
      return RegExp(
        pattern,
        caseSensitive: !flags.contains('i'),
        multiLine: flags.contains('m'),
        dotAll: flags.contains('s'),
      );
    }
    if (value == 'true') {
      return true;
    }
    if (value == 'false') {
      return false;
    }
    if (value == 'null') {
      return null;
    }
    return num.tryParse(value) ?? value;
  }

  bool _jsonValuesEqual(Object? left, Object? right) {
    if (left is num && right is num) {
      return left == right;
    }
    if (left is num || right is num) {
      return left?.toString() == right?.toString();
    }
    return left == right;
  }

  bool _isTruthyJsonValue(Object? value) {
    if (value == null) {
      return false;
    }
    if (value is bool) {
      return value;
    }
    if (value is String) {
      return value.isNotEmpty;
    }
    if (value is num) {
      return value != 0;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // Regex / utility helpers
  // ---------------------------------------------------------------------------

  List<Object?> _evaluateAllInOne(
    BookSourceDocument document,
    Object? scope,
    String rawPattern, {
    required bool wantList,
  }) {
    final pattern = rawPattern.trim();
    if (pattern.isEmpty) {
      return const <Object?>[];
    }
    final input = _rawTextForScope(scope, document);
    final RegExp regex;
    try {
      regex = RegExp(pattern, multiLine: true, dotAll: true);
    } on FormatException catch (error) {
      throw BookSourceRuleException('无效的正则规则：${error.message}');
    }

    final results = <Object?>[];
    for (final match in regex.allMatches(input)) {
      String value;
      if (match.groupCount > 0) {
        value = match.group(1) ?? match.group(0) ?? '';
      } else {
        value = match.group(0) ?? '';
      }
      value = value.trim();
      if (value.isNotEmpty) {
        results.add(value);
        if (!wantList) {
          break;
        }
      }
    }
    return results;
  }

  ({String core, String? tail}) _splitRegexTail(String rule) {
    var brackets = 0;
    var parentheses = 0;
    var braces = 0;
    String? quote;

    for (var index = 0; index < rule.length; index += 1) {
      final char = rule[index];
      if (quote != null) {
        if (char == '\\' && index + 1 < rule.length) {
          index += 1;
        } else if (char == quote) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
        continue;
      }
      if (char == '[') {
        brackets += 1;
        continue;
      }
      if (char == ']' && brackets > 0) {
        brackets -= 1;
        continue;
      }
      if (char == '(') {
        parentheses += 1;
        continue;
      }
      if (char == ')' && parentheses > 0) {
        parentheses -= 1;
        continue;
      }
      if (char == '{') {
        braces += 1;
        continue;
      }
      if (char == '}' && braces > 0) {
        braces -= 1;
        continue;
      }
      if (brackets == 0 &&
          parentheses == 0 &&
          braces == 0 &&
          rule.startsWith('##', index)) {
        return (
          core: rule.substring(0, index),
          tail: rule.substring(index + 2),
        );
      }
    }
    return (core: rule, tail: null);
  }

  List<Object?> _applyRegexToList(
    List<Object?> values,
    BookSourceRegexSpec spec,
  ) {
    final results = <Object?>[];
    for (final value in values) {
      final text = value is String
          ? value
          : value is dom.Element
          ? bookSourceInlineText(value.text)
          : _stringifyValue(value);
      final transformed = applyBookSourceRegexSpec(text, spec).trim();
      if (transformed.isNotEmpty) {
        results.add(transformed);
      }
    }
    return results;
  }

  List<Object?> _interleave(List<Object?> left, List<Object?> right) {
    final length = left.length > right.length ? left.length : right.length;
    final result = <Object?>[];
    for (var index = 0; index < length; index += 1) {
      if (index < left.length) {
        result.add(left[index]);
      }
      if (index < right.length) {
        result.add(right[index]);
      }
    }
    return result;
  }

  String _joinScalarLists(List<Object?> left, List<Object?> right) {
    final parts = <String>[
      for (final value in <Object?>[...left, ...right])
        _stringifyValue(value).trim(),
    ].where((value) => value.isNotEmpty);
    return parts.join('\n');
  }

  String _rawTextForScope(Object? scope, BookSourceDocument document) {
    if (scope is dom.Element) {
      return scope.innerHtml;
    }
    if (scope is String) {
      return scope;
    }
    if (scope is Map || scope is List) {
      return jsonEncode(scope);
    }
    return document.rawText;
  }

  String _stringifyValue(Object? value) {
    if (value == null) {
      return '';
    }
    if (value is String) {
      return value;
    }
    if (value is num || value is bool) {
      return value.toString();
    }
    if (value is dom.Element) {
      return bookSourceInlineText(value.text);
    }
    if (value is List) {
      if (value.every(
        (item) => item == null || item is String || item is num || item is bool,
      )) {
        return value
            .where((item) => item != null)
            .map((item) => item.toString())
            .join(', ');
      }
      return jsonEncode(value);
    }
    if (value is Map) {
      return jsonEncode(value);
    }
    return value.toString();
  }

  bool _containsScriptRule(String rule) {
    final trimmed = rule.trimLeft();
    if (trimmed.toLowerCase().startsWith('@js:')) {
      return true;
    }
    return RegExp(r'<js(?:\s[^>]*)?>', caseSensitive: false).hasMatch(rule);
  }

  bool _isAccessorOnly(String rule) {
    if (rule.startsWith('@')) {
      return true;
    }
    return const <String>{
      'text',
      'owntext',
      'textnodes',
      'html',
      'innerhtml',
      'outerhtml',
      'outherhtml',
      'all',
      'href',
      'src',
      'action',
      'value',
    }.contains(rule.toLowerCase());
  }

  bool _looksLikeDefaultRule(String rule) {
    final first = splitBookSourceTopLevel(rule, '@').first.trim();
    final lower = first.toLowerCase();
    return lower.startsWith('class.') ||
        lower.startsWith('id.') ||
        lower.startsWith('tag.') ||
        lower.startsWith('text.') ||
        lower == 'children' ||
        lower.startsWith('children.');
  }

  bool _isDefaultSelectionStep(String token) {
    final lower = token.toLowerCase();
    return lower.startsWith('class.') ||
        lower.startsWith('id.') ||
        lower.startsWith('tag.') ||
        lower.startsWith('text.') ||
        lower == 'children' ||
        lower.startsWith('children.') ||
        _isIndexExpression(token);
  }

  bool _isIndexExpression(String value) {
    final trimmed = value.trim();
    return trimmed.isNotEmpty && RegExp(r'^[!\-\d:,\s]+$').hasMatch(trimmed);
  }

  bool _isJsonScope(Object? scope) {
    return scope is Map || scope is List;
  }

  bool _looksLikeJsonKeyRule(String rule) {
    return RegExp(r'^[^.#\[\]@:>\s]+(?:\.[^.#\[\]@:>\s]+)*$').hasMatch(rule);
  }

  List<dom.Element> _dedupeElements(Iterable<dom.Element> elements) {
    final seen = <dom.Element>{};
    final result = <dom.Element>[];
    for (final element in elements) {
      if (seen.add(element)) {
        result.add(element);
      }
    }
    return result;
  }
}

class _DefaultStep {
  const _DefaultStep({required this.selector, required this.index});

  final String selector;
  final String? index;
}

abstract class _JsonStep {
  const _JsonStep();
}

class _JsonPropertyStep extends _JsonStep {
  const _JsonPropertyStep({required this.name, required this.recursive});

  final String name;
  final bool recursive;
}

class _JsonWildcardStep extends _JsonStep {
  const _JsonWildcardStep({required this.recursive});

  final bool recursive;
}

class _JsonIndexStep extends _JsonStep {
  const _JsonIndexStep(this.index);

  final int index;
}

class _JsonSliceStep extends _JsonStep {
  const _JsonSliceStep({this.start, this.end, this.step});

  final int? start;
  final int? end;
  final int? step;
}

class _JsonUnionStep extends _JsonStep {
  const _JsonUnionStep(this.items);

  final List<Object> items;
}

class _JsonFilterStep extends _JsonStep {
  const _JsonFilterStep(this.expression);

  final String expression;
}

class _JsonBracketResult {
  const _JsonBracketResult(this.content, this.nextIndex);

  final String content;
  final int nextIndex;
}
