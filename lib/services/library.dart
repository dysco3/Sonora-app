import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'descriptor_file.dart';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../model/track.dart';
import 'audio_tags.dart';
import '../model/editable_track_tags.dart';
import 'app_settings.dart';
import 'android_folder_picker.dart';
import 'probe.dart';
import 'bitrate.dart';
import 'album_tags.dart';
import 'source_reader.dart';
import 'tag_editor_service.dart';
import 'folder_sync.dart';
import 'encrypted_backup.dart';

part 'library_folder_sync.dart';
part 'library_backup.dart';

(List<Track>, List<Playlist>, Map<String, String>, Map<String, dynamic>)
_decodeLibrary(String source) {
  final json = jsonDecode(source) as Map<String, dynamic>;
  if (json['version'] != 1) throw const FormatException('지원되지 않는 보관함 버전');
  return (
    (json['tracks'] as List).map((t) => Track.fromJson(t)).toList(),
    (json['playlists'] as List).map((t) => Playlist.fromJson(t)).toList(),
    Map<String, String>.from(json['musicoletIds'] as Map? ?? {}),
    Map<String, dynamic>.from(json['folderSync'] as Map? ?? {}),
  );
}

class ImportReport {
  int added = 0, duplicates = 0;
  final List<String> failures = [];
  final List<String> tagFailures = [];
  String get summary {
    final tags = tagFailures.isEmpty
        ? ''
        : ' · 태그 읽기 실패 ${tagFailures.length}곡';
    if (failures.isEmpty) {
      if (tagFailures.isEmpty) return '$added곡 추가 · 중복 $duplicates곡';
      return '$added곡 추가 · 중복 $duplicates곡$tags\n${tagFailures.take(3).join('\n')}';
    }
    final shown = failures.take(3).join('\n');
    final remaining = failures.length - 3;
    return '$added곡 추가 · 중복 $duplicates곡 · 실패 ${failures.length}곡$tags\n'
        '$shown${remaining > 0 ? '\n… 외 $remaining건' : ''}';
  }
}

bool _retrySelectedTags(Track track) =>
    track.tagReadVersion < 1 ||
    track.tagReadError != null ||
    (track.artist == '알 수 없는 아티스트' && track.album == '알 수 없는 앨범');

class Library extends ChangeNotifier {
  Library(
    this.root, {
    this.pickFiles = chooseFiles,
    this.pickFolder = chooseAndroidFolder,
    this.resolvePaths = _resolveDocumentPaths,
    this.scanFolders = scanAndroidFolders,
  });
  final Future<List<PlatformFile>> Function() pickFiles;
  final Future<List<PlatformFile>> Function() pickFolder;
  final Future<Map<String, String>> Function(List<String>) resolvePaths;
  final Future<FolderSnapshot> Function() scanFolders;
  final Map<String, dynamic> _folderStamps = {};
  Future<FolderSyncReport>? _folderSyncWork;
  FolderSyncController? _folderController;
  int _activeTagWrites = 0;
  bool _backupActive = false;
  Future<void>? _loadWork;

  void _requireBackupIdle() {
    if (_backupActive) throw StateError('백업 작업이 끝난 뒤 다시 시도해 주세요.');
  }

  static Future<List<PlatformFile>> chooseFiles() => Platform.isAndroid
      ? chooseAndroidFiles()
      : FilePicker.pickFiles(type: FileType.any);
  final String root;
  late final AppSettings settings = AppSettings(root);
  final List<Track> tracks = [];
  final List<Playlist> playlists = [];
  final Map<String, String> _legacyNativeIds = {};
  bool importing = false;
  String progress = '';
  String? recoveryMessage;
  void _notifyFolderSync() => notifyListeners();
  @override
  void dispose() {
    _folderController?.dispose();
    super.dispose();
  }

  void Function(Track)? onTrackUpdated;
  static const extensions = {
    'flac',
    'wav',
    'wave',
    'm4a',
    'mp4',
    'alac',
    'aac',
    'mp3',
    'eac3',
    'ec3',
    'ac3',
  };
  Future<void> load() => _loadWork = _loadLibrary();

  Future<void> _loadLibrary() async {
    await Future.wait([
      settings.load(),
      Directory(p.join(root, 'audio')).create(recursive: true),
      Directory(p.join(root, 'art')).create(recursive: true),
    ]);
    final file = File(p.join(root, 'library.json'));
    if (!await file.exists()) {
      return;
    }
    try {
      await _decode(await file.readAsString());
    } catch (e) {
      final backup = File('${file.path}.bak');
      if (await backup.exists()) {
        try {
          await _decode(await backup.readAsString());
          recoveryMessage = '이전 보관함 백업을 복구했습니다.';
        } catch (_) {
          rethrow;
        }
      } else {
        rethrow;
      }
    }
    notifyListeners();
  }

  Future<void> _decode(String source) async {
    final data = source.length > 128 * 1024
        ? await compute(_decodeLibrary, source)
        : _decodeLibrary(source);
    tracks
      ..clear()
      ..addAll(data.$1);
    playlists
      ..clear()
      ..addAll(data.$2);
    _legacyNativeIds
      ..clear()
      ..addAll(data.$3);
    _folderStamps
      ..clear()
      ..addAll(data.$4);
  }

  Future<void> _pending = Future.value();
  Future<void> save() {
    final source = jsonEncode({
      'version': 1,
      'tracks': tracks.map((t) => t.toJson()).toList(),
      'playlists': playlists.map((t) => t.toJson()).toList(),
      'musicoletIds': _legacyNativeIds,
      'folderSync': _folderStamps,
    });
    final next = _pending.then((_) async {
      final file = File(p.join(root, 'library.json'));
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(source, flush: true);
      if (await file.exists()) await file.copy('${file.path}.bak');
      await temp.rename(file.path);
    });
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void>? _tagRepair;

  Future<void> repairTagMetadata({void Function(Track)? onRepaired}) =>
      _tagRepair ??= _repairTagMetadata(onRepaired)
          .whenComplete(() => _tagRepair = null);

  Future<void> _repairTagMetadata(void Function(Track)? onRepaired) async {
    if (!usesDocumentTags) return;
    final pending = tracks.where((t) => t.tagReadVersion < 1).toList();
    var unsaved = 0;
    try {
      for (final track in pending) {
        try {
          final tags = await readAudioTags(track.path(root), lyrics: false);
          final index = tracks.indexWhere((item) => item.id == track.id);
          if (index < 0 || tracks[index].tagReadVersion >= 1) continue;
          final current = tracks[index];
          final details = audioAlbumDetails(tags);
          String text(String key, String fallback) {
            final value = (tags[key] as String?)?.trim();
            return value == null || value.isEmpty ? fallback : value;
          }

          final art = await compute(_cacheDocumentArtwork, {
            'tags': tags,
            'root': root,
            'id': current.id,
          });
          // A tag edit/delete can finish while artwork is being cached.
          if (index >= tracks.length || tracks[index] != current) continue;
          final date = details['releaseDate'];
          tracks[index] = Track.fromJson({
            ...current.toJson(),
            'title': text('title', current.title),
            'artist': text('artist', current.artist),
            'album': text('album', current.album),
            'genre': text('genre', current.genre),
            'albumArtist': details['albumArtist'],
            'releaseDate': date,
            'year': date == null ? null : int.tryParse(date.split('-').first),
            'copyright': details['copyright'],
            'number':
                int.tryParse(text('trackNumber', '0').split('/').first) ?? 0,
            'discNumber': int.tryParse(details['discNumber'] ?? '') ?? 0,
            'discTotal': int.tryParse(details['discTotal'] ?? '') ?? 0,
            'durationMs':
                (tags['durationMs'] as num?)?.toInt() ?? current.durationMs,
            'art': art ?? current.art,
            'artworkReadVersion': tags['artworkReadError'] == null ? 1 : 0,
            'yearRead': true,
            'albumDetailsRead': true,
            'discTagsRead': true,
            'tagReadVersion': 1,
            'tagReadError': null,
          });
          onRepaired?.call(tracks[index]);
          unsaved++;
          if (unsaved >= 25) {
            await save();
            unsaved = 0;
          }
          notifyListeners();
        } catch (error) {
          debugPrint('Audio tag repair failed: $error');
          // Preserve cached information and retry on the next app start.
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      if (unsaved > 0) await save();
    }
  }

  Future<void>? _artworkRepair;

  Future<void> repairArtwork() =>
      _artworkRepair ??= _repairArtwork().whenComplete(() {
        _artworkRepair = null;
      });

  Future<void> _repairArtwork() async {
    final pending = <Track>[];
    for (final track in List<Track>.of(tracks)) {
      if (track.art == null
          ? track.artworkReadVersion < 1
          : !await File(track.artPath(root)!).exists()) {
        pending.add(track);
      }
    }
    var changed = false;
    var unsaved = 0;
    for (final track in pending) {
      try {
        final art = usesDocumentTags
            ? await compute(_cacheDocumentArtwork, {
                'tags': await _readDocumentArtwork(track.path(root)),
                'root': root,
                'id': track.id,
              })
            : await withReadableAudio(
                track.path(root),
                (path) => compute(_readArtwork, {
                  'root': root,
                  'readPath': path,
                  'id': track.id,
                }),
              );
        final index = tracks.indexWhere((item) => item.id == track.id);
        if (index < 0) continue;
        final current = tracks[index];
        // Keep any metadata populated while this worker was reading the cover.
        tracks[index] = Track.fromJson({
          ...current.toJson(),
          'art': art,
          'artworkReadVersion': 1,
        });
        changed = true;
        unsaved++;
        if (unsaved >= 25) {
          await save();
          unsaved = 0;
        }
      } catch (_) {
        // A missing/revoked original can be selected again. Do not mark it read
        // or delete its library entry, cached files, or original music.
      }
    }
    if (unsaved > 0) await save();
    if (changed) notifyListeners();
  }

  final Set<String> _readingAlbumDetails = {};

  Future<void> ensureAlbumDetails(Iterable<Track> album) async {
    final pending = album
        .where(
          (t) =>
              (!t.albumDetailsRead || !t.discTagsRead) &&
              !_readingAlbumDetails.contains(t.id),
        )
        .toList();
    if (pending.isEmpty) return;
    _readingAlbumDetails.addAll(pending.map((t) => t.id));
    try {
      final details = <String, Map<String, String?>>{};
      for (final track in pending) {
        try {
          if (usesDocumentTags) {
            details[track.id] = audioAlbumDetails(
              await readAudioTags(
                track.path(root),
                artwork: false,
                lyrics: false,
              ),
            );
          } else {
            details.addAll(
              await withReadableAudio(
                track.path(root),
                (path) => compute(_readAlbumDetails, {track.id: path}),
              ),
            );
          }
        } catch (_) {
          // A moved/deleted document must not prevent opening its album.
        }
      }
      var changed = false;
      for (var i = 0; i < tracks.length; i++) {
        final track = tracks[i], tags = details[tracks[i].id];
        if (tags == null || (track.albumDetailsRead && track.discTagsRead)) {
          continue;
        }
        final date = tags['releaseDate'];
        tracks[i] = Track.fromJson({
          ...track.toJson(),
          'albumArtist': tags['albumArtist'] ?? track.albumArtist,
          'releaseDate': date ?? track.releaseDate,
          'copyright': tags['copyright'] ?? track.copyright,
          'artist': tags['artist'] ?? track.artist,
          'year':
              track.year ??
              (date == null ? null : int.tryParse(date.split('-').first)),
          'yearRead': true,
          'albumDetailsRead': true,
          'discNumber':
              int.tryParse(tags['discNumber'] ?? '') ?? track.discNumber,
          'discTotal': int.tryParse(tags['discTotal'] ?? '') ?? track.discTotal,
          'discTagsRead': true,
        });
        changed = true;
      }
      if (changed) {
        await save();
        notifyListeners();
      }
    } finally {
      _readingAlbumDetails.removeAll(pending.map((t) => t.id));
    }
  }

  /// Register only documents explicitly selected through the system picker.
  /// A selection is additive: other registered songs are never filtered away.
  Future<ImportReport> pickAndImport() => _pickAndImport(pickFiles, '0곡');

  Future<ImportReport> pickFolderAndImport() =>
      _pickAndImport(pickFolder, '0곡', persistBatchSize: 25);

  Future<ImportReport> _pickAndImport(
    Future<List<PlatformFile>> Function() choose,
    String selectionProgress, {
    int persistBatchSize = 1,
  }) async {
    _requireBackupIdle();
    await _folderSyncWork;
    final report = ImportReport();
    if (importing) return report;
    importing = true;
    progress = selectionProgress;
    notifyListeners();
    try {
      final files = await choose();
      final totalSongs = files
          .where(
            (file) => extensions.contains((file.extension ?? '').toLowerCase()),
          )
          .length;
      var currentSong = 0;
      progress = '0/$totalSongs곡';
      notifyListeners();
      final aliases = <String, String>{};
      if (tracks.any((t) => p.isAbsolute(t.file)) ||
          _legacyNativeIds.isNotEmpty) {
        final sources = files
            .whereType<AndroidDocumentFile>()
            .map((f) => f.uri.toString())
            .toList();
        for (var offset = 0; offset < sources.length; offset += 100) {
          try {
            aliases.addAll(
              await resolvePaths(
                sources.sublist(
                  offset,
                  (offset + 100).clamp(0, sources.length),
                ),
              ),
            );
          } catch (_) {
            // Optional migration only. URI registration never requires a path.
          }
        }
      }
      final knownIds = tracks.map((track) => track.id).toSet();
      final pending = <({Track track, File? file, String name})>[];
      Future<bool> persistPending() async {
        if (pending.isEmpty) return true;
        try {
          await save();
          report.added += pending.length;
          pending.clear();
          return true;
        } catch (error) {
          for (final item in pending) {
            tracks.remove(item.track);
            knownIds.remove(item.track.id);
            var failure = '${item.name}: 보관함 저장 실패: $error';
            final art = item.track.art;
            for (final file in [
              if (item.file != null) item.file!,
              if (art != null) File(p.join(root, art)),
            ]) {
              try {
                if (await file.exists()) await file.delete();
              } catch (cleanupError) {
                failure += ' (파일 정리 실패: $cleanupError)';
              }
            }
            report.failures.add(failure);
          }
          pending.clear();
          return false;
        }
      }

      try {
        for (final selected in files) {
          final ext = (selected.extension ?? '').toLowerCase();
          if (!extensions.contains(ext)) {
            report.failures.add('${selected.name}: 지원하지 않는 확장자');
            continue;
          }
          currentSong++;
          progress = '$currentSong/$totalSongs곡';
          notifyListeners();
          if (selected is AndroidDocumentFile) {
            final uri = selected.uri.toString();
            final alias = aliases[uri];
            final previous = tracks
                .where(
                  (t) =>
                      t.file == uri ||
                      (t.file.startsWith('content://') &&
                          _documentKey(t.file) == selected.documentKey) ||
                      (alias != null && t.file == alias),
                )
                .firstOrNull;
            final id =
                previous?.id ??
                (alias == null ? null : _legacyNativeIds[alias]) ??
                sha256
                    .convert(utf8.encode('document:${selected.documentKey}'))
                    .toString();
            if (previous != null || knownIds.contains(id)) {
              if (previous != null &&
                  (previous.file != uri || _retrySelectedTags(previous))) {
                final index = tracks.indexOf(previous);
                var updated = Track.fromJson({
                  ...previous.toJson(),
                  'file': uri,
                  'musicoletManaged': false,
                });
                if (_retrySelectedTags(previous)) {
                  try {
                    final read = Track.fromJson(
                      await _readSelectedTrack({
                        'root': root,
                        'file': uri,
                        'id': id,
                        'name': selected.name,
                      }),
                    );
                    if (read.tagReadError == null) {
                      updated = Track.fromJson({
                        ...previous.toJson(),
                        ...read.toJson(),
                        'added': previous.added,
                      });
                    } else {
                      report.tagFailures.add(
                        '${selected.name}: ${read.tagReadError}',
                      );
                    }
                  } catch (error) {
                    report.tagFailures.add('${selected.name}: $error');
                  }
                }
                tracks[index] = updated;
                try {
                  await save();
                } catch (error) {
                  tracks[index] = previous;
                  report.failures.add('${selected.name}: 보관함 저장 실패: $error');
                  continue;
                }
                onTrackUpdated?.call(updated);
                notifyListeners();
              }
              report.duplicates++;
              continue;
            }
            try {
              final data = await _readSelectedTrack({
                'root': root,
                'file': selected.uri.toString(),
                'id': id,
                'name': selected.name,
              });
              final track = Track.fromJson(data);
              if (track.tagReadError != null) {
                report.tagFailures.add(
                  '${selected.name}: ${track.tagReadError}',
                );
              }
              tracks.add(track);
              knownIds.add(id);
              pending.add((track: track, file: null, name: selected.name));
            } catch (error) {
              report.failures.add(
                '${selected.name}: 원본 파일을 불러오지 못했습니다: $error',
              );
            }
            if (pending.length >= persistBatchSize && !await persistPending()) {
              return report;
            }
            continue;
          }
          final staging = File(
            p.join(
              root,
              'audio',
              '.import-${DateTime.now().microsecondsSinceEpoch}.$ext',
            ),
          );
          try {
            final sink = staging.openWrite();
            try {
              await sink.addStream(selected.readAsByteStream());
              await sink.flush();
            } finally {
              await sink.close();
            }
            if (await staging.length() == 0) {
              throw const FormatException('빈 파일');
            }
            final digest = (await sha256.bind(staging.openRead()).first)
                .toString();
            if (knownIds.contains(digest)) {
              report.duplicates++;
              continue;
            }
            final relative = 'audio/$digest.$ext';
            final destination = File(p.join(root, relative));
            await staging.rename(destination.path);
            try {
              final data = await _readSelectedTrack({
                'root': root,
                'file': relative,
                'id': digest,
                'name': selected.name,
              });
              final track = Track.fromJson(data);
              tracks.add(track);
              knownIds.add(digest);
              pending.add((
                track: track,
                file: destination,
                name: selected.name,
              ));
            } catch (_) {
              if (await destination.exists()) await destination.delete();
              rethrow;
            }
          } catch (e) {
            report.failures.add('${selected.name}: $e');
          } finally {
            if (await staging.exists()) await staging.delete();
          }
          if (pending.length >= persistBatchSize && !await persistPending()) {
            return report;
          }
        }
      } finally {
        await persistPending();
      }
      return report;
    } finally {
      importing = false;
      progress = '';
      notifyListeners();
      _folderController?.changed();
    }
  }

  Future<void> createPlaylist(String name) async {
    _requireBackupIdle();
    final list = Playlist(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
    );
    playlists.add(list);
    try {
      await save();
    } catch (_) {
      playlists.remove(list);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> addToPlaylist(Playlist list, Track track) =>
      addTracksToPlaylist(list, [track]);

  Future<void> addTracksToPlaylist(
    Playlist list,
    Iterable<Track> tracks,
  ) async {
    _requireBackupIdle();
    final existing = list.tracks.toSet();
    final added = <String>[];
    for (final track in tracks) {
      if (existing.add(track.id)) added.add(track.id);
    }
    if (added.isEmpty) return;
    list.tracks.addAll(added);
    try {
      await save();
    } catch (_) {
      final failed = added.toSet();
      list.tracks.removeWhere(failed.contains);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> removeFromPlaylist(Playlist list, Track track) async {
    _requireBackupIdle();
    final index = list.tracks.indexOf(track.id);
    if (index < 0) return;
    list.tracks.removeAt(index);
    try {
      await save();
    } catch (_) {
      list.tracks.insert(index, track.id);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> updatePlaylistTracks(Playlist list, Iterable<String> ids) async {
    _requireBackupIdle();
    if (!playlists.contains(list)) throw ArgumentError('존재하지 않는 재생목록');
    final valid = tracks.map((track) => track.id).toSet();
    final next = ids.toSet().toList();
    if (next.any((id) => !valid.contains(id))) {
      throw ArgumentError('보관함에 없는 곡');
    }
    if (listEquals(list.tracks, next)) return;
    final previous = List<String>.of(list.tracks);
    list.tracks
      ..clear()
      ..addAll(next);
    try {
      await save();
    } catch (_) {
      list.tracks
        ..clear()
        ..addAll(previous);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> deletePlaylist(Playlist list) async {
    _requireBackupIdle();
    final index = playlists.indexOf(list);
    playlists.remove(list);
    try {
      await save();
    } catch (_) {
      playlists.insert(index, list);
      rethrow;
    }
    notifyListeners();
  }

  Future<EditableTrackTags> loadTrackTags(Track track) async {
    final Map<String, dynamic> data = await _editableTags(track.path(root));
    return EditableTrackTags.fromMap(data);
  }

  Future<Track> refreshTrackTags(Track track) async {
    final index = tracks.indexWhere((item) => item.id == track.id);
    if (index < 0) throw ArgumentError('보관함에 없는 곡입니다.');
    return _refreshTrackTagsAt(index);
  }

  Future<Track> saveTrackTags(Track track, EditableTrackTags tags) async {
    await _folderSyncWork;
    _activeTagWrites++;
    try {
      return await _saveTrackTags(track, tags);
    } finally {
      _activeTagWrites--;
      _folderController?.changed();
    }
  }

  Future<Track> _saveTrackTags(Track track, EditableTrackTags tags) async {
    final int index = tracks.indexWhere((Track item) => item.id == track.id);
    if (index < 0) throw ArgumentError('보관함에 없는 곡입니다.');
    if (tags.title.trim().isEmpty) throw ArgumentError('제목을 입력해 주세요.');
    for (final String value in <String>[
      tags.trackNumber,
      tags.trackTotal,
      tags.discNumber,
      tags.discTotal,
    ]) {
      if (value.trim().isNotEmpty && int.tryParse(value.trim()) == null) {
        throw ArgumentError('번호에는 숫자만 입력할 수 있습니다.');
      }
    }
    final String releaseDate = tags.year.trim();
    if (releaseDate.isNotEmpty && !_isValidTagReleaseDate(releaseDate)) {
      throw ArgumentError('발매일은 YYYY 또는 YYYY-MM-DD 형식으로 입력해 주세요.');
    }

    final Track previous = tracks[index];
    final Directory editDirectory = Directory(p.join(root, 'tag-edit'));
    await editDirectory.create(recursive: true);
    final String extension = p.extension(previous.file).isEmpty
        ? '.audio'
        : p.extension(previous.file);
    final int stamp = DateTime.now().microsecondsSinceEpoch;
    final File backup = File(
      p.join(editDirectory.path, '$stamp-source$extension'),
    );
    final File working = File(
      p.join(editDirectory.path, '$stamp-edited$extension'),
    );
    File? displaced;
    File? newArtwork;
    final documentWrite =
        previous.referencesOriginal &&
        (Platform.isAndroid || isDocumentSource(previous.file));
    bool sourceReplaced = false;
    bool preserveRecovery = false;
    try {
      await withReadableAudio(previous.path(root), (String path) async {
        await copyReadableAudio(path, backup.path);
      });
      await backup.copy(working.path);
      await compute(writeEditableTrackTags, <String, dynamic>{
        'path': working.path,
        'tags': tags.toMap(),
      });

      if (documentWrite) {
        await replaceDocumentAudio(
          previous.file,
          working.path,
          expectedSha256: (await sha256.bind(backup.openRead()).first)
              .toString(),
        );
        sourceReplaced = true;
      } else {
        final File source = File(previous.path(root));
        displaced = File('${source.path}.tag-backup-$stamp');
        await source.rename(displaced.path);
        try {
          await working.rename(source.path);
        } catch (_) {
          await displaced.rename(source.path);
          rethrow;
        }
      }

      final Map<String, dynamic> verifiedMap = await withReadableAudio(
        previous.path(root),
        (String path) => compute(readEditableTrackTags, path),
      );
      final EditableTrackTags verified = EditableTrackTags.fromMap(verifiedMap);
      if (verified.title.trim() != tags.title.trim()) {
        throw const FormatException('저장한 제목을 원본 파일에서 확인하지 못했습니다.');
      }

      String? art;
      if (verified.artwork != null && verified.artwork!.isNotEmpty) {
        final String artExtension = switch (verified.artworkMimeType
            ?.toLowerCase()) {
          'image/png' => 'png',
          'image/webp' => 'webp',
          _ => 'jpg',
        };
        art = 'art/${previous.id}-tag-$stamp.$artExtension';
        newArtwork = File(p.join(root, art));
        await newArtwork.writeAsBytes(verified.artwork!, flush: true);
      }

      final int? year = int.tryParse(verified.year.split('-').first);
      final Track updated = Track.fromJson(<String, dynamic>{
        ...previous.toJson(),
        'title': verified.title.trim(),
        'artist': verified.artist.trim().isEmpty
            ? '알 수 없는 아티스트'
            : verified.artist.trim(),
        'album': verified.album.trim().isEmpty
            ? '알 수 없는 앨범'
            : verified.album.trim(),
        'albumArtist': verified.albumArtist.trim().isEmpty
            ? null
            : verified.albumArtist.trim(),
        'genre': verified.genre.trim().isEmpty ? '미분류' : verified.genre.trim(),
        'number': int.tryParse(verified.trackNumber) ?? 0,
        'discNumber': int.tryParse(verified.discNumber) ?? 0,
        'discTotal': int.tryParse(verified.discTotal) ?? 0,
        'discTagsRead': true,
        'year': year,
        'yearRead': true,
        'releaseDate': verified.year.trim().isEmpty
            ? null
            : verified.year.trim(),
        'copyright': verified.copyright.trim().isEmpty
            ? null
            : verified.copyright.trim(),
        'albumDetailsRead': true,
        'art': art,
        'artworkReadVersion': 1,
      });
      tracks[index] = updated;
      await save();
      if (previous.art != null && previous.art != art) {
        final File oldArtwork = File(p.join(root, previous.art!));
        if (await oldArtwork.exists()) await oldArtwork.delete();
      }
      if (displaced != null && await displaced.exists()) {
        await displaced.delete();
      }
      notifyListeners();
      return updated;
    } catch (_) {
      tracks[index] = previous;
      if (newArtwork != null && await newArtwork.exists()) {
        await newArtwork.delete();
      }
      if (sourceReplaced &&
          previous.referencesOriginal &&
          await backup.exists()) {
        try {
          await replaceDocumentAudio(
            previous.file,
            backup.path,
            expectedSha256: (await sha256.bind(working.openRead()).first)
                .toString(),
          );
        } catch (_) {
          preserveRecovery = true;
          // Preserve the backup if the provider cannot restore the source.
        }
      } else if (displaced != null && await displaced.exists()) {
        final File source = File(previous.path(root));
        if (await source.exists()) await source.delete();
        await displaced.rename(source.path);
      }
      rethrow;
    } finally {
      for (final File file in <File>[backup, working]) {
        if (!preserveRecovery && await file.exists()) await file.delete();
      }
    }
  }

  Future<Track> _refreshTrackTagsAt(int index, {String? expectedTitle}) async {
    final Track previous = tracks[index];
    final int stamp = DateTime.now().microsecondsSinceEpoch;
    File? newArtwork;
    try {
      final Map<String, dynamic> verifiedMap = await _editableTags(
        previous.path(root),
      );
      final EditableTrackTags verified = EditableTrackTags.fromMap(verifiedMap);
      if (expectedTitle != null && verified.title.trim() != expectedTitle) {
        throw const FormatException('저장한 제목을 원본 파일에서 확인하지 못했습니다.');
      }

      String? art;
      if (verified.artwork != null && verified.artwork!.isNotEmpty) {
        final String artExtension = switch (verified.artworkMimeType
            ?.toLowerCase()) {
          'image/png' => 'png',
          'image/webp' => 'webp',
          _ => 'jpg',
        };
        art = 'art/${previous.id}-tag-$stamp.$artExtension';
        newArtwork = File(p.join(root, art));
        await newArtwork.writeAsBytes(verified.artwork!, flush: true);
      }

      final int? year = int.tryParse(verified.year.split('-').first);
      final Track updated = Track.fromJson(<String, dynamic>{
        ...previous.toJson(),
        'title': verified.title.trim(),
        'artist': verified.artist.trim().isEmpty
            ? '알 수 없는 아티스트'
            : verified.artist.trim(),
        'album': verified.album.trim().isEmpty
            ? '알 수 없는 앨범'
            : verified.album.trim(),
        'albumArtist': verified.albumArtist.trim().isEmpty
            ? null
            : verified.albumArtist.trim(),
        'genre': verified.genre.trim().isEmpty ? '미분류' : verified.genre.trim(),
        'number': int.tryParse(verified.trackNumber) ?? 0,
        'discNumber': int.tryParse(verified.discNumber) ?? 0,
        'discTotal': int.tryParse(verified.discTotal) ?? 0,
        'discTagsRead': true,
        'year': year,
        'yearRead': true,
        'releaseDate': verified.year.trim().isEmpty
            ? null
            : verified.year.trim(),
        'copyright': verified.copyright.trim().isEmpty
            ? null
            : verified.copyright.trim(),
        'albumDetailsRead': true,
        'art': art,
        'artworkReadVersion': 1,
        'tagReadVersion': 1,
        'tagReadError': null,
      });
      tracks[index] = updated;
      await save();
      if (previous.art != null && previous.art != art) {
        final File oldArtwork = File(p.join(root, previous.art!));
        if (await oldArtwork.exists()) await oldArtwork.delete();
      }
      notifyListeners();
      return updated;
    } catch (_) {
      tracks[index] = previous;
      if (newArtwork != null && await newArtwork.exists()) {
        await newArtwork.delete();
      }
      rethrow;
    }
  }

  List<Track> playlistTracks(Playlist list) => list.tracks
      .map((id) => tracks.where((t) => t.id == id).firstOrNull)
      .whereType<Track>()
      .toList();
}

Future<Map<String, dynamic>> _editableTags(String source) => usesDocumentTags
    ? readAudioTags(source)
    : withReadableAudio(source, (path) => compute(readEditableTrackTags, path));

Future<Map<String, dynamic>> _readSelectedTrack(
  Map<String, String> args,
) async {
  final source = isDocumentSource(args['file']!)
      ? args['file']!
      : p.join(args['root']!, args['file']!);
  Map<String, dynamic>? tags;
  String? tagReadError;
  if (usesDocumentTags) {
    try {
      tags = await readAudioTags(source, lyrics: false);
    } catch (error) {
      // Keep playable audio registered, but retain the failure for repair.
      // Never mark this empty result as a completed tag read.
      tagReadError = error.toString();
      tags = <String, dynamic>{};
    }
  }
  return withReadableAudio(source, (path) async {
    if (await readableAudioFile(path).length() == 0) {
      throw const FormatException('빈 파일');
    }
    if (tags != null) {
      return compute(_readDocumentTrack, <String, dynamic>{
        ...args,
        'readPath': path,
        'tags': tags,
        'tagReadError': tagReadError,
      });
    }
    return compute(_readTrack, {...args, 'readPath': path});
  });
}

Map<String, dynamic> _readDocumentTrack(Map<String, dynamic> args) {
  final tags = Map<String, dynamic>.from(args['tags'] as Map);
  final file = readableAudioFile(args['readPath'] as String);
  AudioInfo info;
  try {
    // Codec/Atmos evidence is a structural audio-header check, not a text tag reader.
    info = probeAudio(file).withBitrate(probeBitrate(file.path));
  } catch (_) {
    info = const AudioInfo(evidence: '메타데이터 분석 실패');
  }
  String text(String name, String fallback) {
    final value = (tags[name] as String?)?.trim();
    return value == null || value.isEmpty ? fallback : value;
  }

  final details = audioAlbumDetails(tags);
  final date = details['releaseDate'];
  final readError = args['tagReadError'] as String?;
  return Track(
    id: args['id'] as String,
    file: args['file'] as String,
    title: text('title', p.basenameWithoutExtension(args['name'] as String)),
    artist: text('artist', '알 수 없는 아티스트'),
    album: text('album', '알 수 없는 앨범'),
    genre: text('genre', '미분류'),
    added: DateTime.now().millisecondsSinceEpoch,
    info: info,
    art: _cacheDocumentArtwork(args),
    artworkReadVersion: readError == null && tags['artworkReadError'] == null
        ? 1
        : 0,
    tagReadVersion: readError == null ? 1 : 0,
    tagReadError: readError,
    durationMs: (tags['durationMs'] as num?)?.toInt(),
    number: int.tryParse(text('trackNumber', '0').split('/').first) ?? 0,
    year: date == null ? null : int.tryParse(date.split('-').first),
    yearRead: readError == null,
    albumArtist: details['albumArtist'],
    releaseDate: date,
    copyright: details['copyright'],
    albumDetailsRead: readError == null,
    discNumber: int.tryParse(details['discNumber'] ?? '') ?? 0,
    discTotal: int.tryParse(details['discTotal'] ?? '') ?? 0,
    discTagsRead: readError == null,
  ).toJson();
}

String? _cacheDocumentArtwork(Map<String, dynamic> args) {
  final tags = Map<String, dynamic>.from(args['tags'] as Map);
  final bytes = tags['artwork'] as Uint8List?;
  final extension = const {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
  }[(tags['artworkMimeType'] as String?)?.toLowerCase()];
  if (bytes == null ||
      bytes.isEmpty ||
      bytes.length > 20 * 1024 * 1024 ||
      extension == null) {
    return null;
  }
  final relative = 'art/${args['id']}.$extension';
  File(p.join(args['root'] as String, relative))
      .writeAsBytesSync(bytes, flush: true);
  return relative;
}

Map<String, dynamic> _readTrack(Map<String, String> args) {
  final file = readableAudioFile(
    args['readPath'] ?? p.join(args['root']!, args['file']!),
  );
  AudioMetadata? tags;
  try {
    tags = readMetadata(file, getImage: true);
  } catch (_) {
    /* Unsupported tags do not block import. */
  }
  AudioInfo info;
  try {
    info = probeAudio(file).withBitrate(probeBitrate(file.path));
  } catch (_) {
    info = const AudioInfo(evidence: '메타데이터 분석 실패');
  }
  final art = _cacheArtwork(tags, args['root']!, args['id']!);
  Map<String, String?> details = {};
  try {
    details = readAlbumTags(file);
  } catch (_) {
    /* Text tags are optional. */
  }
  String text(String? value, String fallback) =>
      value == null || value.trim().isEmpty ? fallback : value.trim();
  return Track(
    id: args['id']!,
    file: args['file']!,
    title: text(tags?.title, p.basenameWithoutExtension(args['name']!)),
    artist: text(details['artist'] ?? tags?.artist, '알 수 없는 아티스트'),
    album: text(tags?.album, '알 수 없는 앨범'),
    genre: tags == null || tags.genres.isEmpty ? '미분류' : tags.genres.first,
    added: DateTime.now().millisecondsSinceEpoch,
    info: info,
    art: art,
    artworkReadVersion: 1,
    durationMs: tags?.duration?.inMilliseconds,
    number: tags?.trackNumber ?? 0,
    year: _validReleaseYear(tags?.year?.year),
    yearRead: true,
    albumArtist: details['albumArtist'],
    releaseDate: details['releaseDate'],
    copyright: details['copyright'],
    albumDetailsRead: true,
    discNumber: int.tryParse(details['discNumber'] ?? '') ?? 0,
    discTotal: int.tryParse(details['discTotal'] ?? '') ?? 0,
    discTagsRead: true,
  ).toJson();
}

int? _validReleaseYear(int? year) =>
    year != null && year > 0 && year <= 9999 ? year : null;

Map<String, Map<String, String?>> _readAlbumDetails(Map<String, String> files) {
  final result = <String, Map<String, String?>>{};
  for (final entry in files.entries) {
    final file = readableAudioFile(entry.value);
    if (!file.existsSync()) continue;
    try {
      result[entry.key] = readAlbumTags(file);
    } on FileSystemException {
      continue;
    } catch (_) {
      result[entry.key] = {};
    }
  }
  return result;
}

// MP4 covr's data type may say JPEG even when its payload is WebP. The metadata
// reader sniffs the actual payload; use that MIME rather than the MP4 type flag.
String? _cacheArtwork(AudioMetadata? tags, String root, String id) {
  const extensions = {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
  };
  for (final picture in tags?.pictures ?? []) {
    final extension = extensions[picture.mimetype.toLowerCase()];
    if (extension == null ||
        picture.bytes.isEmpty ||
        picture.bytes.length > 20 * 1024 * 1024) {
      continue;
    }
    final art = 'art/$id.$extension';
    File(p.join(root, art)).writeAsBytesSync(picture.bytes, flush: true);
    return art;
  }
  return null;
}

String? _readArtwork(Map<String, String> args) {
  final file = readableAudioFile(args['readPath']!);
  // Permission/file failures must be retried after reconnecting the original.
  if (!file.existsSync()) {
    throw FileSystemException('원본 파일을 찾지 못했습니다.', args['readPath']);
  }
  AudioMetadata? tags;
  try {
    tags = readMetadata(file, getImage: true);
  } on FileSystemException {
    rethrow;
  } catch (_) {
    // Unsupported/corrupt tags need not be parsed again on every app launch.
  }
  return _cacheArtwork(tags, args['root']!, args['id']!);
}

bool _isValidTagReleaseDate(String value) {
  final RegExpMatch? match = RegExp(r'^(\d{4})(?:-(\d{2})-(\d{2}))?$')
      .firstMatch(value);
  if (match == null) return false;
  if (match[2] == null) return true;
  final int year = int.parse(match[1]!);
  final int month = int.parse(match[2]!);
  final int day = int.parse(match[3]!);
  final DateTime date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}

Future<Map<String, dynamic>> _readDocumentArtwork(String source) async {
  final tags = await readAudioTags(source, lyrics: false);
  if (tags['artworkReadError'] != null) {
    throw StateError(tags['artworkReadError'] as String);
  }
  return tags;
}

Future<Map<String, String>> _resolveDocumentPaths(List<String> sources) async {
  if (!Platform.isAndroid || sources.isEmpty) return {};
  return await documentChannel.invokeMapMethod<String, String>(
        'resolveDocumentPaths',
        {'sources': sources},
      ) ??
      {};
}

String _documentKey(String source) {
  final uri = Uri.parse(source);
  final index = uri.pathSegments.lastIndexOf('document');
  return index >= 0 && index + 1 < uri.pathSegments.length
      ? '${uri.authority}:${uri.pathSegments[index + 1]}'
      : source;
}
