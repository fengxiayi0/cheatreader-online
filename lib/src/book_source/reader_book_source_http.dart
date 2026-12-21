import 'dart:async';
import 'dart:convert';

import 'package:enough_convert/big5.dart';
import 'package:enough_convert/gbk.dart';
import 'package:http/http.dart' as http;

class BookSourceHttpException implements Exception {
  const BookSourceHttpException(this.message);

  final String message;

  @override
  String toString() => message;
}

class BookSourceHttpResponse {
  const BookSourceHttpResponse({
    required this.body,
    required this.requestUri,
    required this.statusCode,
    required this.headers,
  });

  final String body;
  final Uri requestUri;
  final int statusCode;
  final Map<String, String> headers;
}

/// Thin HTTP layer shared by all book source requests.
class ReaderBookSourceHttpClient {
  ReaderBookSourceHttpClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 18),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const int _maxResponseBytes = 12 * 1024 * 1024;

  static const Map<String, String> defaultHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,'
        'application/json;q=0.8,*/*;q=0.7',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
  };

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  Future<BookSourceHttpResponse> fetch({
    required Uri uri,
    String method = 'GET',
    String? body,
    Map<String, String> headers = const <String, String>{},
    String? charset,
  }) async {
    final upperMethod = method.trim().isEmpty
        ? 'GET'
        : method.trim().toUpperCase();
    final mergedHeaders = _mergeHeaders(<String, String>{
      ...defaultHeaders,
      ...headers,
    });

    final request = http.Request(upperMethod, uri);
    request.headers.addAll(mergedHeaders);
    request.followRedirects = true;
    request.maxRedirects = 8;

    if (body != null && upperMethod != 'GET' && upperMethod != 'HEAD') {
      final bytes = _encodeRequestBody(body, charset);
      request.bodyBytes = bytes;
      final hasContentType = mergedHeaders.keys.any(
        (key) => key.toLowerCase() == 'content-type',
      );
      if (!hasContentType) {
        request.headers['Content-Type'] =
            'application/x-www-form-urlencoded; charset=${charset ?? 'utf-8'}';
      }
    }

    http.Response response;
    try {
      final streamed = await _client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw const BookSourceHttpException('网络请求超时');
    } on http.ClientException catch (error) {
      throw BookSourceHttpException('网络请求失败：${error.message}');
    } catch (error) {
      throw BookSourceHttpException('网络请求失败：$error');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BookSourceHttpException('HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.length > _maxResponseBytes) {
      throw const BookSourceHttpException('响应内容过大');
    }

    final contentType = response.headers['content-type'];
    final decoded = decodeBookSourceText(
      response.bodyBytes,
      contentType: contentType,
      preferredCharset: charset,
    );
    return BookSourceHttpResponse(
      body: decoded,
      requestUri: response.request?.url ?? uri,
      statusCode: response.statusCode,
      headers: response.headers,
    );
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static Map<String, String> _mergeHeaders(Map<String, String> headers) {
    final canonicalKeys = <String, String>{};
    final merged = <String, String>{};
    headers.forEach((key, value) {
      final lower = key.toLowerCase();
      final previousKey = canonicalKeys[lower];
      if (previousKey != null) {
        merged.remove(previousKey);
      }
      canonicalKeys[lower] = key;
      merged[key] = value;
    });
    return merged;
  }

  static List<int> _encodeRequestBody(String body, String? charset) {
    final codec = _codecForCharset(charset);
    if (codec != null) {
      try {
        return codec.encode(body);
      } catch (_) {
        // Fall back to UTF-8 when the requested legacy codec cannot encode it.
      }
    }
    return utf8.encode(body);
  }
}

/// Decodes HTML/JSON bytes, honoring charset options, Content-Type, BOM and
/// HTML `<meta charset>` declarations before falling back to UTF-8/GBK.
String decodeBookSourceText(
  List<int> bytes, {
  String? contentType,
  String? preferredCharset,
}) {
  if (bytes.isEmpty) {
    return '';
  }

  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
          (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final littleEndian = bytes[0] == 0xFF;
    return _decodeUtf16(bytes.sublist(2), littleEndian: littleEndian);
  }

  final candidates = <String>[];
  void addCandidate(String? raw) {
    if (raw == null) {
      return;
    }
    final normalized = raw.trim().toLowerCase().replaceAll('"', '');
    if (normalized.isNotEmpty && !candidates.contains(normalized)) {
      candidates.add(normalized);
    }
  }

  addCandidate(preferredCharset);
  addCandidate(_charsetFromContentType(contentType));
  addCandidate(_charsetFromHtmlMeta(bytes));

  for (final charset in candidates) {
    final decoded = _tryDecodeWithCharset(bytes, charset);
    if (decoded != null) {
      return decoded;
    }
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    // Try GBK next, the most common legacy Chinese encoding on book sites.
  }
  try {
    return gbk.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

String? _charsetFromContentType(String? contentType) {
  if (contentType == null || contentType.isEmpty) {
    return null;
  }
  final match = RegExp(
    r'''charset\s*=\s*["']?([A-Za-z0-9_\-]+)''',
    caseSensitive: false,
  ).firstMatch(contentType);
  return match?.group(1);
}

String? _charsetFromHtmlMeta(List<int> bytes) {
  final prefixLength = bytes.length < 4096 ? bytes.length : 4096;
  final prefix = latin1.decode(bytes.sublist(0, prefixLength));
  final match = RegExp(
    r'''<meta[^>]+charset\s*=\s*["']?\s*([A-Za-z0-9_\-]+)''',
    caseSensitive: false,
  ).firstMatch(prefix);
  return match?.group(1);
}

String? _tryDecodeWithCharset(List<int> bytes, String charset) {
  final normalized = charset.toLowerCase().trim();
  if (normalized == 'utf-8' || normalized == 'utf8') {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }
  final codec = _codecForCharset(normalized);
  if (codec == null) {
    return null;
  }
  try {
    return codec.decode(bytes);
  } catch (_) {
    return null;
  }
}

Codec<String, List<int>>? _codecForCharset(String? charset) {
  final normalized = charset?.toLowerCase().trim();
  if (normalized == null || normalized.isEmpty) {
    return null;
  }
  if (normalized == 'gbk' ||
      normalized == 'gb2312' ||
      normalized == 'gb_2312-80' ||
      normalized == 'x-gbk' ||
      normalized == 'gb18030') {
    return gbk;
  }
  if (normalized == 'big5' || normalized == 'big5-hkscs') {
    return big5;
  }
  return null;
}

String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
  final codeUnits = <int>[];
  for (var index = 0; index + 1 < bytes.length; index += 2) {
    codeUnits.add(
      littleEndian
          ? bytes[index] | (bytes[index + 1] << 8)
          : (bytes[index] << 8) | bytes[index + 1],
    );
  }
  return String.fromCharCodes(codeUnits);
}
