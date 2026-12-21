import 'dart:convert';

import 'package:cheatreader/src/book_source/book_source_rule_engine.dart';
import 'package:cheatreader/src/book_source/reader_book_source.dart';
import 'package:cheatreader/src/book_source/reader_book_source_http.dart';
import 'package:cheatreader/src/book_source/reader_book_source_service.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _siteUrl = 'https://mock.test';

Map<String, Object?> _htmlSourceMap({
  String? searchUrl,
  Map<String, Object?>? searchRuleOverrides,
}) {
  return <String, Object?>{
    'bookSourceName': '模拟 HTML 源',
    'bookSourceUrl': _siteUrl,
    'bookSourceGroup': '测试',
    'searchUrl': searchUrl ?? '/search?q={{key}}',
    'header': jsonEncode(<String, String>{'X-Source-Test': 'yes'}),
    'ruleSearch': <String, Object?>{
      'bookList': '.result-list .book-item',
      'name': '.book-title@text',
      'author': '.book-author@text',
      'kind': '.book-kind@text',
      'lastChapter': '.book-latest@text',
      'intro': '.book-intro@text',
      'bookUrl': '.book-title@href',
      'coverUrl': '.cover@src',
      ...?searchRuleOverrides,
    },
    'ruleBookInfo': <String, Object?>{
      'name': '#info h1@text',
      'author': '#info .author@text',
      'intro': '#info .intro@text',
      'tocUrl': '.toc-link@href',
      'coverUrl': '.cover@src',
    },
    'ruleToc': <String, Object?>{
      'chapterList': '#chapters li a',
      'chapterName': '@text',
      'chapterUrl': '@href',
      'nextTocUrl': '.next-toc@href',
    },
    'ruleContent': <String, Object?>{
      'content': r'#content@html##<script[\s\S]*?</script>|请收藏.*',
      'nextContentUrl': '.next-page@href',
    },
  };
}

ReaderBookSource _source(Map<String, Object?> map) {
  return ReaderBookSource.fromJson(
    jsonDecode(jsonEncode(map)) as Map<String, dynamic>,
  );
}

http.Response _htmlResponse(String body) {
  return http.Response(
    body,
    200,
    headers: const <String, String>{'content-type': 'text/html; charset=utf-8'},
  );
}

String _searchPage() {
  return '''
<html><body>
<div class="result-list">
  <div class="book-item">
    <a class="book-title" href="/book/1">测试之书</a>
    <img class="cover" src="/covers/1.jpg">
    <span class="book-author">作者甲</span>
    <span class="book-kind">玄幻</span>
    <span class="book-latest">第3章 终章</span>
    <p class="book-intro">这是简介</p>
  </div>
  <div class="book-item">
    <a class="book-title" href="/book/2">测试之二</a>
    <img class="cover" src="https://cdn.mock.test/cover2.jpg">
    <span class="book-author">作者乙</span>
    <span class="book-kind">都市</span>
    <span class="book-latest">第10章 新章</span>
    <p class="book-intro">第二本简介</p>
  </div>
</div>
</body></html>
''';
}

String _bookDetailPage() {
  return '''
<html><body>
<div id="info">
  <h1>测试之书（详情）</h1>
  <span class="author">作者甲</span>
  <p class="intro">详情简介</p>
  <a class="toc-link" href="/book/1/toc">目录</a>
</div>
</body></html>
''';
}

String _tocPage(int page) {
  if (page == 1) {
    return '''
<html><body>
<ul id="chapters">
  <li><a href="/book/1/chapter/1">第一章 开端</a></li>
  <li><a href="/book/1/chapter/2">第二章 发展</a></li>
</ul>
<a class="next-toc" href="/book/1/toc?page=2">下一页</a>
</body></html>
''';
  }
  return '''
<html><body>
<ul id="chapters">
  <li><a href="/book/1/chapter/3">第三章 结局</a></li>
</ul>
<a class="next-toc" href="javascript:void(0)">下一页</a>
</body></html>
''';
}

String _chapterOnePage(int page) {
  if (page == 1) {
    return '''
<html><body>
<div id="content"><p>第一段&nbsp;内容</p><script>bad()</script><p>请收藏本站</p></div>
<a class="next-page" href="/book/1/chapter/1?page=2">下一页</a>
</body></html>
''';
  }
  return '''
<html><body>
<div id="content"><p>第二段内容</p></div>
<a class="next-page" href="javascript:void(0)">下一页</a>
</body></html>
''';
}

class _MockSite {
  final List<http.Request> requests = <http.Request>[];
  final Set<String> failingChapterPaths = <String>{};

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final uri = request.url;
    final path = uri.path;

    if (request.method == 'GET' && path == '/search') {
      return _htmlResponse(_searchPage());
    }
    if (request.method == 'POST' && path == '/post-search') {
      return http.Response.bytes(
        gbk.encode(
          _searchPage().replaceAll('测试之书', '国标之书').replaceAll('作者甲', '国标作者'),
        ),
        200,
        headers: const <String, String>{'content-type': 'text/html'},
      );
    }
    if (path == '/api/search') {
      return http.Response(
        jsonEncode(<String, Object?>{
          'data': <String, Object?>{
            'list': <Map<String, Object?>>[
              <String, Object?>{
                'title': 'JSON 之书',
                'author': 'JSON 作者',
                'latest': 'JSON 最新章',
                'url': '/json/book/9',
              },
            ],
          },
        }),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    }
    if (path == '/book/1') {
      return _htmlResponse(_bookDetailPage());
    }
    if (path == '/book/1/toc') {
      final page = int.tryParse(uri.queryParameters['page'] ?? '1') ?? 1;
      return _htmlResponse(_tocPage(page));
    }
    if (path == '/book/1/chapter/1') {
      final page = int.tryParse(uri.queryParameters['page'] ?? '1') ?? 1;
      return _htmlResponse(_chapterOnePage(page));
    }
    if (path == '/book/1/chapter/2') {
      if (failingChapterPaths.contains(path)) {
        return http.Response('server error', 500);
      }
      return _htmlResponse('''
<html><body>
<div id="content"><p>第二章正文</p></div>
<a class="next-page" href="#">下一页</a>
</body></html>
''');
    }
    if (path == '/book/1/chapter/3') {
      if (failingChapterPaths.contains(path)) {
        return http.Response('server error', 500);
      }
      return _htmlResponse('''
<html><body>
<div id="content"><p>第三章正文</p></div>
<a class="next-page" href="javascript:void(0)">下一页</a>
</body></html>
''');
    }
    return http.Response('not found', 404);
  });
}

ReaderBookSourceService _createService(_MockSite site) {
  return ReaderBookSourceService(
    httpClient: ReaderBookSourceHttpClient(client: site.client),
  );
}

String _percentDecodeWithGbk(String value) {
  final bytes = <int>[];
  for (var index = 0; index < value.length; index += 1) {
    final char = value[index];
    if (char == '%' && index + 2 < value.length) {
      bytes.add(int.parse(value.substring(index + 1, index + 3), radix: 16));
      index += 2;
    } else {
      bytes.add(char.codeUnitAt(0));
    }
  }
  return gbk.decode(bytes);
}

void main() {
  test('searches HTML sources and resolves relative fields', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final source = _source(_htmlSourceMap());

    final results = await service.search(source, '测试 书');

    expect(results, hasLength(2));
    final first = results.first;
    expect(first.title, '测试之书');
    expect(first.author, '作者甲');
    expect(first.kind, '玄幻');
    expect(first.lastChapter, '第3章 终章');
    expect(first.intro, '这是简介');
    expect(first.bookUrl, 'https://mock.test/book/1');
    expect(first.coverUrl, 'https://mock.test/covers/1.jpg');
    expect(results.last.coverUrl, 'https://cdn.mock.test/cover2.jpg');

    final searchRequest = site.requests.single;
    expect(searchRequest.url.queryParameters['q'], '测试 书');
    final headerEntry = searchRequest.headers.entries.firstWhere(
      (entry) => entry.key.toLowerCase() == 'x-source-test',
    );
    expect(headerEntry.value, 'yes');
    final refererEntry = searchRequest.headers.entries.firstWhere(
      (entry) => entry.key.toLowerCase() == 'referer',
    );
    expect(refererEntry.value, _siteUrl);
  });

  test('loads details, paginated TOC and paginated chapter content', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final source = _source(_htmlSourceMap());
    final results = await service.search(source, '测试');

    final book = await service.loadBook(source, results.first);

    expect(book.title, '测试之书（详情）');
    expect(book.author, '作者甲');
    expect(book.intro, '详情简介');
    expect(book.tocUrl, 'https://mock.test/book/1/toc');
    expect(book.chapters.map((chapter) => chapter.title).toList(), <String>[
      '第一章 开端',
      '第二章 发展',
      '第三章 结局',
    ]);
    expect(book.chapters.map((chapter) => chapter.url).toList(), <String>[
      'https://mock.test/book/1/chapter/1',
      'https://mock.test/book/1/chapter/2',
      'https://mock.test/book/1/chapter/3',
    ]);

    final chapter = await service.loadChapter(
      source,
      book,
      book.chapters.first,
    );
    expect(chapter.content, '第一段 内容\n第二段内容');
    expect(chapter.content, isNot(contains('请收藏')));
    final pageTwoRequests = site.requests.where(
      (request) =>
          request.url.path == '/book/1/chapter/1' &&
          request.url.queryParameters['page'] == '2',
    );
    expect(pageTwoRequests, hasLength(1));

    final chapterTwo = await service.loadChapter(
      source,
      book,
      book.chapters[1],
    );
    expect(chapterTwo.content, '第二章正文');
    final chapterTwoRequests = site.requests.where(
      (request) => request.url.path == '/book/1/chapter/2',
    );
    expect(chapterTwoRequests, hasLength(1));
  });

  test('downloads the whole book in order and records failures', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final source = _source(_htmlSourceMap());
    final results = await service.search(source, '测试');
    final book = await service.loadBook(source, results.first);

    final progress = <int>[];
    final download = await service.downloadBook(
      source,
      book,
      onProgress: (completed, total) => progress.add(completed),
    );
    expect(download.cancelled, isFalse);
    expect(download.failedIndexes, isEmpty);
    expect(download.chapters, everyElement(isNotNull));
    expect(progress.first, 0);
    expect(progress.last, 3);

    final text = buildOnlineBookText(download);
    expect(text, contains('测试之书（详情）'));
    expect(text, contains('作者：作者甲'));
    expect(text, contains('来源：模拟 HTML 源'));
    expect(text, contains('简介：详情简介'));
    expect(text, contains('第一章 开端'));
    expect(text, contains('第二段内容'));
    expect(text.indexOf('第二章正文'), lessThan(text.indexOf('第三章正文')));

    site.failingChapterPaths.add('/book/1/chapter/2');
    final partial = await service.downloadBook(source, book);
    expect(partial.failedIndexes, <int>[1]);
    expect(partial.errors[1], contains('HTTP 500'));
    final partialText = buildOnlineBookText(partial);
    expect(partialText, contains('（本章加载失败：HTTP 500）'));
    expect(partialText, contains('第三章正文'));

    final cancelled = await service.downloadBook(
      source,
      book,
      isCancelled: () => true,
    );
    expect(cancelled.cancelled, isTrue);
  });

  test('isolates per-source failures during aggregate search', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final good = _source(_htmlSourceMap());
    final notFound = _source(_htmlSourceMap(searchUrl: '/missing?q={{key}}'));
    final scripted = _source(
      _htmlSourceMap(
        searchRuleOverrides: <String, Object?>{'author': '@js:result'},
      ),
    );

    final progress = <int>[];
    final report = await service.searchAll(
      <ReaderBookSource>[good, notFound, scripted],
      '测试',
      onProgress: (completed, total, outcomes) {
        expect(total, 3);
        progress.add(completed);
      },
    );

    expect(report.outcomes, hasLength(3));
    expect(report.successCount, 2);
    expect(report.failureCount, 1);
    expect(report.results, hasLength(4));
    expect(report.outcomes[0].results, hasLength(2));
    expect(report.outcomes[1].error, contains('HTTP 404'));
    // Optional field rules that use JS do not fail the whole source.
    expect(report.outcomes[2].error, isNull);
    expect(report.outcomes[2].results, hasLength(2));
    expect(report.outcomes[2].results.first.author, isEmpty);
    expect(progress, <int>[1, 2, 3]);

    final strictScripted = _source(
      _htmlSourceMap(
        searchRuleOverrides: <String, Object?>{'name': '@js:result'},
      ),
    );
    final strictReport = await service.searchAll(<ReaderBookSource>[
      strictScripted,
    ], '测试');
    expect(strictReport.failureCount, 1);
    expect(strictReport.outcomes.single.error, contains('JavaScript'));
  });

  test('supports JSON search responses', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final source = _source(<String, Object?>{
      'bookSourceName': '模拟 JSON 源',
      'bookSourceUrl': _siteUrl,
      'searchUrl': '/api/search?key={{key}}',
      'ruleSearch': <String, Object?>{
        'bookList': r'$.data.list[*]',
        'name': r'$.title',
        'author': r'$.author',
        'lastChapter': r'$.latest',
        'bookUrl': r'$.url',
      },
    });

    final results = await service.search(source, 'JSON');

    expect(results, hasLength(1));
    expect(results.single.title, 'JSON 之书');
    expect(results.single.author, 'JSON 作者');
    expect(results.single.lastChapter, 'JSON 最新章');
    expect(results.single.bookUrl, 'https://mock.test/json/book/9');
  });

  test('supports POST search options and GBK responses', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);
    final source = _source(
      _htmlSourceMap(
        searchUrl:
            '/post-search,{"method":"POST","body":"keyword={{key}}&page={{page}}","charset":"gbk"}',
      ),
    );

    final results = await service.search(source, '测试');
    expect(results, hasLength(2));
    expect(results.first.title, '国标之书');
    expect(results.first.author, '国标作者');

    final postRequest = site.requests.single;
    expect(postRequest.method, 'POST');
    final body = gbk.decode(postRequest.bodyBytes);
    expect(body, contains('page=1'));
    final keywordPair = body
        .split('&')
        .firstWhere((pair) => pair.startsWith('keyword='));
    expect(
      _percentDecodeWithGbk(keywordPair.substring('keyword='.length)),
      '测试',
    );
    expect(
      postRequest.headers.entries
          .firstWhere((entry) => entry.key.toLowerCase() == 'content-type')
          .value,
      contains('gbk'),
    );
  });

  test('rejects unsupported JS URLs and templates without a key', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);

    final jsSource = _source(
      _htmlSourceMap(searchUrl: '@js:baseUrl + "/search?q=" + key'),
    );
    await expectLater(
      service.search(jsSource, '测试'),
      throwsA(
        isA<BookSourceRuleException>().having(
          (error) => error.message,
          'message',
          contains('JavaScript'),
        ),
      ),
    );

    final noKeySource = _source(_htmlSourceMap(searchUrl: '/search'));
    await expectLater(
      service.search(noKeySource, '测试'),
      throwsA(
        isA<BookSourceRuleException>().having(
          (error) => error.message,
          'message',
          contains('{{key}}'),
        ),
      ),
    );

    final dynamicTemplate = _source(
      _htmlSourceMap(searchUrl: '/search?q={{key}}&t={{(page-1)*20}}'),
    );
    await expectLater(
      service.search(dynamicTemplate, '测试'),
      throwsA(isA<BookSourceRuleException>()),
    );
  });

  test('fetchImportJsonText rejects HTML pages', () async {
    final site = _MockSite();
    final service = _createService(site);
    addTearDown(service.dispose);

    await expectLater(
      service.fetchImportJsonText('https://mock.test/search?q=x'),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('网页'),
        ),
      ),
    );
  });
}
