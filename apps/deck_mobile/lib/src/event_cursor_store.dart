import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

typedef EventCursorDirectoryProvider = Future<Directory> Function();

class EventCursorStore {
  EventCursorStore({EventCursorDirectoryProvider? directoryProvider})
    : directoryProvider =
          directoryProvider ??
          (() async {
            final support = await getApplicationSupportDirectory();
            return Directory('${support.path}/deck-mobile');
          });

  final EventCursorDirectoryProvider directoryProvider;
  final Map<String, int> _cursors = {};
  Directory? _root;
  Completer<void>? _flushCompleter;
  bool _dirty = false;

  Future<void> load() async {
    final root = await _directory();
    final file = File('${root.path}/event-cursors.json');
    if (!await file.exists()) return;
    try {
      final decoded = (jsonDecode(await file.readAsString()) as Map)
          .cast<String, Object?>();
      _cursors
        ..clear()
        ..addAll(
          decoded.map(
            (key, value) => MapEntry(key, (value as num?)?.toInt() ?? 0),
          )..removeWhere((_, sequence) => sequence <= 0),
        );
    } catch (_) {
      _cursors.clear();
    }
  }

  int get(String computerId, String projectId) =>
      _cursors[_key(computerId, projectId)] ?? 0;

  Future<void> set(String computerId, String projectId, int sequence) {
    if (sequence <= get(computerId, projectId) && !_dirty) {
      return _flushCompleter?.future ?? Future<void>.value();
    }
    if (sequence > get(computerId, projectId)) {
      _cursors[_key(computerId, projectId)] = sequence;
    }
    _dirty = true;
    return _flush();
  }

  Future<void> removeComputer(String computerId) {
    final prefix = '$computerId:';
    _cursors.removeWhere((key, _) => key.startsWith(prefix));
    _dirty = true;
    return _flush();
  }

  Future<void> _flush() {
    final active = _flushCompleter;
    if (active != null) return active.future;
    final completer = Completer<void>();
    _flushCompleter = completer;
    unawaited(_drainWrites(completer));
    return completer.future;
  }

  Future<void> _drainWrites(Completer<void> completer) async {
    try {
      while (_dirty) {
        _dirty = false;
        await _persist();
      }
      completer.complete();
    } catch (error, stackTrace) {
      _dirty = true;
      completer.completeError(error, stackTrace);
    } finally {
      if (identical(_flushCompleter, completer)) _flushCompleter = null;
    }
  }

  Future<Directory> _directory() async {
    final cached = _root;
    if (cached != null) return cached;
    final root = await directoryProvider();
    await root.create(recursive: true);
    _root = root;
    return root;
  }

  Future<void> _persist() async {
    final root = await _directory();
    final file = File('${root.path}/event-cursors.json');
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(_cursors), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  String _key(String computerId, String projectId) => '$computerId:$projectId';
}
