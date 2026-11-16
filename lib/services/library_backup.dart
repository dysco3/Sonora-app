part of 'library.dart';

class BackupRestoreReport {
  int playlistsAdded = 0, playlistsMerged = 0;
  String? settingsError;
}

extension LibraryBackup on Library {
  Future<T> _withBackupLock<T>(Future<T> Function() action) async {
    if (_backupActive || importing) {
      throw StateError('진행 중인 보관함 작업이 끝난 뒤 다시 시도해 주세요.');
    }
    _backupActive = true;
    try {
      await (_loadWork ?? load());
      await _folderSyncWork;
      await _pending;
      await settings.flushPendingWrites();
      return await action();
    } finally {
      _backupActive = false;
      _folderController?.changed();
    }
  }

  Future<BackupData> captureBackup() => _withBackupLock(() async {
    final data = {
      'schema': 1,
      'scope': 'playlists-settings',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'playlists': playlists.map((p) => p.toJson()).toList(),
      'settings': settings.backupValues,
    };
    // Only playlist IDs/order and settings are copied, never the library.
    return BackupData.fromJson(jsonDecode(jsonEncode(data)));
  });

  Future<BackupRestoreReport> restoreBackup(BackupData backup) =>
      _withBackupLock(() async {
        final valid = BackupData.fromJson(backup.toJson());
        final report = BackupRestoreReport();
        final beforeLists = List<Playlist>.of(playlists);
        final beforeMembers = {
          for (final list in playlists) list: List<String>.of(list.tracks),
        };
        final listsById = {for (final list in playlists) list.id: list};
        for (final list in valid.playlists) {
          // Keep IDs even while their original music is unavailable.
          final ids = list.tracks.toSet().toList();
          final existing = listsById[list.id];
          if (existing == null) {
            final added = Playlist(id: list.id, name: list.name, tracks: ids);
            playlists.add(added);
            listsById[list.id] = added;
            report.playlistsAdded++;
          } else {
            final known = existing.tracks.toSet();
            final additions = ids.where(known.add).toList();
            existing.tracks.addAll(additions);
            if (additions.isNotEmpty) report.playlistsMerged++;
          }
        }
        try {
          await save();
        } catch (_) {
          playlists
            ..clear()
            ..addAll(beforeLists);
          for (final entry in beforeMembers.entries) {
            entry.key.tracks
              ..clear()
              ..addAll(entry.value);
          }
          rethrow;
        }
        try {
          await settings.restoreBackupValues(valid.settings);
        } catch (error) {
          report.settingsError = '$error';
        }
        _notifyFolderSync();
        return report;
      });
}
