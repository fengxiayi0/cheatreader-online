/// Small parsing helpers shared by the Legado-compatible book source engine.
library;

/// Removes a UTF-8 BOM from [value] when present.
String stripBookSourceBom(String value) {
  return value.startsWith('\uFEFF') ? value.substring(1) : value;
}

/// Splits [input] by [delimiter] while ignoring delimiters nested inside
/// brackets, parentheses, braces, or quotes.
List<String> splitBookSourceTopLevel(String input, String delimiter) {
  if (delimiter.isEmpty) {
    return <String>[input];
  }

  final parts = <String>[];
  var start = 0;
  var index = 0;
  var brackets = 0;
  var parentheses = 0;
  var braces = 0;
  String? quote;

  while (index < input.length) {
    final char = input[index];
    if (quote != null) {
      if (char == '\\' && index + 1 < input.length) {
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
      brackets += 1;
      index += 1;
      continue;
    }
    if (char == ']' && brackets > 0) {
      brackets -= 1;
      index += 1;
      continue;
    }
    if (char == '(') {
      parentheses += 1;
      index += 1;
      continue;
    }
    if (char == ')' && parentheses > 0) {
      parentheses -= 1;
      index += 1;
      continue;
    }
    if (char == '{') {
      braces += 1;
      index += 1;
      continue;
    }
    if (char == '}' && braces > 0) {
      braces -= 1;
      index += 1;
      continue;
    }

    if (brackets == 0 &&
        parentheses == 0 &&
        braces == 0 &&
        input.startsWith(delimiter, index)) {
      parts.add(input.substring(start, index));
      index += delimiter.length;
      start = index;
      continue;
    }

    if (char == '\\' && index + 1 < input.length) {
      index += 2;
      continue;
    }
    index += 1;
  }

  parts.add(input.substring(start));
  return parts;
}

class BookSourceRulePiece {
  const BookSourceRulePiece({required this.operator, required this.text});

  /// Operator that joins this piece with the previous piece; empty for first.
  final String operator;
  final String text;
}

/// Splits [input] by any of [operators] at the top level, preserving which
/// operator appeared between pieces.
List<BookSourceRulePiece> splitBookSourceOperators(
  String input,
  List<String> operators,
) {
  if (operators.isEmpty) {
    return <BookSourceRulePiece>[
      BookSourceRulePiece(operator: '', text: input),
    ];
  }

  final sortedOperators = List<String>.from(operators)
    ..sort((a, b) => b.length.compareTo(a.length));
  final pieces = <BookSourceRulePiece>[];
  var start = 0;
  var pendingOperator = '';
  var index = 0;
  var brackets = 0;
  var parentheses = 0;
  var braces = 0;
  String? quote;

  while (index < input.length) {
    final char = input[index];
    if (quote != null) {
      if (char == '\\' && index + 1 < input.length) {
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
      brackets += 1;
    } else if (char == ']' && brackets > 0) {
      brackets -= 1;
    } else if (char == '(') {
      parentheses += 1;
    } else if (char == ')' && parentheses > 0) {
      parentheses -= 1;
    } else if (char == '{') {
      braces += 1;
    } else if (char == '}' && braces > 0) {
      braces -= 1;
    } else if (char == '\\' && index + 1 < input.length) {
      index += 2;
      continue;
    }

    if (brackets == 0 && parentheses == 0 && braces == 0) {
      String? matched;
      for (final operator in sortedOperators) {
        if (input.startsWith(operator, index)) {
          matched = operator;
          break;
        }
      }
      if (matched != null) {
        pieces.add(
          BookSourceRulePiece(
            operator: pendingOperator,
            text: input.substring(start, index),
          ),
        );
        pendingOperator = matched;
        index += matched.length;
        start = index;
        continue;
      }
    }
    index += 1;
  }

  pieces.add(
    BookSourceRulePiece(
      operator: pendingOperator,
      text: input.substring(start),
    ),
  );
  return pieces;
}

/// Finds the first top-level occurrence of [needle] in [input], or `null`.
int? findBookSourceTopLevel(String input, String needle) {
  if (needle.isEmpty) {
    return null;
  }

  final parts = splitBookSourceTopLevel(input, needle);
  if (parts.length <= 1) {
    return null;
  }
  return parts.first.length;
}

/// Normalizes inline metadata text: NBSP, newlines and repeated whitespace are
/// collapsed into single spaces.
String bookSourceInlineText(String value) {
  return value.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Resolves [raw] against [baseUri], leaving already-absolute URLs untouched.
String resolveBookSourceUrl(String raw, Uri baseUri) {
  final value = raw.trim();
  if (value.isEmpty) {
    return '';
  }
  if (value.startsWith('//')) {
    return '${baseUri.scheme}:$value';
  }

  try {
    final parsed = Uri.parse(value);
    if (parsed.hasScheme) {
      return parsed.toString();
    }
    return baseUri.resolveUri(parsed).toString();
  } catch (_) {
    return value;
  }
}

/// Returns whether [value] is an HTTP(S) URL that can be requested.
bool isHttpBookSourceUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// Interprets `$1`-style group references in a regex replacement string.
String expandBookSourceRegexReplacement(String replacement, Match match) {
  final buffer = StringBuffer();
  var index = 0;
  while (index < replacement.length) {
    final char = replacement[index];
    if (char == '\\' &&
        index + 1 < replacement.length &&
        replacement[index + 1] == '\$') {
      buffer.write('\$');
      index += 2;
      continue;
    }
    if (char == '\$' && index + 1 < replacement.length) {
      var end = index + 1;
      while (end < replacement.length &&
          replacement.codeUnitAt(end) >= 0x30 &&
          replacement.codeUnitAt(end) <= 0x39) {
        end += 1;
      }
      if (end > index + 1) {
        final groupIndex = int.parse(replacement.substring(index + 1, end));
        if (groupIndex <= match.groupCount) {
          buffer.write(match.group(groupIndex) ?? '');
        }
        index = end;
        continue;
      }
    }
    buffer.write(char);
    index += 1;
  }
  return buffer.toString();
}

/// A parsed Legado `##regex##replacement###` suffix.
class BookSourceRegexSpec {
  const BookSourceRegexSpec({
    required this.pattern,
    required this.replacement,
    required this.onlyFirst,
  });

  final String pattern;
  final String replacement;
  final bool onlyFirst;

  bool get isEmpty => pattern.isEmpty;
}

/// Parses the part after the first `##` separator.
BookSourceRegexSpec parseBookSourceRegexSpec(String tail) {
  var remaining = tail;
  var onlyFirst = false;

  if (remaining.endsWith('###')) {
    onlyFirst = true;
    remaining = remaining.substring(0, remaining.length - 1);
  }
  if (remaining.endsWith('##')) {
    remaining = remaining.substring(0, remaining.length - 2);
  }

  final separator = remaining.indexOf('##');
  if (separator < 0) {
    return BookSourceRegexSpec(
      pattern: remaining,
      replacement: '',
      onlyFirst: onlyFirst,
    );
  }

  return BookSourceRegexSpec(
    pattern: remaining.substring(0, separator),
    replacement: remaining.substring(separator + 2),
    onlyFirst: onlyFirst,
  );
}

/// Extracts the first regex match and expands its replacement.
///
/// Legado's standalone OnlyOne form (`##regex##replacement###`) keeps only the
/// transformed first match, which is commonly used for `<meta>` fields.
String extractBookSourceFirstRegexMatch(
  String input,
  BookSourceRegexSpec spec,
) {
  if (spec.isEmpty) {
    return input;
  }
  final pattern = RegExp(spec.pattern, multiLine: true, dotAll: true);
  final match = pattern.firstMatch(input);
  if (match == null) {
    return '';
  }
  return expandBookSourceRegexReplacement(spec.replacement, match);
}

/// Applies a parsed regex replacement to [input].
String applyBookSourceRegexSpec(String input, BookSourceRegexSpec spec) {
  if (spec.isEmpty) {
    return input;
  }

  final pattern = RegExp(spec.pattern, multiLine: true, dotAll: true);
  String replaceOnce(String value) {
    if (spec.onlyFirst) {
      return value.replaceFirstMapped(
        pattern,
        (match) => expandBookSourceRegexReplacement(spec.replacement, match),
      );
    }
    return value.replaceAllMapped(
      pattern,
      (match) => expandBookSourceRegexReplacement(spec.replacement, match),
    );
  }

  var result = replaceOnce(input);
  if (spec.onlyFirst) {
    return result;
  }

  // Legado applies cleanup regexes repeatedly so nested ad wrappers are removed.
  for (var round = 0; round < 6; round += 1) {
    final next = replaceOnce(result);
    if (next == result) {
      break;
    }
    result = next;
    if (result.length > 2000000) {
      break;
    }
  }
  return result;
}
