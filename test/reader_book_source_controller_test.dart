import 'dart:convert';
import 'dart:io';

import 'package:cheatreader/src/book_source/reader_book_source.dart';
import 'package:cheatreader/src/book_source/reader_book_source_controller.dart';
import 'package:cheatreader/src/book_source/reader_book_source_http.dart';
import 'package:cheatreader/src/book_source/reader_book_source_service.dart';
import 'package:cheatreader/src/book_source/reader_book_source_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> _searchSourceMap({
  required String name,
  required String url,
  required String searchPath,
}) {
  return <String, Object?>{
    'bookSourceName': name,
    'bookSourceUrl': url,
    'searchUrl': '$searchPath?q={{key}}',
    'ruleSearch': <String, Object?>{
      'bookList': '.list .item',
      'name': '.name@text',
      'author': '.author@text',
      'bookUrl': '.name@href',
    },
  };
}

String _searchPage(String title) {
  return '''
<html><body><div class="list"><div class="item">
  <a class="name" href="/book/${Uri.encodeComponent(title)}">$title</a>
  <span class="author">作者</span>
</div></div></body></html>
''';
}

http.Response _htmlResponse(String body) {
  return http.Response(
    body,
    200,
    headers: const <String, String>{'content-type': 'text/html; charset=utf-8'},
  );
}

class _FailingSourceStorage extends MemoryReaderBookSourceStorage {
  _FailingSourceStorage({super.initialSources});

  bool failSave = false;

  @override
  Future<void> save(List<ReaderBookSource> sources) async {
    if (failSave) {
      throw const FileSystemException('disk full');
    }
    await super.save(sources);
  }
}

void main() {
  test('importer validates entries and handles stringified rules', () {
    final payload = <Object?>[
      <String, Object?>{
        'bookSourceName': '源A',
        'bookSourceUrl': 'a.test',
        'searchUrl': '/s?q={{key}}',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      },
      <String, Object?>{
        'bookSourceName': '源B',
        'bookSourceUrl': 'https://b.test',
        'searchUrl': '/s?q={{key}}',
        'ruleSearch': jsonEncode(<String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        }),
        'header': jsonEncode(<String, String>{'X-A': '1'}),
      },
      <String, Object?>{
        'bookSourceName': '源A更新',
        'bookSourceUrl': 'https://a.test',
        'searchUrl': '/s2?q={{key}}',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      },
      <String, Object?>{'bookSourceName': '无地址', 'searchUrl': '/s?q={{key}}'},
      <String, Object?>{
        'bookSourceName': '无搜索',
        'bookSourceUrl': 'https://c.test',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      },
      <String, Object?>{
        'bookSourceName': '音频源',
        'bookSourceUrl': 'https://d.test',
        'bookSourceType': 1,
        'searchUrl': '/s?q={{key}}',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      },
      <String, Object?>{
        'bookSourceName': '缺规则',
        'bookSourceUrl': 'https://e.test',
        'searchUrl': '/s?q={{key}}',
        'ruleSearch': <String, Object?>{'bookList': '.x', 'name': '@text'},
      },
      <String, Object?>{
        'bookSourceName': 'JS链接',
        'bookSourceUrl': 'https://f.test',
        'searchUrl': '@js:baseUrl + key',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      },
    ];

    final parsed = ReaderBookSourceImporter.parse(jsonEncode(payload));

    expect(parsed.totalEntries, 8);
    expect(parsed.sources, hasLength(2));
    expect(parsed.issues, hasLength(5));
    expect(parsed.sources.first.name, '源A更新');
    expect(parsed.sources.first.url, 'https://a.test');
    expect(parsed.sources.last.name, '源B');
    expect(parsed.sources.last.headers['X-A'], '1');
    expect(parsed.sources.last.searchRule['bookList'], '.x');

    final reasons = parsed.issues.map((issue) => issue.describe()).join('\n');
    expect(reasons, contains('bookSourceUrl'));
    expect(reasons, contains('searchUrl'));
    expect(reasons, contains('文字书源'));
    expect(reasons, contains('ruleSearch'));
    expect(reasons, contains('JavaScript'));

    final wrapped = ReaderBookSourceImporter.parse(
      jsonEncode(<String, Object?>{
        'sources': <Object?>[payload.first],
      }),
    );
    expect(wrapped.sources.single.name, '源A');

    final single = ReaderBookSourceImporter.parse(
      jsonEncode(<String, Object?>{
        'bookSourceUrl': 'single.test',
        'searchUrl': '/s?q={{key}}',
        'ruleSearch': <String, Object?>{
          'bookList': '.x',
          'name': '@text',
          'bookUrl': '@href',
        },
      }),
    );
    expect(single.sources.single.url, 'https://single.test');
    expect(single.sources.single.name, 'single.test');

    expect(() => ReaderBookSourceImporter.parse(''), throwsFormatException);
    expect(
      () => ReaderBookSourceImporter.parse('{not json'),
      throwsFormatException,
    );
  });

  test('file storage persists sources and enabled flags', () async {
    final directory = await Directory.systemTemp.createTemp(
      'cheatreader-book-sources-',
    );
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final storage = FileReaderBookSourceStorage(() async => directory);

    expect(await storage.load(), isEmpty);

    final first = ReaderBookSource.fromJson(
      _searchSourceMap(name: '源A', url: 'https://a.test', searchPath: '/a'),
    ).copyWith(enabled: false);
    final second = ReaderBookSource.fromJson(
      _searchSourceMap(name: '源B', url: 'https://b.test', searchPath: '/b'),
    );
    await storage.save(<ReaderBookSource>[first, second]);

    final file = File('${directory.path}/book_sources.json');
    expect(await file.exists(), isTrue);

    final reloaded = await FileReaderBookSourceStorage(
      () async => directory,
    ).load();
    expect(reloaded.map((source) => source.name).toList(), <String>[
      '源A',
      '源B',
    ]);
    expect(reloaded.first.enabled, isFalse);
    expect(reloaded.last.enabled, isTrue);
    expect(reloaded.last.searchRule['bookList'], '.list .item');
  });

  test('controller imports, updates, toggles, removes and searches', () async {
    final requestedPaths = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      requestedPaths.add(path);
      if (path == '/search-a') {
        return _htmlResponse(_searchPage('A书'));
      }
      if (path == '/search-b') {
        return _htmlResponse(_searchPage('B书'));
      }
      if (path == '/search-c') {
        return _htmlResponse(_searchPage('C书'));
      }
      if (path == '/sources.json') {
        return http.Response(
          jsonEncode(<Object?>[
            _searchSourceMap(
              name: '远端源D',
              url: 'https://d.test',
              searchPath: '/search-d',
            ),
          ]),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      return http.Response('not found', 404);
    });
    final storage = MemoryReaderBookSourceStorage();
    final service = ReaderBookSourceService(
      httpClient: ReaderBookSourceHttpClient(client: client),
    );
    final controller = ReaderBookSourceController(
      storage: storage,
      service: service,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.sources, isEmpty);
    expect(controller.initialized, isTrue);

    final mapA = _searchSourceMap(
      name: '源A',
      url: 'https://a.test',
      searchPath: '/search-a',
    );
    final mapB = _searchSourceMap(
      name: '源B',
      url: 'https://b.test',
      searchPath: '/search-b',
    );
    final mapC = _searchSourceMap(
      name: '源C',
      url: 'https://c.test',
      searchPath: '/search-c',
    );

    final firstImport = await controller.importFromJsonText(
      jsonEncode(<Object?>[mapA, mapB]),
    );
    expect(firstImport.addedCount, 2);
    expect(firstImport.updatedCount, 0);
    expect(controller.sources, hasLength(2));

    final updatedB = <String, Object?>{...mapB, 'bookSourceName': '源B更新'};
    final secondImport = await controller.importFromJsonText(
      jsonEncode(<Object?>[updatedB, mapC]),
    );
    expect(secondImport.addedCount, 1);
    expect(secondImport.updatedCount, 1);
    expect(controller.sources, hasLength(3));
    expect(controller.sourceByUrl('https://b.test')!.name, '源B更新');

    await controller.setSourceEnabled('https://a.test', false);
    expect(controller.enabledCount, 2);
    expect(
      controller.enabledSources.map((source) => source.url),
      isNot(contains('https://a.test')),
    );
    expect(
      (await storage.load())
          .firstWhere((source) => source.url == 'https://a.test')
          .enabled,
      isFalse,
    );

    requestedPaths.clear();
    final report = await controller.search('书');
    expect(report.results, hasLength(2));
    expect(report.results.map((result) => result.title).toSet(), <String>{
      'B书',
      'C书',
    });
    expect(requestedPaths, isNot(contains('/search-a')));
    expect(requestedPaths, containsAll(<String>['/search-b', '/search-c']));

    requestedPaths.clear();
    final explicitReport = await controller.searchSources(<ReaderBookSource>[
      controller.sourceByUrl('https://a.test')!,
    ], '书');
    expect(explicitReport.results.single.title, 'A书');
    expect(requestedPaths, <String>['/search-a']);

    final remoteResult = await controller.importFromUrl(
      'https://a.test/sources.json',
    );
    expect(remoteResult.addedCount, 1);
    expect(controller.sourceByUrl('https://d.test')!.name, '远端源D');

    await controller.removeSource('https://b.test');
    expect(controller.sourceByUrl('https://b.test'), isNull);
    expect(controller.sources, hasLength(3));

    await controller.setAllEnabled(false);
    expect(controller.enabledCount, 0);
    await controller.setAllEnabled(true);
    expect(controller.enabledCount, 3);

    final persisted = await storage.load();
    expect(persisted, hasLength(3));
    expect(persisted.every((source) => source.enabled), isTrue);
  });

  test('controller keeps state when storage writes fail', () async {
    final storage = _FailingSourceStorage(
      initialSources: <Map<String, dynamic>>[
        _searchSourceMap(
          name: '源A',
          url: 'https://a.test',
          searchPath: '/search-a',
        ),
      ],
    );
    final controller = ReaderBookSourceController(
      storage: storage,
      service: ReaderBookSourceService(
        httpClient: ReaderBookSourceHttpClient(
          client: MockClient((_) async => http.Response('not found', 404)),
        ),
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.sources, hasLength(1));

    storage.failSave = true;
    await expectLater(
      controller.importFromJsonText(
        jsonEncode(<Object?>[
          _searchSourceMap(
            name: '源B',
            url: 'https://b.test',
            searchPath: '/search-b',
          ),
        ]),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(controller.sources, hasLength(1));

    await expectLater(
      controller.setSourceEnabled('https://a.test', false),
      throwsA(isA<FileSystemException>()),
    );
    expect(controller.enabledCount, 1);

    await expectLater(
      controller.removeSource('https://a.test'),
      throwsA(isA<FileSystemException>()),
    );
    expect(controller.sources, hasLength(1));
  });

  test('controller imports a source JSON file', () async {
    final directory = await Directory.systemTemp.createTemp(
      'cheatreader-book-source-import-',
    );
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final file = File('${directory.path}/sources.json');
    await file.writeAsString(
      jsonEncode(<Object?>[
        _searchSourceMap(
          name: '文件源',
          url: 'https://file.test',
          searchPath: '/search-file',
        ),
      ]),
    );
    final controller = ReaderBookSourceController(
      storage: MemoryReaderBookSourceStorage(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final result = await controller.importFromFile(file.path);

    expect(result.addedCount, 1);
    expect(controller.sources.single.name, '文件源');
  });
}
