import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'reader_book_source.dart';

abstract class ReaderBookSourceStorage {
  Future<List<ReaderBookSource>> load();

  Future<void> save(List<ReaderBookSource> sources);
}

/// Stores imported sources as `book_sources.json` in the app data directory.
///
/// Writes use a process-wide queue plus a file lock and atomic rename so a
/// crash or two app instances cannot leave a half-written source file.
class FileReaderBookSourceStorage implements ReaderBookSourceStorage {
  FileReaderBookSourceStorage(this.resolveDirectory);

  final Future<Directory> Function() resolveDirectory;
  static final Map<String, Future<void>> _queues = <String, Future<void>>{};

  @override
  Future<List<ReaderBookSource>> load() {
    return _transact((file) async {
      if (!await file.exists()) {
        return const <ReaderBookSource>[];
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) {
        throw const FormatException('book_sources.json 格式无效');
      }
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ReaderBookSource.fromJson)
          .toList(growable: false);
    });
  }

  @override
  Future<void> save(List<ReaderBookSource> sources) {
    return _transact((file) async {
      final payload = jsonEncode(
        sources.map((source) => source.toJson()).toList(growable: false),
      );
      final temporary = File('${file.path}.$pid.tmp');
      try {
        await temporary.writeAsString(payload, flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) {
          await temporary.delete();
        }
      }
    });
  }

  Future<T> _transact<T>(Future<T> Function(File file) action) async {
    final directory = await resolveDirectory();
    await directory.create(recursive: true);
    final file = File(path.join(directory.path, 'book_sources.json'));
    final previous = _queues[file.absolute.path] ?? Future<void>.value();
    final operation = previous.then((_) async {
      final lock = await File('${file.path}.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        return await action(file);
      } finally {
        await lock.close();
      }
    });
    final settled = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _queues[file.absolute.path] = settled;
    try {
      return await operation;
    } finally {
      if (identical(_queues[file.absolute.path], settled)) {
        _queues.remove(file.absolute.path);
      }
    }
  }
}

class MemoryReaderBookSourceStorage implements ReaderBookSourceStorage {
  MemoryReaderBookSourceStorage({List<Map<String, dynamic>>? initialSources})
    : _sources = (initialSources ?? const <Map<String, dynamic>>[])
          .map(ReaderBookSource.fromJson)
          .toList();

  List<ReaderBookSource> _sources;

  @override
  Future<List<ReaderBookSource>> load() async {
    return List<ReaderBookSource>.unmodifiable(_sources);
  }

  @override
  Future<void> save(List<ReaderBookSource> sources) async {
    _sources = List<ReaderBookSource>.from(sources);
  }
}
