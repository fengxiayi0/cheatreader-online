import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:enough_convert/big5.dart';
import 'package:enough_convert/gbk.dart';

import 'book_source_css.dart';
import 'book_source_html_text.dart';
import 'book_source_rule_engine.dart';
import 'book_source_utils.dart';
import 'reader_book_source.dart';
import 'reader_book_source_http.dart';

class ReaderBookSearchResult {
  const ReaderBookSearchResult({
    required this.source,
    required this.title,
    required this.author,
    required this.kind,
    required this.intro,
    required this.lastChapter,
    required this.coverUrl,
    required this.wordCount,
    required this.bookUrl,
  });

  final ReaderBookSource source;
  final String title;
  final String author;
  final String kind;
  final String intro;
  final String lastChapter;
  final String coverUrl;
  final String wordCount;
  final String bookUrl;
}

class ReaderBookSearchOutcome {
  const ReaderBookSearchOutcome({
    required this.source,
    required this.results,
    required this.elapsed,
    this.error,
  });

  final ReaderBookSource source;
  final List<ReaderBookSearchResult> results;
  final String? error;
  final Duration elapsed;

  bool get hasError => error != null;
}

class ReaderBookSearchReport {
  const ReaderBookSearchReport({required this.outcomes});

  final List<ReaderBookSearchOutcome> outcomes;

  List<ReaderBookSearchResult> get results => <ReaderBookSearchResult>[
    for (final outcome in outcomes) ...outcome.results,
  ];

  int get successCount => outcomes.where((outcome) => !outcome.hasError).length;

  int get failureCount => outcomes.where((outcome) => outcome.hasError).length;
}

class ReaderOnlineChapterRef {
  const ReaderOnlineChapterRef({
    required this.index,
    required this.title,
    required this.url,
  });

  final int index;
  final String title;
  final String url;
}

class ReaderOnlineBook {
  const ReaderOnlineBook({
    required this.source,
    required this.searchResult,
    required this.title,
    required this.author,
    required this.intro,
    required this.coverUrl,
    required this.lastChapter,
    required this.bookUrl,
    required this.tocUrl,
    required this.chapters,
  });

  final ReaderBookSource source;
  final ReaderBookSearchResult searchResult;
  final String title;
  final String author;
  final String intro;
  final String coverUrl;
  final String lastChapter;
  final String bookUrl;
  final String tocUrl;
  final List<ReaderOnlineChapterRef> chapters;
}

class ReaderOnlineChapter {
  const ReaderOnlineChapter({required this.ref, required this.content});

  final ReaderOnlineChapterRef ref;
  final String content;
}

class ReaderOnlineBookDownload {
  const ReaderOnlineBookDownload({
    required this.book,
    required this.chapters,
    required this.errors,
    required this.cancelled,
  });

  final ReaderOnlineBook book;

  /// Ordered chapter contents; `null` entries failed (see [errors]).
  final List<ReaderOnlineChapter?> chapters;
  final Map<int, String> errors;
  final bool cancelled;

  List<int> get failedIndexes => chapters.indexed
      .where((entry) => entry.$2 == null)
      .map((e) => e.$1)
      .toList();
}

class ReaderBookSourceService {
  ReaderBookSourceService({
    ReaderBookSourceHttpClient? httpClient,
    BookSourceRuleEngine engine = const BookSourceRuleEngine(),
    this.maxResultsPerSource = 80,
    this.maxTocPages = 12,
    this.maxContentPages = 10,
  }) : _http = httpClient ?? ReaderBookSourceHttpClient(),
       _ownsHttpClient = httpClient == null,
       _engine = engine;

  final ReaderBookSourceHttpClient _http;
  final bool _ownsHttpClient;
  final BookSourceRuleEngine _engine;
  final int maxResultsPerSource;
  final int maxTocPages;
  final int maxContentPages;

  void dispose() {
    if (_ownsHttpClient) {
      _http.dispose();
    }
  }

  Uri sourceBaseUri(ReaderBookSource source) {
    final uri = Uri.tryParse(source.url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const BookSourceRuleException('书源地址不是有效的 http/https 链接');
    }
    return uri;
  }

  Map<String, String> _headersForSource(
    ReaderBookSource source, {
    Map<String, String> extra = const <String, String>{},
    String? referer,
  }) {
    final headers = <String, String>{...source.headers, ...extra};
    for (final entry in headers.entries) {
      final value = entry.value.trim();
      if (value.startsWith('@js:') || value.contains('<js>')) {
        throw BookSourceRuleException('请求头「${entry.key}」使用了暂不支持的脚本');
      }
    }
    final hasReferer = headers.keys.any(
      (key) => key.toLowerCase() == 'referer',
    );
    if (!hasReferer) {
      headers['Referer'] = referer ?? source.url;
    }
    return headers;
  }

  Future<List<ReaderBookSearchResult>> search(
    ReaderBookSource source,
    String keyword, {
    int page = 1,
  }) async {
    final query = keyword.trim();
    if (query.isEmpty) {
      return const <ReaderBookSearchResult>[];
    }

    final prepared = _prepareSearchRequest(source, query, page);
    final response = await _http.fetch(
      uri: prepared.uri,
      method: prepared.method,
      body: prepared.body,
      headers: prepared.headers,
      charset: prepared.charset,
    );
    final document = BookSourceDocument(
      rawText: response.body,
      baseUri: response.requestUri,
    );

    final bookListRule = source.searchRule['bookList'] ?? '';
    final nameRule = source.searchRule['name'] ?? '';
    final bookUrlRule = source.searchRule['bookUrl'] ?? '';
    if (bookListRule.isEmpty || nameRule.isEmpty || bookUrlRule.isEmpty) {
      throw const BookSourceRuleException('搜索规则缺少 bookList、name 或 bookUrl');
    }

    final items = _engine.evaluateList(document, bookListRule);
    if (items.isEmpty) {
      return const <ReaderBookSearchResult>[];
    }

    String readOptional(Object? item, String key, {bool join = false}) {
      final rule = source.searchRule[key] ?? '';
      if (rule.isEmpty) {
        return '';
      }
      try {
        return join
            ? _engine.evaluateJoinedString(
                document,
                rule,
                scope: item,
                separator: ' ',
              )
            : _engine.evaluateString(document, rule, scope: item);
      } catch (_) {
        return '';
      }
    }

    final results = <ReaderBookSearchResult>[];
    for (final item in items) {
      final title = bookSourceCleanMetadata(
        _engine.evaluateString(document, nameRule, scope: item),
      );
      final rawBookUrl = _engine.evaluateString(
        document,
        bookUrlRule,
        scope: item,
      );
      final bookUrl = resolveBookSourceUrl(rawBookUrl, document.baseUri);
      if (title.isEmpty || !isHttpBookSourceUrl(bookUrl)) {
        continue;
      }

      final author = bookSourceCleanMetadata(readOptional(item, 'author'));
      final intro = bookSourceCleanMetadata(readOptional(item, 'intro'));
      final coverUrl = resolveBookSourceUrl(
        readOptional(item, 'coverUrl'),
        document.baseUri,
      );
      results.add(
        ReaderBookSearchResult(
          source: source,
          title: title,
          author: author,
          kind: bookSourceCleanMetadata(readOptional(item, 'kind', join: true)),
          intro: intro,
          lastChapter: bookSourceCleanMetadata(
            readOptional(item, 'lastChapter'),
          ),
          coverUrl: isHttpBookSourceUrl(coverUrl) ? coverUrl : '',
          wordCount: bookSourceCleanMetadata(readOptional(item, 'wordCount')),
          bookUrl: bookUrl,
        ),
      );
      if (results.length >= maxResultsPerSource) {
        break;
      }
    }
    return results;
  }

  Future<ReaderBookSearchReport> searchAll(
    List<ReaderBookSource> sources,
    String keyword, {
    int concurrency = 6,
    void Function(
      int completed,
      int total,
      List<ReaderBookSearchOutcome?> outcomes,
    )?
    onProgress,
  }) async {
    final total = sources.length;
    final outcomes = List<ReaderBookSearchOutcome?>.filled(total, null);
    if (total == 0) {
      return const ReaderBookSearchReport(
        outcomes: <ReaderBookSearchOutcome>[],
      );
    }

    final workerCount = math.max(1, math.min(concurrency, total));
    var nextIndex = 0;
    var completed = 0;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex;
        if (index >= total) {
          return;
        }
        nextIndex += 1;
        final source = sources[index];
        final stopwatch = Stopwatch()..start();
        try {
          final results = await search(source, keyword);
          stopwatch.stop();
          outcomes[index] = ReaderBookSearchOutcome(
            source: source,
            results: results,
            elapsed: stopwatch.elapsed,
          );
        } catch (error) {
          stopwatch.stop();
          outcomes[index] = ReaderBookSearchOutcome(
            source: source,
            results: const <ReaderBookSearchResult>[],
            error: describeBookSourceError(error),
            elapsed: stopwatch.elapsed,
          );
        }
        completed += 1;
        onProgress?.call(completed, total, List.unmodifiable(outcomes));
      }
    }

    await Future.wait(<Future<void>>[
      for (var index = 0; index < workerCount; index += 1) worker(),
    ]);

    return ReaderBookSearchReport(
      outcomes: List<ReaderBookSearchOutcome>.unmodifiable(
        outcomes.whereType<ReaderBookSearchOutcome>(),
      ),
    );
  }

  Future<ReaderOnlineBook> loadBook(
    ReaderBookSource source,
    ReaderBookSearchResult result,
  ) async {
    final initRule = source.bookInfoRule['init'] ?? '';
    if (initRule.isNotEmpty &&
        (initRule.toLowerCase().startsWith('@js:') ||
            initRule.contains('<js>'))) {
      throw const BookSourceRuleException('详情页预处理规则依赖 JavaScript，暂不支持');
    }
    final bookUri = Uri.tryParse(result.bookUrl);
    if (bookUri == null || !isHttpBookSourceUrl(result.bookUrl)) {
      throw const BookSourceRuleException('书籍详情地址无效');
    }
    final response = await _http.fetch(
      uri: bookUri,
      headers: _headersForSource(source),
    );
    final document = BookSourceDocument(
      rawText: response.body,
      baseUri: response.requestUri,
    );

    String readInfo(String key) {
      final rule = source.bookInfoRule[key] ?? '';
      if (rule.isEmpty) {
        return '';
      }
      try {
        return _engine.evaluateString(document, rule);
      } catch (_) {
        return '';
      }
    }

    final infoTitle = bookSourceCleanMetadata(readInfo('name'));
    final infoAuthor = bookSourceCleanMetadata(readInfo('author'));
    final infoIntro = bookSourceCleanMetadata(readInfo('intro'));
    final infoLastChapter = bookSourceCleanMetadata(readInfo('lastChapter'));
    final infoCover = resolveBookSourceUrl(
      readInfo('coverUrl'),
      document.baseUri,
    );
    var rawTocUrl = '';
    final tocUrlRule = source.bookInfoRule['tocUrl'] ?? '';
    if (tocUrlRule.isNotEmpty) {
      try {
        rawTocUrl = _engine.evaluateString(document, tocUrlRule);
      } catch (error) {
        throw BookSourceRuleException(
          '目录地址规则执行失败：${describeBookSourceError(error)}',
        );
      }
    }
    final tocUrlValue = resolveBookSourceUrl(rawTocUrl, document.baseUri);
    final tocUrl = tocUrlValue.isEmpty
        ? response.requestUri.toString()
        : tocUrlValue;

    final reuseBookDocument =
        tocUrl == response.requestUri.toString() || tocUrl == result.bookUrl;
    final chapters = await _loadToc(
      source,
      tocUrl: tocUrl,
      initialDocument: reuseBookDocument ? document : null,
    );
    if (chapters.isEmpty) {
      throw const BookSourceRuleException('目录规则未匹配到章节');
    }

    return ReaderOnlineBook(
      source: source,
      searchResult: result,
      title: infoTitle.isEmpty ? result.title : infoTitle,
      author: infoAuthor.isEmpty ? result.author : infoAuthor,
      intro: infoIntro.isEmpty ? result.intro : infoIntro,
      coverUrl: isHttpBookSourceUrl(infoCover) ? infoCover : result.coverUrl,
      lastChapter: infoLastChapter.isEmpty
          ? result.lastChapter
          : infoLastChapter,
      bookUrl: result.bookUrl,
      tocUrl: tocUrl,
      chapters: chapters,
    );
  }

  Future<List<ReaderOnlineChapterRef>> _loadToc(
    ReaderBookSource source, {
    required String tocUrl,
    BookSourceDocument? initialDocument,
  }) async {
    final chapterListRule = source.tocRule['chapterList'] ?? '';
    final chapterNameRule = source.tocRule['chapterName'] ?? '';
    final chapterUrlRule = source.tocRule['chapterUrl'] ?? '';
    if (chapterListRule.isEmpty ||
        chapterNameRule.isEmpty ||
        chapterUrlRule.isEmpty) {
      throw const BookSourceRuleException(
        '目录规则缺少 chapterList、chapterName 或 chapterUrl',
      );
    }

    final nextTocRule = source.tocRule['nextTocUrl'] ?? '';
    final queue = <Uri>[Uri.parse(tocUrl)];
    final visitedPages = <String>{};
    final seenChapterUrls = <String>{};
    final chapters = <ReaderOnlineChapterRef>[];
    var pageCount = 0;

    while (queue.isNotEmpty && pageCount < maxTocPages) {
      final pageUri = queue.removeAt(0);
      final pageKey = pageUri.removeFragment().toString();
      if (!visitedPages.add(pageKey)) {
        continue;
      }

      final BookSourceDocument document;
      if (pageCount == 0 &&
          initialDocument != null &&
          initialDocument.baseUri.toString() == pageKey) {
        document = initialDocument;
      } else {
        final response = await _http.fetch(
          uri: pageUri,
          headers: _headersForSource(source, referer: tocUrl),
        );
        document = BookSourceDocument(
          rawText: response.body,
          baseUri: response.requestUri,
        );
      }
      pageCount += 1;

      final items = _engine.evaluateList(document, chapterListRule);
      for (final item in items) {
        final name = bookSourceCleanMetadata(
          _engine.evaluateString(document, chapterNameRule, scope: item),
        );
        final rawUrl = _engine.evaluateString(
          document,
          chapterUrlRule,
          scope: item,
        );
        final chapterUrl = resolveBookSourceUrl(rawUrl, document.baseUri);
        if (!isHttpBookSourceUrl(chapterUrl) ||
            !seenChapterUrls.add(chapterUrl)) {
          continue;
        }
        chapters.add(
          ReaderOnlineChapterRef(
            index: chapters.length,
            title: name.isEmpty ? '第 ${chapters.length + 1} 章' : name,
            url: chapterUrl,
          ),
        );
      }

      if (nextTocRule.isNotEmpty && pageCount < maxTocPages) {
        final List<String> nextUrls;
        try {
          nextUrls = _engine.evaluateStringList(document, nextTocRule);
        } catch (error) {
          throw BookSourceRuleException(
            '目录下一页规则执行失败：${describeBookSourceError(error)}',
          );
        }
        for (final rawNext in nextUrls) {
          final nextUrl = resolveBookSourceUrl(rawNext, document.baseUri);
          if (isHttpBookSourceUrl(nextUrl) &&
              nextUrl != pageKey &&
              !visitedPages.contains(nextUrl)) {
            queue.add(Uri.parse(nextUrl));
          }
        }
      }
    }
    return chapters;
  }

  Future<ReaderOnlineChapter> loadChapter(
    ReaderBookSource source,
    ReaderOnlineBook book,
    ReaderOnlineChapterRef chapter,
  ) async {
    final contentRule = source.contentRule['content'] ?? '';
    if (contentRule.isEmpty) {
      throw const BookSourceRuleException('缺少正文规则 ruleContent.content');
    }
    final nextContentRule = source.contentRule['nextContentUrl'] ?? '';

    var currentUri = Uri.parse(chapter.url);
    final visitedPages = <String>{};
    final buffer = StringBuffer();
    var pageCount = 0;

    while (pageCount < maxContentPages) {
      final pageKey = currentUri.removeFragment().toString();
      if (!visitedPages.add(pageKey)) {
        break;
      }
      final response = await _http.fetch(
        uri: currentUri,
        headers: _headersForSource(
          source,
          referer: isHttpBookSourceUrl(book.bookUrl)
              ? book.bookUrl
              : source.url,
        ),
      );
      final document = BookSourceDocument(
        rawText: response.body,
        baseUri: response.requestUri,
      );
      pageCount += 1;

      final rawContent = _engine.evaluateJoinedString(document, contentRule);
      final plainText = bookSourceHtmlToPlainText(rawContent);
      if (plainText.isNotEmpty) {
        if (buffer.isNotEmpty) {
          buffer.write('\n');
        }
        buffer.write(plainText);
      }

      if (nextContentRule.isEmpty) {
        break;
      }
      final String rawNext;
      try {
        rawNext = _engine.evaluateString(document, nextContentRule);
      } catch (error) {
        throw BookSourceRuleException(
          '正文下一页规则执行失败：${describeBookSourceError(error)}',
        );
      }
      final nextUrl = resolveBookSourceUrl(rawNext, document.baseUri);
      if (!isHttpBookSourceUrl(nextUrl)) {
        break;
      }
      final nextUri = Uri.parse(nextUrl);
      final nextKey = nextUri.removeFragment().toString();
      if (nextKey == pageKey || visitedPages.contains(nextKey)) {
        break;
      }
      currentUri = nextUri;
    }

    final content = buffer.toString().trim();
    if (content.isEmpty) {
      throw const BookSourceRuleException('正文规则未匹配到内容');
    }
    return ReaderOnlineChapter(ref: chapter, content: content);
  }

  Future<ReaderOnlineBookDownload> downloadBook(
    ReaderBookSource source,
    ReaderOnlineBook book, {
    int concurrency = 4,
    void Function(int completed, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final total = book.chapters.length;
    final results = List<ReaderOnlineChapter?>.filled(total, null);
    final errors = <int, String>{};
    var cancelled = false;
    var nextIndex = 0;
    var completed = 0;
    onProgress?.call(0, total);
    if (total == 0) {
      return ReaderOnlineBookDownload(
        book: book,
        chapters: results,
        errors: errors,
        cancelled: false,
      );
    }

    Future<void> worker() async {
      while (true) {
        if (isCancelled?.call() ?? false) {
          cancelled = true;
          return;
        }
        final index = nextIndex;
        if (index >= total) {
          return;
        }
        nextIndex += 1;
        try {
          results[index] = await loadChapter(
            source,
            book,
            book.chapters[index],
          );
        } catch (error) {
          errors[index] = describeBookSourceError(error);
        }
        completed += 1;
        onProgress?.call(completed, total);
      }
    }

    final workerCount = math.max(1, math.min(concurrency, total));
    await Future.wait(<Future<void>>[
      for (var index = 0; index < workerCount; index += 1) worker(),
    ]);

    return ReaderOnlineBookDownload(
      book: book,
      chapters: List<ReaderOnlineChapter?>.unmodifiable(results),
      errors: Map<int, String>.unmodifiable(errors),
      cancelled: cancelled,
    );
  }

  Future<String> fetchImportJsonText(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !isHttpBookSourceUrl(url)) {
      throw const FormatException('请输入有效的 http/https 书源链接');
    }
    final response = await _http.fetch(
      uri: uri,
      headers: const <String, String>{
        'Accept': 'application/json,text/plain,*/*',
      },
    );
    final text = stripBookSourceBom(response.body).trim();
    if (text.isEmpty) {
      throw const FormatException('该链接返回的内容为空');
    }
    final lower = text.toLowerCase();
    if (lower.startsWith('<!doctype html') || lower.startsWith('<html')) {
      throw const FormatException('该链接返回的是网页，不是书源 JSON');
    }
    return text;
  }

  _PreparedSearchRequest _prepareSearchRequest(
    ReaderBookSource source,
    String keyword,
    int page,
  ) {
    final template = source.searchUrl.trim();
    if (template.isEmpty) {
      throw const BookSourceRuleException('书源缺少 searchUrl');
    }
    if (template.startsWith('@js:') || template.contains('<js>')) {
      throw const BookSourceRuleException('searchUrl 使用了暂不支持的 JavaScript 规则');
    }
    final hasKeyPlaceholder = RegExp(
      r'\{\{\s*(key|searchKey)\s*\}\}',
    ).hasMatch(template);
    if (!hasKeyPlaceholder) {
      throw const BookSourceRuleException('searchUrl 中缺少 {{key}} 占位符');
    }

    final splitTemplate = _splitTrailingUrlOptions(template);
    final options = splitTemplate.options;
    final baseTemplate = splitTemplate.urlTemplate;
    if (options['webView'] == true || options['useWebView'] == true) {
      throw const BookSourceRuleException('该搜索地址需要 WebView，暂不支持');
    }
    if ((options['js']?.toString().trim().isNotEmpty ?? false) ||
        (options['bodyJs']?.toString().trim().isNotEmpty ?? false)) {
      throw const BookSourceRuleException('搜索地址使用了暂不支持的 JavaScript 选项');
    }

    final optionHeaders = _parseOptionHeaders(options['headers']);
    final method = (options['method']?.toString().trim().isNotEmpty ?? false)
        ? options['method'].toString().trim().toUpperCase()
        : (options['body'] != null ? 'POST' : 'GET');
    final bodyTemplate = options['body']?.toString();
    final charset = options['charset']?.toString().trim();

    final substitutedUrl = _substituteUrlTemplate(
      baseTemplate,
      keyword: keyword,
      page: page,
      charset: charset,
    );
    final base = sourceBaseUri(source);
    final uri = base.resolve(substitutedUrl);
    if (!isHttpBookSourceUrl(uri.toString())) {
      throw const BookSourceRuleException('searchUrl 解析后不是有效的 http/https 地址');
    }

    final substitutedBody = bodyTemplate == null
        ? null
        : _substituteUrlTemplate(
            bodyTemplate,
            keyword: keyword,
            page: page,
            charset: charset,
          );

    return _PreparedSearchRequest(
      uri: uri,
      method: method,
      body: substitutedBody,
      headers: _headersForSource(source, extra: optionHeaders),
      charset: charset,
    );
  }

  String _substituteUrlTemplate(
    String template, {
    required String keyword,
    required int page,
    String? charset,
  }) {
    var result = template.replaceAllMapped(
      RegExp(r'<([^<>,]+),([^<>,]+)>'),
      (match) => page <= 1 ? match.group(1)! : match.group(2)!,
    );
    final encodedKey = _encodeSearchKeyword(keyword, charset);
    result = result.replaceAllMapped(
      RegExp(r'\{\{\s*(key|searchKey)\s*\}\}'),
      (_) => encodedKey,
    );
    result = result.replaceAllMapped(
      RegExp(r'\{\{\s*page\s*\}\}'),
      (_) => '$page',
    );
    result = result.replaceAllMapped(
      RegExp(r'\{\{\s*pageIndex\s*\}\}'),
      (_) => '${page - 1}',
    );
    final remaining = RegExp(r'\{\{([^{}]+)\}\}').firstMatch(result);
    if (remaining != null) {
      throw BookSourceRuleException(
        'URL 模板使用了暂不支持的表达式：{{${remaining.group(1)}}}',
      );
    }
    return result;
  }

  String _encodeSearchKeyword(String keyword, String? charset) {
    final normalized = charset?.toLowerCase().trim();
    List<int>? bytes;
    if (normalized == 'gbk' ||
        normalized == 'gb2312' ||
        normalized == 'gb_2312-80' ||
        normalized == 'x-gbk' ||
        normalized == 'gb18030') {
      try {
        bytes = gbk.encode(keyword);
      } catch (_) {
        bytes = null;
      }
    } else if (normalized == 'big5' || normalized == 'big5-hkscs') {
      try {
        bytes = big5.encode(keyword);
      } catch (_) {
        bytes = null;
      }
    }
    if (bytes == null) {
      return Uri.encodeQueryComponent(keyword);
    }

    final buffer = StringBuffer();
    for (final byte in bytes) {
      final isUnreserved =
          (byte >= 0x30 && byte <= 0x39) ||
          (byte >= 0x41 && byte <= 0x5A) ||
          (byte >= 0x61 && byte <= 0x7A) ||
          byte == 0x2D ||
          byte == 0x2E ||
          byte == 0x5F ||
          byte == 0x7E;
      if (isUnreserved) {
        buffer.writeCharCode(byte);
      } else {
        buffer.write('%');
        buffer.write(byte.toRadixString(16).padLeft(2, '0').toUpperCase());
      }
    }
    return buffer.toString();
  }

  ({String urlTemplate, Map<String, dynamic> options}) _splitTrailingUrlOptions(
    String template,
  ) {
    final trimmed = template.trim();
    if (!trimmed.endsWith('}')) {
      return (urlTemplate: trimmed, options: const <String, dynamic>{});
    }

    final topLevelCommas = <int>[];
    var brackets = 0;
    var parentheses = 0;
    var braces = 0;
    String? quote;
    for (var index = 0; index < trimmed.length; index += 1) {
      final char = trimmed[index];
      if (quote != null) {
        if (char == '\\' && index + 1 < trimmed.length) {
          index += 1;
        } else if (char == quote) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '[') {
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
      } else if (char == ',' &&
          brackets == 0 &&
          parentheses == 0 &&
          braces == 0) {
        topLevelCommas.add(index);
      }
    }

    for (final commaIndex in topLevelCommas.reversed) {
      final jsonPart = trimmed.substring(commaIndex + 1).trim();
      if (!jsonPart.startsWith('{')) {
        continue;
      }
      try {
        final decoded = jsonDecode(jsonPart);
        if (decoded is Map) {
          return (
            urlTemplate: trimmed.substring(0, commaIndex).trim(),
            options: Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {
        // Try an earlier comma in case the URL itself contained one.
      }
    }
    return (urlTemplate: trimmed, options: const <String, dynamic>{});
  }

  Map<String, String> _parseOptionHeaders(Object? value) {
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
      headers[key.toString()] = rawValue.toString();
    });
    return headers;
  }
}

/// Formats service errors for display in search outcomes and dialogs.
String describeBookSourceError(Object error) {
  if (error is BookSourceRuleException) {
    return error.message;
  }
  if (error is BookSourceHttpException) {
    return error.message;
  }
  if (error is BookSourceCssException) {
    return error.message;
  }
  if (error is FormatException) {
    return error.message;
  }
  final text = error.toString();
  if (text.startsWith('Exception: ')) {
    return text.substring('Exception: '.length);
  }
  return text;
}

/// Combines downloaded chapters into a single text book for CheatReader.
String buildOnlineBookText(ReaderOnlineBookDownload download) {
  final book = download.book;
  final buffer = StringBuffer();
  buffer.writeln(book.title);
  if (book.author.isNotEmpty) {
    buffer.writeln('作者：${book.author}');
  }
  buffer.writeln('来源：${book.source.name}');
  if (book.intro.isNotEmpty) {
    buffer.writeln('简介：${book.intro}');
  }
  for (var index = 0; index < book.chapters.length; index += 1) {
    final ref = book.chapters[index];
    final chapter = download.chapters[index];
    buffer.writeln(ref.title);
    if (chapter != null) {
      buffer.writeln(chapter.content);
    } else {
      final reason = download.errors[index] ?? '未知错误';
      buffer.writeln('（本章加载失败：$reason）');
    }
  }
  return buffer.toString().trim();
}

/// Text body for reading a single fetched chapter.
String buildOnlineChapterText(ReaderOnlineChapter chapter) {
  return '${chapter.ref.title}\n${chapter.content}';
}

class _PreparedSearchRequest {
  const _PreparedSearchRequest({
    required this.uri,
    required this.method,
    required this.body,
    required this.headers,
    required this.charset,
  });

  final Uri uri;
  final String method;
  final String? body;
  final Map<String, String> headers;
  final String? charset;
}
