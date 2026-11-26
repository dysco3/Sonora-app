import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../model/playback_queue_snapshot.dart';

/// Display and playback preferences are separate from music and library data.
enum SongSort { title, recentlyAdded }

class AppSettings extends ChangeNotifier {
  AppSettings(this.root);
  final String root;
  bool _lyricsLineBreaks = false;
  bool _savedLineBreaks = false;
  bool _keepScreenOnWithLyrics = false;
  bool _savedKeepScreenOnWithLyrics = false;
  bool _soundCheckEnabled = true;
  bool _savedSoundCheckEnabled = true;
  bool _pauseOnDisconnect = true;
  bool _savedPauseOnDisconnect = true;
  bool _restrictMutedPlayback = false;
  bool _savedRestrictMutedPlayback = false;
  bool _resumeOnUnmute = true;
  bool _savedResumeOnUnmute = true;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  AudioServiceRepeatMode _savedRepeatMode = AudioServiceRepeatMode.none;
  bool _shuffleEnabled = false;
  bool _savedShuffleEnabled = false;
  PlaybackQueueSnapshot? _queueSnapshot;
  PlaybackQueueSnapshot? _savedQueueSnapshot;
  SongSort _songSort = SongSort.recentlyAdded;
  SongSort _savedSongSort = SongSort.recentlyAdded;
  bool _libraryOfflineMode = false;
  bool _savedLibraryOfflineMode = false;
  bool _crossfadeEnabled = false;
  bool _savedCrossfadeEnabled = false;
  int _crossfadeSeconds = 6;
  int _savedCrossfadeSeconds = 6;
  bool get crossfadeEnabled => _crossfadeEnabled;
  int get crossfadeSeconds => _crossfadeSeconds;
  int _revision = 0;
  Future<void> _pending = Future.value();
  int _pendingWrites = 0;
  bool get lyricsLineBreaks => _lyricsLineBreaks;
  bool get keepScreenOnWithLyrics => _keepScreenOnWithLyrics;
  bool get soundCheckEnabled => _soundCheckEnabled;
  bool get pauseOnDisconnect => _pauseOnDisconnect;
  bool get restrictMutedPlayback => _restrictMutedPlayback;
  bool get resumeOnUnmute => _resumeOnUnmute;
  AudioServiceRepeatMode get repeatMode => _repeatMode;
  bool get shuffleEnabled => _shuffleEnabled;
  PlaybackQueueSnapshot? get queueSnapshot => _queueSnapshot;
  SongSort get songSort => _songSort;
  bool get libraryOfflineMode => _libraryOfflineMode;

  Map<String, dynamic> get backupValues => {
    'version': 1,
    'lyricsLineBreaks': _lyricsLineBreaks,
    'keepScreenOnWithLyrics': _keepScreenOnWithLyrics,
    'soundCheckEnabled': _soundCheckEnabled,
    'pauseOnDisconnect': _pauseOnDisconnect,
    'restrictMutedPlayback': _restrictMutedPlayback,
    'resumeOnUnmute': _resumeOnUnmute,
    'repeatMode': _repeatMode.name,
    'shuffleEnabled': _shuffleEnabled,
    'songSort': _songSort.name,
    'offlineMode': _libraryOfflineMode,
    'crossfadeEnabled': _crossfadeEnabled,
    'crossfadeSeconds': _crossfadeSeconds,
  };

  static void validateBackupValues(Map<String, dynamic> data) {
    if (data.containsKey('keepScreenOnWithLyrics') &&
        data['keepScreenOnWithLyrics'] is! bool) {
      throw const FormatException('잘못된 백업 설정');
    }
    if (data.containsKey('offlineMode') && data['offlineMode'] is! bool) {
      throw const FormatException('잘못된 백업 설정');
    }
    if (data['version'] != 1 ||
        !['none', 'all', 'one'].contains(data['repeatMode']) ||
        !SongSort.values.map((v) => v.name).contains(data['songSort']) ||
        data['crossfadeSeconds'] is! int ||
        (data['crossfadeSeconds'] as int) < 1 ||
        (data['crossfadeSeconds'] as int) > 12) {
      throw const FormatException('잘못된 백업 설정');
    }
    for (final key in [
      'lyricsLineBreaks',
      'soundCheckEnabled',
      'pauseOnDisconnect',
      'restrictMutedPlayback',
      'resumeOnUnmute',
      'shuffleEnabled',
      'crossfadeEnabled',
    ]) {
      if (data[key] is! bool) throw const FormatException('잘못된 백업 설정');
    }
  }

  Future<void> restoreBackupValues(Map<String, dynamic> data) async {
    validateBackupValues(data);
    await _pending;
    _lyricsLineBreaks = data['lyricsLineBreaks'];
    _keepScreenOnWithLyrics = data['keepScreenOnWithLyrics'] == true;
    _soundCheckEnabled = data['soundCheckEnabled'];
    _pauseOnDisconnect = data['pauseOnDisconnect'];
    _restrictMutedPlayback = data['restrictMutedPlayback'];
    _resumeOnUnmute = data['resumeOnUnmute'];
    _repeatMode = AudioServiceRepeatMode.values.byName(data['repeatMode']);
    _shuffleEnabled = data['shuffleEnabled'];
    _songSort = SongSort.values.byName(data['songSort']);
    _libraryOfflineMode = data['offlineMode'] == true;
    _crossfadeEnabled = data['crossfadeEnabled'];
    _crossfadeSeconds = data['crossfadeSeconds'];
    // Keep the current playback queue; restoring a backup never starts music.
    await _save();
  }

  Future<void> flushPendingWrites() => _pending;

  Future<void> load() async {
    for (final name in ['settings.json', 'settings.json.bak']) {
      try {
        final data = jsonDecode(await File(p.join(root, name)).readAsString());
        if (data is! Map ||
            data['version'] != 1 ||
            data['lyricsLineBreaks'] is! bool) {
          continue;
        }
        _lyricsLineBreaks = data['lyricsLineBreaks'] as bool;
        _savedLineBreaks = _lyricsLineBreaks;
        _keepScreenOnWithLyrics = data['keepScreenOnWithLyrics'] == true;
        _savedKeepScreenOnWithLyrics = _keepScreenOnWithLyrics;
        _soundCheckEnabled = data['soundCheckEnabled'] != false;
        _savedSoundCheckEnabled = _soundCheckEnabled;
        _pauseOnDisconnect = data['pauseOnDisconnect'] != false;
        _savedPauseOnDisconnect = _pauseOnDisconnect;
        _restrictMutedPlayback = data['restrictMutedPlayback'] == true;
        _savedRestrictMutedPlayback = _restrictMutedPlayback;
        _resumeOnUnmute = data['resumeOnUnmute'] != false;
        _savedResumeOnUnmute = _resumeOnUnmute;
        _repeatMode = switch (data['repeatMode']) {
          'all' => AudioServiceRepeatMode.all,
          'one' => AudioServiceRepeatMode.one,
          _ => AudioServiceRepeatMode.none,
        };
        _savedRepeatMode = _repeatMode;
        _shuffleEnabled = data['shuffleEnabled'] == true;
        _savedShuffleEnabled = _shuffleEnabled;
        _queueSnapshot = PlaybackQueueSnapshot.fromJson(data['playbackQueue']);
        _savedQueueSnapshot = _queueSnapshot;
        _songSort = data['songSort'] == 'title'
            ? SongSort.title
            : SongSort.recentlyAdded;
        _savedSongSort = _songSort;
        _libraryOfflineMode = data['offlineMode'] == true;
        _savedLibraryOfflineMode = _libraryOfflineMode;
        _crossfadeEnabled = data['crossfadeEnabled'] == true;
        _savedCrossfadeEnabled = _crossfadeEnabled;
        final seconds = data['crossfadeSeconds'];
        _crossfadeSeconds = seconds is int ? seconds.clamp(1, 12) : 6;
        _savedCrossfadeSeconds = _crossfadeSeconds;
        notifyListeners();
        return;
      } catch (_) {
        // Missing or damaged preferences must not prevent music playback.
      }
    }
  }

  Future<void> setManualCrossfade({bool? enabled, int? seconds}) {
    final nextEnabled = enabled ?? _crossfadeEnabled;
    final nextSeconds = (seconds ?? _crossfadeSeconds).clamp(1, 12);
    if (nextEnabled == _crossfadeEnabled && nextSeconds == _crossfadeSeconds) {
      return Future.value();
    }
    _crossfadeEnabled = nextEnabled;
    _crossfadeSeconds = nextSeconds;
    return _save();
  }

  Future<void> setLyricsLineBreaks(bool enabled) {
    if (_lyricsLineBreaks == enabled) return Future.value();
    _lyricsLineBreaks = enabled;
    return _save();
  }

  Future<void> setKeepScreenOnWithLyrics(bool enabled) {
    if (_keepScreenOnWithLyrics == enabled) return Future.value();
    _keepScreenOnWithLyrics = enabled;
    return _save();
  }

  Future<void> setSoundCheckEnabled(bool enabled) {
    if (_soundCheckEnabled == enabled) return Future.value();
    _soundCheckEnabled = enabled;
    return _save();
  }

  Future<void> setPauseOnDisconnect(bool enabled) {
    if (_pauseOnDisconnect == enabled) return Future.value();
    _pauseOnDisconnect = enabled;
    return _save();
  }

  Future<void> setRestrictMutedPlayback(bool enabled) {
    if (_restrictMutedPlayback == enabled) return Future.value();
    _restrictMutedPlayback = enabled;
    return _save();
  }

  Future<void> setResumeOnUnmute(bool enabled) {
    if (_resumeOnUnmute == enabled) return Future.value();
    _resumeOnUnmute = enabled;
    return _save();
  }

  Future<void> setRepeatMode(AudioServiceRepeatMode mode) {
    final normalized = switch (mode) {
      AudioServiceRepeatMode.one => AudioServiceRepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => AudioServiceRepeatMode.all,
      _ => AudioServiceRepeatMode.none,
    };
    if (_repeatMode == normalized) return Future.value();
    _repeatMode = normalized;
    return _save();
  }

  Future<void> setSongSort(SongSort sort) {
    if (_songSort == sort) return Future.value();
    _songSort = sort;
    return _save();
  }

  Future<void> setLibraryOfflineMode(bool enabled) {
    if (_libraryOfflineMode == enabled) return Future.value();
    _libraryOfflineMode = enabled;
    return _save();
  }

  Future<void> setShuffleEnabled(bool enabled) {
    if (_shuffleEnabled == enabled) return Future.value();
    _shuffleEnabled = enabled;
    return _save();
  }

  Future<void> setQueueSnapshot(PlaybackQueueSnapshot? snapshot) {
    if (jsonEncode(_queueSnapshot?.toJson()) ==
        jsonEncode(snapshot?.toJson())) {
      // An identical in-memory value may still have a queued disk write.
      // Explicit pause/seek must wait for it before stop or process teardown.
      return _pendingWrites > 0 ? _pending : Future.value();
    }
    _queueSnapshot = snapshot;
    return _save(notify: false);
  }

  Future<void> _save({bool notify = true}) {
    _pendingWrites++;
    final revision = ++_revision;
    final enabled = _lyricsLineBreaks;
    final keepScreenOnWithLyrics = _keepScreenOnWithLyrics;
    final soundCheck = _soundCheckEnabled;
    final pauseOnDisconnect = _pauseOnDisconnect;
    final restrictMutedPlayback = _restrictMutedPlayback;
    final resumeOnUnmute = _resumeOnUnmute;
    final repeat = _repeatMode;
    final shuffle = _shuffleEnabled;
    final playbackQueue = _queueSnapshot;
    final sort = _songSort;
    final libraryOfflineMode = _libraryOfflineMode;
    final crossfadeEnabled = _crossfadeEnabled;
    final crossfadeSeconds = _crossfadeSeconds;
    if (notify) notifyListeners();
    final next = _pending.then((_) async {
      await Directory(root).create(recursive: true);
      final file = File(p.join(root, 'settings.json'));
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(
        jsonEncode({
          'version': 1,
          'lyricsLineBreaks': enabled,
          'keepScreenOnWithLyrics': keepScreenOnWithLyrics,
          'soundCheckEnabled': soundCheck,
          'pauseOnDisconnect': pauseOnDisconnect,
          'restrictMutedPlayback': restrictMutedPlayback,
          'resumeOnUnmute': resumeOnUnmute,
          'repeatMode': repeat.name,
          'shuffleEnabled': shuffle,
          'playbackQueue': playbackQueue?.toJson(),
          'songSort': sort.name,
          'offlineMode': libraryOfflineMode,
          'crossfadeEnabled': crossfadeEnabled,
          'crossfadeSeconds': crossfadeSeconds,
        }),
        flush: true,
      );
      if (await file.exists()) await file.copy('${file.path}.bak');
      await temp.rename(file.path);
      _savedLineBreaks = enabled;
      _savedKeepScreenOnWithLyrics = keepScreenOnWithLyrics;
      _savedSoundCheckEnabled = soundCheck;
      _savedPauseOnDisconnect = pauseOnDisconnect;
      _savedRestrictMutedPlayback = restrictMutedPlayback;
      _savedResumeOnUnmute = resumeOnUnmute;
      _savedRepeatMode = repeat;
      _savedShuffleEnabled = shuffle;
      _savedQueueSnapshot = playbackQueue;
      _savedSongSort = sort;
      _savedLibraryOfflineMode = libraryOfflineMode;
      _savedCrossfadeEnabled = crossfadeEnabled;
      _savedCrossfadeSeconds = crossfadeSeconds;
    });
    _pending = next
        .catchError((Object _) {})
        .whenComplete(() => _pendingWrites--);
    return next.catchError((Object error, StackTrace stack) {
      if (_revision == revision) {
        _lyricsLineBreaks = _savedLineBreaks;
        _keepScreenOnWithLyrics = _savedKeepScreenOnWithLyrics;
        _soundCheckEnabled = _savedSoundCheckEnabled;
        _pauseOnDisconnect = _savedPauseOnDisconnect;
        _restrictMutedPlayback = _savedRestrictMutedPlayback;
        _resumeOnUnmute = _savedResumeOnUnmute;
        _repeatMode = _savedRepeatMode;
        _shuffleEnabled = _savedShuffleEnabled;
        _queueSnapshot = _savedQueueSnapshot;
        _songSort = _savedSongSort;
        _libraryOfflineMode = _savedLibraryOfflineMode;
        _crossfadeEnabled = _savedCrossfadeEnabled;
        _crossfadeSeconds = _savedCrossfadeSeconds;
        notifyListeners();
      }
      Error.throwWithStackTrace(error, stack);
    });
  }
}
