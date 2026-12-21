import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'reader_book_source.dart';
import 'reader_book_source_http.dart';
import 'reader_book_source_service.dart';
import 'reader_book_source_storage.dart';

class BookSourceImportResult {
  const BookSourceImportResult({
    required this.addedCount,
    required this.updatedCount,
    required this.issues,
    required this.totalEntries,
  });

  final int addedCount;
  final int updatedCount;
  final List<BookSourceImportIssue> issues;
  final int totalEntries;

  int get rejectedCount => issues.length;

  bool get hasChanges => addedCount > 0 || updatedCount > 0;
}

/// Owns the imported book source list and exposes search/fetch operations to
/// the UI.
class ReaderBookSourceController extends ChangeNotifier {
  ReaderBookSourceController({
    required ReaderBookSourceStorage storage,
    ReaderBookSourceService? service,
  }) : _storage = storage,
       _service = service ?? ReaderBookSourceService(),
       _ownsService = service == null;

  final ReaderBookSourceStorage _storage;
  final ReaderBookSourceService _service;
  final bool _ownsService;

  List<ReaderBookSource> _sources = const <ReaderBookSource>[];
  bool _initialized = false;
  String? _lastError;
  Future<void> _mutationQueue = Future<void>.value();

  List<ReaderBookSource> get sources =>
      List<ReaderBookSource>.unmodifiable(_sources);
  List<ReaderBookSource> get enabledSources =>
      _sources.where((source) => source.enabled).toList(growable: false);
  int get enabledCount => _sources.where((source) => source.enabled).length;
  bool get initialized => _initialized;
  String? get lastError => _lastError;

  Future<void> initialize() async {
    try {
      final loaded = await _storage.load();
      _sources = _dedupe(loaded);
      _lastError = null;
    } catch (error) {
      _sources = const <ReaderBookSource>[];
      _lastError = '读取书源失败：${describeBookSourceError(error)}';
    }
    _initialized = true;
    notifyListeners();
  }

  Future<BookSourceImportResult> importFromJsonText(String jsonText) async {
    final parsed = ReaderBookSourceImporter.parse(jsonText);
    return _queued(() async {
      if (parsed.sources.isEmpty) {
        return BookSourceImportResult(
          addedCount: 0,
          updatedCount: 0,
          issues: parsed.issues,
          totalEntries: parsed.totalEntries,
        );
      }

      final next = List<ReaderBookSource>.from(_sources);
      final indexByUrl = <String, int>{
        for (var index = 0; index < next.length; index += 1)
          next[index].url: index,
      };
      var added = 0;
      var updated = 0;
      for (final source in parsed.sources) {
        final existingIndex = indexByUrl[source.url];
        if (existingIndex != null) {
          next[existingIndex] = source;
          updated += 1;
        } else {
          indexByUrl[source.url] = next.length;
          next.add(source);
          added += 1;
        }
      }

      await _storage.save(next);
      _sources = List<ReaderBookSource>.unmodifiable(next);
      _lastError = null;
      notifyListeners();
      return BookSourceImportResult(
        addedCount: added,
        updatedCount: updated,
        issues: parsed.issues,
        totalEntries: parsed.totalEntries,
      );
    });
  }

  Future<BookSourceImportResult> importFromFile(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final text = decodeBookSourceText(bytes);
    return importFromJsonText(text);
  }

  Future<BookSourceImportResult> importFromUrl(String url) async {
    final text = await _service.fetchImportJsonText(url);
    return importFromJsonText(text);
  }

  Future<void> setSourceEnabled(String url, bool enabled) {
    return _queued(() async {
      final index = _sources.indexWhere((source) => source.url == url);
      if (index < 0) {
        return;
      }
      if (_sources[index].enabled == enabled) {
        return;
      }
      final next = List<ReaderBookSource>.from(_sources);
      next[index] = next[index].copyWith(enabled: enabled);
      await _storage.save(next);
      _sources = List<ReaderBookSource>.unmodifiable(next);
      _lastError = null;
      notifyListeners();
    });
  }

  Future<void> setAllEnabled(bool enabled) {
    return _queued(() async {
      final next = <ReaderBookSource>[
        for (final source in _sources)
          source.enabled == enabled
              ? source
              : source.copyWith(enabled: enabled),
      ];
      await _storage.save(next);
      _sources = List<ReaderBookSource>.unmodifiable(next);
      _lastError = null;
      notifyListeners();
    });
  }

  Future<void> removeSource(String url) {
    return _queued(() async {
      final next = _sources
          .where((source) => source.url != url)
          .toList(growable: false);
      if (next.length == _sources.length) {
        return;
      }
      await _storage.save(next);
      _sources = List<ReaderBookSource>.unmodifiable(next);
      _lastError = null;
      notifyListeners();
    });
  }

  Future<ReaderBookSearchReport> search(
    String keyword, {
    void Function(
      int completed,
      int total,
      List<ReaderBookSearchOutcome?> outcomes,
    )?
    onProgress,
  }) {
    return _service.searchAll(enabledSources, keyword, onProgress: onProgress);
  }

  Future<ReaderBookSearchReport> searchSources(
    List<ReaderBookSource> sources,
    String keyword, {
    void Function(
      int completed,
      int total,
      List<ReaderBookSearchOutcome?> outcomes,
    )?
    onProgress,
  }) {
    return _service.searchAll(sources, keyword, onProgress: onProgress);
  }

  Future<ReaderOnlineBook> loadBook(
    ReaderBookSource source,
    ReaderBookSearchResult result,
  ) {
    return _service.loadBook(source, result);
  }

  Future<ReaderOnlineChapter> loadChapter(
    ReaderBookSource source,
    ReaderOnlineBook book,
    ReaderOnlineChapterRef chapter,
  ) {
    return _service.loadChapter(source, book, chapter);
  }

  Future<ReaderOnlineBookDownload> downloadBook(
    ReaderBookSource source,
    ReaderOnlineBook book, {
    void Function(int completed, int total)? onProgress,
    bool Function()? isCancelled,
  }) {
    return _service.downloadBook(
      source,
      book,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  ReaderBookSource? sourceByUrl(String url) {
    for (final source in _sources) {
      if (source.url == url) {
        return source;
      }
    }
    return null;
  }

  Future<T> _queued<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    final previous = _mutationQueue;
    _mutationQueue = previous.then((_) async {
      try {
        final result = await operation();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  List<ReaderBookSource> _dedupe(List<ReaderBookSource> sources) {
    final byUrl = <String, ReaderBookSource>{};
    for (final source in sources) {
      if (source.url.isNotEmpty) {
        byUrl[source.url] = source;
      }
    }
    return List<ReaderBookSource>.unmodifiable(byUrl.values);
  }

  @override
  void dispose() {
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }
}
