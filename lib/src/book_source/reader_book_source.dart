import 'dart:convert';

import 'book_source_utils.dart';

/// A Legado (阅读 3.0) compatible book source definition.
///
/// Only declarative, text-oriented sources are supported. Unknown fields are
/// preserved in [raw] so re-saving a source does not discard metadata that the
/// app does not use yet.
class ReaderBookSource {
  ReaderBookSource._({
    required this.url,
    required this.name,
    required this.group,
    required this.enabled,
    required this.searchUrl,
    required this.headers,
    required this.searchRule,
    required this.bookInfoRule,
    required this.tocRule,
    required this.contentRule,
    required Map<String, dynamic> raw,
  }) : _raw = Map<String, dynamic>.unmodifiable(raw);

  factory ReaderBookSource.fromJson(Map<String, dynamic> json) {
    final raw = Map<String, dynamic>.from(json);
    var url = (raw['bookSourceUrl'] ?? '').toString().trim();
    if (url.isNotEmpty && !url.contains('://')) {
      url = 'https://$url';
    }
    final uri = Uri.tryParse(url);
    final name = (raw['bookSourceName'] ?? '').toString().trim().isNotEmpty
        ? (raw['bookSourceName'] ?? '').toString().trim()
        : (uri?.host ?? url);
    final enabled = raw['enabled'] is bool ? raw['enabled'] as bool : true;
    final group = (raw['bookSourceGroup'] ?? '').toString().trim();
    final searchUrl = (raw['searchUrl'] ?? '').toString().trim();

    raw['bookSourceUrl'] = url;
    raw['bookSourceName'] = name;
    raw['bookSourceGroup'] = group;
    raw['enabled'] = enabled;
    raw['searchUrl'] = searchUrl;

    return ReaderBookSource._(
      url: url,
      name: name,
      group: group,
      enabled: enabled,
      searchUrl: searchUrl,
      headers: _parseHeaders(raw['header']),
      searchRule: _normalizeRuleMap(raw['ruleSearch']),
      bookInfoRule: _normalizeRuleMap(raw['ruleBookInfo']),
      tocRule: _normalizeRuleMap(raw['ruleToc']),
      contentRule: _normalizeRuleMap(raw['ruleContent']),
      raw: raw,
    );
  }

  final String url;
  final String name;
  final String group;
  final bool enabled;
  final String searchUrl;
  final Map<String, String> headers;
  final Map<String, String> searchRule;
  final Map<String, String> bookInfoRule;
  final Map<String, String> tocRule;
  final Map<String, String> contentRule;
  final Map<String, dynamic> _raw;

  String get id => url;

  /// Display label used in lists, e.g. `Name · group`.
  String get displayLabel => group.isEmpty ? name : '$name（$group）';

  /// Raw JSON payload, preserved for round-tripping.
  Map<String, dynamic> get raw => _raw;

  ReaderBookSource copyWith({bool? enabled}) {
    final nextRaw = Map<String, dynamic>.from(_raw);
    nextRaw['enabled'] = enabled ?? this.enabled;
    return ReaderBookSource.fromJson(nextRaw);
  }

  Map<String, dynamic> toJson() {
    final json = Map<String, dynamic>.from(_raw);
    json['bookSourceUrl'] = url;
    json['bookSourceName'] = name;
    json['bookSourceGroup'] = group;
    json['enabled'] = enabled;
    json['searchUrl'] = searchUrl;
    return json;
  }

  static Map<String, String> _normalizeRuleMap(Object? value) {
    Object? decoded = value;
    if (decoded is String) {
      final trimmed = decoded.trim();
      if (trimmed.isEmpty) {
        return const <String, String>{};
      }
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return const <String, String>{};
      }
    }
    if (decoded is! Map) {
      return const <String, String>{};
    }

    final result = <String, String>{};
    decoded.forEach((key, rawValue) {
      if (key == null || rawValue == null) {
        return;
      }
      final stringValue = _ruleValueToString(rawValue);
      if (stringValue.isNotEmpty) {
        result[key.toString()] = stringValue;
      }
    });
    return Map<String, String>.unmodifiable(result);
  }

  static String _ruleValueToString(Object value) {
    if (value is String) {
      return value.trim();
    }
    if (value is List) {
      for (final item in value) {
        final stringValue = _ruleValueToString(item);
        if (stringValue.isNotEmpty) {
          return stringValue;
        }
      }
      return '';
    }
    if (value is num || value is bool) {
      return value.toString();
    }
    return '';
  }

  static Map<String, String> _parseHeaders(Object? value) {
    Object? decoded = value;
    if (decoded is String) {
      final trimmed = decoded.trim();
      if (trimmed.isEmpty) {
        return const <String, String>{};
      }
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return const <String, String>{};
      }
    }
    if (decoded is! Map) {
      return const <String, String>{};
    }

    final headers = <String, String>{};
    decoded.forEach((key, rawValue) {
      if (key == null || rawValue == null) {
        return;
      }
      final name = key.toString().trim();
      if (name.isEmpty) {
        return;
      }
      headers[name] = rawValue.toString().trim();
    });
    return Map<String, String>.unmodifiable(headers);
  }
}

/// A single rejected entry while importing a source file.
class BookSourceImportIssue {
  const BookSourceImportIssue({
    required this.index,
    required this.name,
    required this.reason,
  });

  final int index;
  final String name;
  final String reason;

  String describe() {
    final label = name.isEmpty ? '第 ${index + 1} 项' : '第 ${index + 1} 项「$name」';
    return '$label：$reason';
  }
}

class BookSourceImportParseResult {
  const BookSourceImportParseResult({
    required this.sources,
    required this.issues,
    required this.totalEntries,
  });

  final List<ReaderBookSource> sources;
  final List<BookSourceImportIssue> issues;
  final int totalEntries;
}

/// Parses Legado JSON book source exports.
///
/// Accepts a single source object, a JSON array, or an object wrapping a list
/// under `sources`, `bookSources`, `bookSourceList` or `data`.
class ReaderBookSourceImporter {
  ReaderBookSourceImporter._();

  static BookSourceImportParseResult parse(String jsonText) {
    final text = stripBookSourceBom(jsonText).trim();
    if (text.isEmpty) {
      throw const FormatException('书源内容为空');
    }

    final entries = _decodeEntries(text);
    if (entries.isEmpty) {
      throw const FormatException('没有找到书源条目');
    }

    final uniqueSources = <String, ReaderBookSource>{};
    final issues = <BookSourceImportIssue>[];

    for (var index = 0; index < entries.length; index += 1) {
      final entry = entries[index];
      if (entry is! Map) {
        issues.add(
          BookSourceImportIssue(index: index, name: '', reason: '不是一个 JSON 对象'),
        );
        continue;
      }

      final raw = Map<String, dynamic>.from(entry);
      final parsed = _parseOne(raw);
      if (parsed.source != null) {
        uniqueSources[parsed.source!.url] = parsed.source!;
      } else {
        issues.add(
          BookSourceImportIssue(
            index: index,
            name: parsed.name,
            reason: parsed.reason ?? '无法解析',
          ),
        );
      }
    }

    return BookSourceImportParseResult(
      sources: uniqueSources.values.toList(growable: false),
      issues: issues,
      totalEntries: entries.length,
    );
  }

  static List<dynamic> _decodeEntries(String text) {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      // Some exports are JSON Lines instead of a JSON array.
      final lines = text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      if (lines.length > 1) {
        final parsedLines = <dynamic>[];
        var allValid = true;
        for (final line in lines) {
          try {
            parsedLines.add(jsonDecode(line));
          } catch (_) {
            allValid = false;
            break;
          }
        }
        if (allValid) {
          decoded = parsedLines;
        }
      }
    }

    if (decoded == null) {
      throw const FormatException('不是有效的 JSON 书源文件');
    }
    if (decoded is List) {
      return decoded.cast<dynamic>();
    }
    if (decoded is Map) {
      if (decoded.containsKey('bookSourceUrl') ||
          decoded.containsKey('searchUrl') ||
          decoded.containsKey('ruleSearch')) {
        return <dynamic>[decoded];
      }
      for (final key in const <String>[
        'sources',
        'bookSources',
        'bookSourceList',
        'data',
      ]) {
        final value = decoded[key];
        if (value is List) {
          return value.cast<dynamic>();
        }
      }
      final nested = decoded.values.whereType<Map>().toList();
      if (nested.isNotEmpty) {
        return nested.cast<dynamic>();
      }
    }
    throw const FormatException('不是有效的书源格式');
  }

  static _SingleSourceParseResult _parseOne(Map<String, dynamic> raw) {
    final requestedName = (raw['bookSourceName'] ?? '').toString().trim();
    final rawUrl = (raw['bookSourceUrl'] ?? '').toString().trim();
    if (rawUrl.isEmpty) {
      return _SingleSourceParseResult.failure(
        name: requestedName,
        reason: '缺少 bookSourceUrl',
      );
    }

    var url = rawUrl;
    if (!url.contains('://')) {
      url = 'https://$url';
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return _SingleSourceParseResult.failure(
        name: requestedName,
        reason: 'bookSourceUrl 不是有效的 http/https 地址',
      );
    }

    final name = requestedName.isEmpty ? uri.host : requestedName;
    final typeValue = raw['bookSourceType'];
    final sourceType = typeValue is num
        ? typeValue.toInt()
        : int.tryParse(typeValue?.toString() ?? '');
    if (sourceType != null && sourceType != 0) {
      return _SingleSourceParseResult.failure(
        name: name,
        reason: '暂只支持文字书源（bookSourceType=0）',
      );
    }

    final searchUrl = (raw['searchUrl'] ?? '').toString().trim();
    if (searchUrl.isEmpty) {
      return _SingleSourceParseResult.failure(
        name: name,
        reason: '缺少 searchUrl，仅支持可搜索书源',
      );
    }
    if (searchUrl.startsWith('@js:') || searchUrl.contains('<js>')) {
      return _SingleSourceParseResult.failure(
        name: name,
        reason: 'searchUrl 使用了暂不支持的 JavaScript 规则',
      );
    }

    final searchRule = ReaderBookSource._normalizeRuleMap(raw['ruleSearch']);
    if ((searchRule['bookList'] ?? '').isEmpty ||
        (searchRule['bookUrl'] ?? '').isEmpty ||
        (searchRule['name'] ?? '').isEmpty) {
      return _SingleSourceParseResult.failure(
        name: name,
        reason: '缺少搜索规则 ruleSearch（需要 bookList、name、bookUrl）',
      );
    }

    raw['bookSourceUrl'] = url;
    raw['bookSourceName'] = name;
    raw['searchUrl'] = searchUrl;
    raw['enabled'] = raw['enabled'] is bool ? raw['enabled'] : true;

    return _SingleSourceParseResult.success(ReaderBookSource.fromJson(raw));
  }
}

class _SingleSourceParseResult {
  const _SingleSourceParseResult.success(this.source)
    : name = '',
      reason = null;

  const _SingleSourceParseResult.failure({
    required this.name,
    required this.reason,
  }) : source = null;

  final ReaderBookSource? source;
  final String name;
  final String? reason;
}
