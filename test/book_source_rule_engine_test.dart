import 'package:cheatreader/src/book_source/book_source_html_text.dart';
import 'package:cheatreader/src/book_source/book_source_rule_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' as dom;

const _html = '''
<html>
<head>
  <meta name="author" content="元数据作者">
</head>
<body>
  <div id="content"><p>正文一</p><script>alert(1)</script><p>请收藏本站</p></div>
  <div class="book-list">
    <div class="item">
      <h3><a href="/book/1">第一本书</a></h3>
      <span class="author">作者甲</span>
      <span class="tag">玄幻</span>
      <span class="tag">连载</span>
      <span class="intro">简介一</span>
    </div>
    <div class="item">
      <h3><a href="/book/2">第二本书</a></h3>
      <span class="author">作者乙</span>
      <span class="tag">都市</span>
    </div>
    <div class="item">
      <h3><a href="/book/3">第三本书</a></h3>
      <span class="author">作者丙</span>
    </div>
  </div>
  <ul id="chapters">
    <li><a href="/c/1">第一章 开始</a></li>
    <li><a href="/c/2">第二章 继续</a></li>
  </ul>
</body>
</html>
''';

const _json = '''
{
  "data": {
    "list": [
      {"title": "A", "author": "甲", "price": 10, "tags": ["x", "y"]},
      {"title": "B", "author": "乙", "price": 20, "tags": ["z"]}
    ]
  }
}
''';

void main() {
  const engine = BookSourceRuleEngine();
  BookSourceDocument htmlDoc() => BookSourceDocument(
    rawText: _html,
    baseUri: Uri.parse('https://example.com/search?q=test'),
  );
  BookSourceDocument jsonDoc() => BookSourceDocument(
    rawText: _json,
    baseUri: Uri.parse('https://example.com/api/search'),
  );

  group('CSS selectors', () {
    test('finds elements and resolves relative attributes', () {
      final doc = htmlDoc();
      final items = engine.evaluateList(doc, '.book-list .item');
      expect(items, hasLength(3));
      final first = items.first;
      expect(engine.evaluateString(doc, '.author@text', scope: first), '作者甲');
      expect(
        engine.evaluateString(doc, 'a@href', scope: first),
        'https://example.com/book/1',
      );
      expect(
        engine.evaluateString(doc, '@css:.item:eq(1) .author@text'),
        '作者乙',
      );
      expect(
        engine.evaluateString(doc, '@css:.item:eq(-1) .author@text'),
        '作者丙',
      );
    });

    test('supports jsoup positional and filter pseudo classes', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateString(doc, r'@css:.item:nth-child(2) .author@text'),
        '作者乙',
      );
      expect(engine.evaluateString(doc, '.item:lt(1) .author@text'), '作者甲');
      expect(engine.evaluateString(doc, '.item:gt(1) .author@text'), '作者丙');
      expect(
        engine.evaluateString(doc, '.item:has(.intro) .author@text'),
        '作者甲',
      );
      expect(
        engine.evaluateString(doc, '.item:contains(第二本书) .author@text'),
        '作者乙',
      );
      expect(
        engine.evaluateString(doc, '.item:not(.item:first-child) .author@text'),
        '作者乙',
      );
      expect(
        engine.evaluateString(
          doc,
          '@css:.item:nth-child(2n+1):last-child .author@text',
        ),
        '作者丙',
      );
      expect(
        engine.evaluateList(doc, '.item:nth-child(even) .author@text'),
        <String>['作者乙'],
      );
      expect(
        engine.evaluateList(doc, '.item:nth-child(-n+2) .author@text'),
        <String>['作者甲', '作者乙'],
      );
      expect(
        engine.evaluateString(
          doc,
          '@css:#chapters li:nth-child(odd):last-child a@text',
        ),
        '',
      );
    });

    test('supports attribute selectors', () {
      final doc = htmlDoc();
      expect(engine.evaluateList(doc, r'a[href^="/book/"]@href'), <String>[
        'https://example.com/book/1',
        'https://example.com/book/2',
        'https://example.com/book/3',
      ]);
      expect(engine.evaluateString(doc, '.item:eq(0) .tag:eq(0)@text'), '玄幻');
      expect(
        engine.evaluateString(doc, '.item:eq(0) .intro:last-child@text'),
        '简介一',
      );
    });

    test('extracts text, html and arbitrary attributes', () {
      final doc = htmlDoc();
      final content = engine.evaluateString(doc, '#content@html');
      expect(content, contains('<p>正文一</p>'));
      expect(engine.evaluateString(doc, '#content@text'), contains('正文一'));
      final anchor = engine
          .evaluateList(doc, '#chapters a')
          .cast<dom.Element>()
          .first;
      expect(engine.evaluateString(doc, 'text', scope: anchor), '第一章 开始');
      expect(
        engine.evaluateString(doc, 'href', scope: anchor),
        'https://example.com/c/1',
      );
      expect(
        engine.evaluateString(doc, '@attr(href)', scope: anchor),
        'https://example.com/c/1',
      );
    });
  });

  group('Legacy default syntax', () {
    test('chains class, tag and index steps', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateList(
          doc,
          'class.book-list@class.item@class.author@text',
        ),
        <String>['作者甲', '作者乙', '作者丙'],
      );
      expect(
        engine.evaluateString(doc, 'class.book-list@class.item.1@tag.a@href'),
        'https://example.com/book/2',
      );
      expect(
        engine.evaluateList(doc, 'id.chapters@tag.li@tag.a@href'),
        <String>['https://example.com/c/1', 'https://example.com/c/2'],
      );
      expect(
        engine.evaluateString(doc, 'id.chapters@tag.li.-1@tag.a@text'),
        '第二章 继续',
      );
    });

    test('supports bracket indexes, slices, exclusions and lists', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateList(
          doc,
          'class.book-list@class.item[0,2]@class.author@text',
        ),
        <String>['作者甲', '作者丙'],
      );
      expect(
        engine.evaluateList(doc, 'id.chapters@tag.li[-1:0]@tag.a@text'),
        <String>['第二章 继续', '第一章 开始'],
      );
      expect(
        engine.evaluateList(doc, 'id.chapters@tag.li.!0:1@tag.a@text'),
        <String>['第二章 继续'],
      );
      expect(
        engine.evaluateList(doc, 'id.chapters@tag.li.0@tag.a@text'),
        <String>['第一章 开始'],
      );
    });

    test('extracts text from matched elements when no accessor is given', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateString(doc, 'class.book-list@class.item.2@tag.a'),
        '第三本书',
      );
    });
  });

  group('Regex rules', () {
    test('applies cleanup regexes repeatedly', () {
      final doc = htmlDoc();
      final cleaned = engine.evaluateString(
        doc,
        r'id.content@html##<script[\s\S]*?</script>|请收藏.*',
      );
      expect(cleaned, isNot(contains('script')));
      expect(cleaned, isNot(contains('请收藏')));
      expect(cleaned, contains('正文一'));
      expect(bookSourceHtmlToPlainText(cleaned), '正文一');
    });

    test('standalone OnlyOne regex extracts the first match', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateString(doc, r'##name="author" content="([^"]+)"##$1###'),
        '元数据作者',
      );
      expect(engine.evaluateString(doc, r'##not-found-(\d+)##$1###'), '');
    });

    test('AllInOne regex builds lists and supports reversal', () {
      final doc = htmlDoc();
      expect(engine.evaluateList(doc, r':/book/(\d+)'), <String>[
        '1',
        '2',
        '3',
      ]);
      expect(engine.evaluateList(doc, r'-:/book/(\d+)'), <String>[
        '3',
        '2',
        '1',
      ]);
    });
  });

  group('Joined extraction', () {
    test('joins multiple matched content elements', () {
      final doc = BookSourceDocument(
        rawText:
            '<div class="chapter-content"><p>第一段</p>'
            '<p>第二段<span>补充</span></p></div>',
        baseUri: Uri.parse('https://example.com/chapter'),
      );
      expect(
        engine.evaluateJoinedString(doc, '@css:.chapter-content p@text'),
        '第一段\n第二段补充',
      );
      expect(
        engine.evaluateJoinedString(doc, '@css:.chapter-content p@textNodes'),
        '第一段\n第二段补充',
      );
    });
  });

  group('JSONPath rules', () {
    test('reads nested lists and per-item fields', () {
      final doc = jsonDoc();
      final items = engine.evaluateList(doc, r'$.data.list[*]');
      expect(items, hasLength(2));
      expect(engine.evaluateString(doc, r'$.title', scope: items.first), 'A');
      expect(engine.evaluateString(doc, 'author', scope: items.last), '乙');
      expect(engine.evaluateList(doc, r'$.data.list[*].title'), <String>[
        'A',
        'B',
      ]);
      expect(engine.evaluateList(doc, r'@json:$.data.list'), hasLength(2));
    });

    test('supports indexes, slices, unions and recursive descent', () {
      final doc = jsonDoc();
      expect(engine.evaluateString(doc, r'$.data.list[-1].title'), 'B');
      expect(engine.evaluateList(doc, r'$.data.list[0:2].title'), <String>[
        'A',
        'B',
      ]);
      expect(engine.evaluateList(doc, r'$.data.list[::-1].title'), <String>[
        'B',
        'A',
      ]);
      expect(engine.evaluateList(doc, r'$.data.list[0,1].title'), <String>[
        'A',
        'B',
      ]);
      expect(engine.evaluateList(doc, r'$..title'), <String>['A', 'B']);
      expect(engine.evaluateString(doc, r"$.data.list[1]['title']"), 'B');
    });

    test('filters items with simple predicates', () {
      final doc = jsonDoc();
      expect(
        engine.evaluateList(doc, r'$.data.list[?(@.price > 15)].title'),
        <String>['B'],
      );
      expect(
        engine.evaluateList(doc, r"$.data.list[?(@.author == '甲')].title"),
        <String>['A'],
      );
      expect(
        engine.evaluateList(
          doc,
          r"$.data.list[?(@.price >= 10 && @.author != '甲')].title",
        ),
        <String>['B'],
      );
    });
  });

  group('composition and errors', () {
    test('supports ||, && and @@', () {
      final doc = htmlDoc();
      expect(
        engine.evaluateString(doc, '.missing@text||.item:eq(1) .author@text'),
        '作者乙',
      );
      expect(
        engine.evaluateString(
          doc,
          '.item:eq(0) .tag:eq(0)@text&&.item:eq(0) .author@text',
        ),
        '玄幻\n作者甲',
      );
      expect(engine.evaluateList(doc, '.book-list@@.author@text'), <String>[
        '作者甲',
        '作者乙',
        '作者丙',
      ]);
      expect(engine.evaluateString(doc, '@@.item:eq(2) .author@text'), '作者丙');
    });

    test('reports JavaScript and XPath rules clearly', () {
      final doc = htmlDoc();
      expect(
        () => engine.evaluateString(doc, '@js:result'),
        throwsA(
          isA<BookSourceRuleException>().having(
            (error) => error.message,
            'message',
            contains('JavaScript'),
          ),
        ),
      );
      expect(
        () => engine.evaluateString(doc, '@css:.item@text<js>result</js>'),
        throwsA(
          isA<BookSourceRuleException>().having(
            (error) => error.message,
            'message',
            contains('JavaScript'),
          ),
        ),
      );
      expect(
        () => engine.evaluateString(doc, '@xpath://div[@id="content"]'),
        throwsA(
          isA<BookSourceRuleException>().having(
            (error) => error.message,
            'message',
            contains('XPath'),
          ),
        ),
      );
    });
  });
}
