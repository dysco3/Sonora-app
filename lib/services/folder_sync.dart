import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'source_reader.dart';

const folderChanges = EventChannel('dev.sonora.folder_changes');

class FolderEntry {
  const FolderEntry({
    required this.root,
    required this.uri,
    required this.key,
    required this.name,
    this.size,
    this.modified,
  });
  final String root, uri, key, name;
  final int? size, modified;
  String get fingerprint => '$modified:$size:$name';
  factory FolderEntry.fromMap(Map<dynamic, dynamic> data) => FolderEntry(
    root: data['root'] as String,
    uri: data['uri'] as String,
    key: data['documentKey'] as String,
    name: data['name'] as String,
    size: (data['size'] as num?)?.toInt(),
    modified: (data['modified'] as num?)?.toInt(),
  );
}

class FolderSnapshot {
  const FolderSnapshot(this.roots, this.entries);

  /// Only a complete, successful folder listing can confirm a deletion.
  final Map<String, bool> roots;
  final List<FolderEntry> entries;
}

Future<FolderSnapshot> scanAndroidFolders() async {
  if (!Platform.isAndroid) return const FolderSnapshot({}, []);
  final response = await documentChannel.invokeMapMethod<dynamic, dynamic>(
    'scanGrantedFolders',
  );
  if (response == null) throw StateError('폴더 목록을 받지 못했습니다.');
  final roots = <String, bool>{
    for (final root in response['roots'] as List)
      root['uri'] as String: root['complete'] == true,
  };
  final count = response['count'] as int;
  final entries = <FolderEntry>[];
  for (var offset = 0; offset < count; offset += 100) {
    final page = await documentChannel.invokeListMethod<dynamic>(
      'listSyncPage',
      {'offset': offset, 'limit': 100},
    );
    if (page == null || page.isEmpty) throw StateError('폴더 목록이 중단됐습니다.');
    entries.addAll(page.map((e) => FolderEntry.fromMap(e as Map)));
  }
  if (entries.length != count) throw StateError('폴더 목록이 불완전합니다.');
  return FolderSnapshot(roots, entries);
}

class FolderSyncReport {
  int added = 0, updated = 0, removed = 0;
  bool deferred = false;
  final List<String> failures = [];
}

/// Musicolet's observer coalesces changes for five seconds. A single worker
/// processes the result; changes arriving during a scan trigger one later pass.
class FolderSyncController {
  FolderSyncController(
    this.synchronize, {
    this.delay = const Duration(seconds: 5),
  });
  final Future<FolderSyncReport> Function() synchronize;
  final Duration delay;
  StreamSubscription<dynamic>? _events;
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  bool _running = false, _dirty = false, _disposed = false;

  void start() {
    _events = folderChanges.receiveBroadcastStream().listen(
      (_) => changed(),
      onError: (Object error) => debugPrint('Folder observer: $error'),
    );
    _lifecycle = AppLifecycleListener(onResume: changed);
    changed();
  }

  void changed() {
    if (_disposed) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(delay, _run);
  }

  Future<void> _run() async {
    if (_disposed || _running || !_dirty) return;
    _running = true;
    _dirty = false;
    try {
      final report = await synchronize();
      if (report.deferred) _dirty = true;
      for (final failure in report.failures) {
        debugPrint('Folder sync: $failure');
      }
    } catch (error) {
      debugPrint('Folder sync failed: $error');
    } finally {
      _running = false;
      if (_dirty && !_disposed) {
        _timer?.cancel();
        _timer = Timer(delay, _run);
      }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _events?.cancel();
    _lifecycle?.dispose();
  }
}
