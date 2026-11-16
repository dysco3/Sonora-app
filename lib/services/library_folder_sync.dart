part of 'library.dart';

extension LibraryFolderSync on Library {
  void startFolderSync() {
    if (!Platform.isAndroid || _folderController != null) return;
    _folderController = FolderSyncController(syncFolders)..start();
  }

  Future<FolderSyncReport> syncFolders() => _folderSyncWork ??=
      _synchronizeFolders().whenComplete(() => _folderSyncWork = null);

  Future<FolderSyncReport> _synchronizeFolders() async {
    final report = FolderSyncReport();
    if (_backupActive ||
        importing ||
        _activeTagWrites > 0 ||
        _tagRepair != null ||
        _artworkRepair != null) {
      report.deferred = true;
      return report;
    }
    final snapshot = await scanFolders();
    if (snapshot.roots.isEmpty) return report;
    final entries = <String, FolderEntry>{};
    final memberships = <String, Set<String>>{};
    for (final entry in snapshot.entries) {
      entries[entry.key] = entry;
      (memberships[entry.key] ??= {}).add(entry.root);
    }
    final previousByKey = <String, Track>{
      for (final track in tracks)
        if (isDocumentSource(track.file)) _documentKey(track.file): track,
    };
    final updates = <String, Track>{};
    final stamps = Map<String, dynamic>.of(_folderStamps);
    final createdArt = <String>[];
    for (final MapEntry(key: key, value: entry) in entries.entries) {
      final previous = previousByKey[key];
      final oldStamp = stamps[key] as Map?;
      final roots = <String>{
        ...?memberships[key],
        ...?(oldStamp?['roots'] as List?)?.cast<String>(),
      };
      final currentStamp = {
        'fingerprint': entry.fingerprint,
        'roots': roots.toList()..sort(),
      };
      if (previous != null &&
          !_retrySelectedTags(previous) &&
          entry.modified != null &&
          entry.modified! > 0 &&
          oldStamp?['fingerprint'] == entry.fingerprint) {
        stamps[key] = currentStamp;
        continue;
      }
      final id =
          previous?.id ??
          sha256.convert(utf8.encode('document:$key')).toString();
      // Separate artwork names prevent an in-flight refresh replacing the
      // image still displayed by the existing track before the transaction.
      final cacheId = '$id-sync-${DateTime.now().microsecondsSinceEpoch}';
      try {
        final read = Track.fromJson(
          await _readSelectedTrack({
            'root': root,
            'file': entry.uri,
            'id': cacheId,
            'name': entry.name,
          }),
        );
        if (read.art != null) createdArt.add(read.art!);
        if (read.tagReadError != null && previous != null) {
          report.failures.add('${entry.name}: ${read.tagReadError}');
          continue;
        }
        updates[key] = Track.fromJson({
          ...read.toJson(),
          'id': id,
          'added': previous?.added ?? read.added,
          'sourceModified': entry.modified ?? 0,
        });
        if (read.tagReadError == null) stamps[key] = currentStamp;
      } catch (error) {
        report.failures.add('${entry.name}: $error');
      }
      // Let playback controls and rendering run between metadata jobs.
      await Future<void>.delayed(Duration.zero);
    }

    final removed = <String>{};
    for (final MapEntry(key: key, value: track) in previousByKey.entries) {
      if (entries.containsKey(key)) continue;
      final state = stamps[key] as Map?;
      final roots = <String>{
        ...?(state?['roots'] as List?)?.cast<String>(),
        if (_treeForSource(track.file) case final String root) root,
      };
      if (roots.isNotEmpty &&
          roots.every(
            (r) => snapshot.roots.entries.any(
              (scanned) => scanned.value && _sameTree(scanned.key, r),
            ),
          )) {
        removed.add(track.id);
        stamps.remove(key);
      }
    }

    final beforeTracks = List<Track>.of(tracks);
    final beforeStamps = Map<String, dynamic>.of(_folderStamps);
    final beforePlaylists = {
      for (final list in playlists) list: List<String>.of(list.tracks),
    };
    final published = <Track>[];
    // Apply to the current list rather than a pre-scan copy so lazy album
    // metadata completed during the scan is not overwritten by older data.
    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      if (!isDocumentSource(track.file)) continue;
      final key = _documentKey(track.file);
      final updated = updates.remove(key);
      if (updated != null && previousByKey[key] == track) {
        tracks[i] = updated;
        published.add(updated);
        report.updated++;
      } else if (updated != null) {
        stamps.remove(key); // Retry if a tag edit/repair changed this entry.
      }
    }
    for (final entry in updates.entries) {
      if (previousByKey.containsKey(entry.key)) continue;
      tracks.add(entry.value);
      report.added++;
    }
    tracks.removeWhere((t) => removed.contains(t.id));
    report.removed = removed.length;
    for (final list in playlists) {
      list.tracks.removeWhere(removed.contains);
    }
    _folderStamps
      ..clear()
      ..addAll(stamps);
    final changed = report.added + report.updated + report.removed > 0;
    try {
      if (changed || jsonEncode(beforeStamps) != jsonEncode(stamps)) {
        await save();
      }
    } catch (_) {
      tracks
        ..clear()
        ..addAll(beforeTracks);
      _folderStamps
        ..clear()
        ..addAll(beforeStamps);
      for (final entry in beforePlaylists.entries) {
        entry.key.tracks
          ..clear()
          ..addAll(entry.value);
      }
      await _removeSyncArtwork(createdArt);
      rethrow;
    }
    final usedArt = tracks.map((t) => t.art).whereType<String>().toSet();
    final publishedIds = published.map((t) => t.id).toSet();
    await _removeSyncArtwork([
      ...createdArt.where((art) => !usedArt.contains(art)),
      for (final track in beforeTracks)
        if ((removed.contains(track.id) || publishedIds.contains(track.id)) &&
            track.art != null &&
            !usedArt.contains(track.art))
          track.art!,
    ]);
    for (final track in published) {
      onTrackUpdated?.call(track);
    }
    if (changed) _notifyFolderSync();
    return report;
  }

  Future<void> _removeSyncArtwork(Iterable<String> paths) async {
    for (final path in paths.toSet()) {
      // Sync owns artwork cache files only. It never deletes original audio.
      if (!path.startsWith('art/') || path.contains('..')) continue;
      try {
        final file = File(p.join(root, path));
        if (await file.exists()) await file.delete();
      } catch (_) {
        /* A stale cached image can be removed on a later pass. */
      }
    }
  }
}

bool _sameTree(String first, String second) {
  final a = Uri.tryParse(first), b = Uri.tryParse(second);
  if (a == null ||
      b == null ||
      a.scheme != 'content' ||
      b.scheme != 'content') {
    return false;
  }
  final ap = a.pathSegments, bp = b.pathSegments;
  return a.authority == b.authority &&
      ap.length >= 2 &&
      bp.length >= 2 &&
      ap[0] == 'tree' &&
      bp[0] == 'tree' &&
      ap[1] == bp[1];
}

String? _treeForSource(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null || uri.scheme != 'content') return null;
  final segments = uri.pathSegments;
  if (segments.length < 4 ||
      segments[0] != 'tree' ||
      segments[2] != 'document') {
    return null;
  }
  return uri
      .replace(pathSegments: segments.take(2), query: null, fragment: null)
      .toString();
}
