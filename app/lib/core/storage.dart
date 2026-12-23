import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'error_log.dart';

/// All mutations run on the app isolate. A library transaction can call
/// another store without queueing behind itself. Failed jobs release the
/// queue, and callbacks outliving their job cannot bypass the next one.
abstract final class StoreLock {
  static Future<void> _tail = Future.value();
  static Object? _owner;

  static Future<T> run<T>(Future<T> Function() task) {
    if (_owner != null && identical(Zone.current[StoreLock], _owner)) {
      return task();
    }
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous.then((_) async {
      final owner = _owner = Object();
      try {
        return await runZoned(task, zoneValues: {StoreLock: owner});
      } finally {
        _owner = null;
        done.complete();
      }
    });
  }
}

int _sequence = 0;

String uniqueSuffix() =>
    '${DateTime.now().microsecondsSinceEpoch}_${_sequence++}';

String localName(String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains('/') ||
      name.contains('\\') ||
      name.contains('\x00')) {
    throw const FormatException('Expected a local filename');
  }
  return name;
}

Future<void> atomicWrite(File target, String contents) async {
  await target.parent.create(recursive: true);
  final temp = File('${target.path}.${uniqueSuffix()}.tmp');
  try {
    await temp.writeAsString(contents, flush: true);
    await temp.rename(target.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

/// Keep the last committed contents, rather than restoring an older index
/// that refers to files already deleted. An unavailable backup must never
/// turn a successful primary write into an apparent failure.
Future<void> writeIndex(File file, Object data) async {
  final contents = jsonEncode(data);
  final backup = File('${file.path}.bak');
  await atomicWrite(file, contents);
  try {
    await atomicWrite(backup, contents);
  } on FileSystemException catch (e) {
    if (await backup.exists()) await backup.delete().ignoreError();
    await ErrorLog.record('index backup', e.runtimeType);
  }
}

extension on Future<FileSystemEntity> {
  Future<void> ignoreError() async {
    try {
      await this;
    } on FileSystemException {
      // Best effort.
    }
  }
}

/// Decode each record eagerly, including list members. Preserve the raw
/// index before repairing any part of it. Never quarantine an I/O failure.
Future<T> readIndex<T>(
  File file, {
  required T empty,
  required T Function(Object? data, void Function() damaged) decode,
  required Object Function(T value) encode,
  required Iterable<String> Function(T value) identifiers,
  required Future<T> Function() recover,
}) async {
  final backup = File('${file.path}.bak');
  final bad = File('${file.path}.bad');
  final present = await file.exists();
  if (!present && !await backup.exists() && !await bad.exists()) return empty;
  T? partial;
  for (final source in [file, backup]) {
    if (!await source.exists()) continue;
    final bytes = await source.readAsBytes();
    T? result;
    var damaged = false;
    try {
      result = decode(jsonDecode(utf8.decode(bytes)), () => damaged = true);
    } on Object {
      damaged = true;
    }
    if (damaged) {
      final keep = await bad.exists()
          ? File('${bad.path}.${uniqueSuffix()}')
          : bad;
      await source.rename(keep.path);
      await ErrorLog.record(
        'index recovery',
        'Damaged ${source.uri.pathSegments.last}',
      );
    }
    if (result == null) continue;
    if (damaged && source == file) {
      partial = result;
      continue;
    }
    if (partial != null &&
        (damaged ||
            !identifiers(result).toSet().containsAll(identifiers(partial)))) {
      break;
    }
    if (source == backup) await writeIndex(file, encode(result));
    return result;
  }
  if (partial != null) {
    await writeIndex(file, encode(partial));
    return partial;
  }
  return recover();
}
