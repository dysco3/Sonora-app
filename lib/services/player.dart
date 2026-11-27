import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../model/track.dart';
import '../model/playback_queue_snapshot.dart';
import 'playback_updates.dart';
import 'app_settings.dart';
import 'sound_check.dart';
import 'manual_crossfade.dart';
import 'source_reader.dart';
import 'media_volume.dart';

Future<Map<String, String>> _androidPlaybackPaths(List<String> sources) async =>
    Platform.isAndroid ? resolvePlaybackPaths(sources) : const {};

class SonoraPlayer extends BaseAudioHandler with SeekHandler {
  static const _notificationExit = MediaControl(
    androidIcon: 'drawable/sonora_close',
    label: '종료',
    action: MediaAction.stop,
  );

  AudioPlayer? _engine;
  final AudioPlayer Function()? engineFactory;
  final Stream<void>? becomingNoisyEvents;
  StreamSubscription<void>? _disconnectSubscription;
  Future<void>? _disconnectPause;
  bool _disconnectListenerStarted = false;
  bool _disposed = false;
  final MediaVolume mediaVolume;
  StreamSubscription<int>? _volumeSubscription;
  bool _volumeListenerStarted = false;
  Future<void>? _mutePause;
  int _playIntentVersion = 0;
  int? _muteResumeVersion;
  int? _resumingMuteVersion;
  final Map<String, Track> _queueTracks = {};
  late final ManualCrossfade _manualCrossfade = ManualCrossfade(
    active: () => engine,
    create: _createEngine,
    promote: _promoteCrossfadeEngine,
    items: () => queue.value,
    track: (item) => _queueTracks[item.extras?['trackId']],
    playbackPath: (item) => _playbackPaths[item.id] ?? item.id,
    allowed: () =>
        !_loading &&
        !_startingTracks &&
        !_closingPlayback &&
        _stopWork == null &&
        !_movingQueue &&
        !_restoringQueue &&
        _playbackError == null,
  );
  ManualCrossfadeState get crossfadeState => _manualCrossfade.state;

  void _configureCrossfade() => _manualCrossfade.configure(
    settings?.crossfadeEnabled ?? false,
    settings?.crossfadeSeconds ?? 6,
  );

  void _promoteCrossfadeEngine(AudioPlayer incoming) {
    _engine = incoming;
    _queueShuffleOrder = _manualCrossfade.incomingShuffleOrder;
    _sourcePrepared = incoming.processingState == ProcessingState.ready;
    final index = incoming.currentIndex;
    if (_validIndex(index)) {
      final duration = incoming.duration;
      if (duration != null && queue.value[index!].duration != duration) {
        final updated = List<MediaItem>.of(queue.value);
        updated[index] = updated[index].copyWith(duration: duration);
        queue.add(updated);
      }
      mediaItem.add(queue.value[index!]);
    }
    _broadcast(force: true);
    unawaited(_rememberQueue());
  }

  Future<void> disposePlayback() async {
    _disposed = true;
    _muteResumeVersion = null;
    _playIntentVersion++;
    await _disconnectSubscription?.cancel();
    await _disconnectPause;
    await _volumeSubscription?.cancel();
    await _mutePause;
    settings?.removeListener(_configurePlaybackSettings);
    await _manualCrossfade.cancel();
    await _engine?.dispose();
  }

  /// Creates the decoder only when playback startup actually reaches it.
  ///
  /// Loading libmpv during app construction blocks Flutter's first useful
  /// frames. The library UI does not need a decoder while there is no current
  /// media item, so keep it out of the launch path and warm it after the
  /// library has painted (or on the first playback command, whichever wins).
  AudioPlayer get engine => _engine ??= _createEngine();

  AudioPlayer _createEngine() {
    _listenForDisconnect();
    _listenForMediaVolume();
    if (Platform.isAndroid) {
      JustAudioMediaKit.soundCheckGainResolver = _soundCheck.gainForSource;
      JustAudioMediaKit.ensureInitialized(
        android: true,
        linux: false,
        windows: false,
      );
    }
    // The Android media_kit bridge does not implement the optional attributes API.
    final player =
        engineFactory?.call() ??
        AudioPlayer(
          androidApplyAudioAttributes: !Platform.isAndroid,
          // The service owns this policy so a single event pauses both decks
          // and observes the user's setting; other interruptions stay enabled.
          handleBecomingNoisyEvents: false,
        );
    void failed(Object error) {
      if (identical(_engine, player)) _error(error);
    }

    player.playbackEventStream.listen((_) {
      if (identical(_engine, player)) _broadcast();
    }, onError: failed);
    player.playerStateStream.listen((_) {
      if (!identical(_engine, player)) return;
      if (!_loading && !_startingTracks && !_restoringQueue) {
        _playRequested = player.playing;
        _sourcePrepared = player.processingState == ProcessingState.ready;
      }
      _broadcast();
    }, onError: failed);
    player.currentIndexStream.listen((i) {
      if (!identical(_engine, player)) return;
      if (!_movingQueue &&
          _validIndex(i) &&
          mediaItem.value != queue.value[i!]) {
        mediaItem.add(queue.value[i]);
      }
      _broadcast();
      if (!_loading && !_movingQueue) unawaited(_rememberQueue());
    });
    player.durationStream.listen((duration) {
      if (!identical(_engine, player)) return;
      final index = player.currentIndex;
      if (!_movingQueue &&
          duration != null &&
          _validIndex(index) &&
          queue.value[index!].duration != duration) {
        final updated = List<MediaItem>.from(queue.value);
        updated[index] = updated[index].copyWith(duration: duration);
        queue.add(updated);
        mediaItem.add(updated[index]);
      }
    });
    player.errorStream.listen(failed);
    player.positionStream.listen((_) {
      if (!identical(_engine, player)) return;
      unawaited(_manualCrossfade.tick());
      if (player.playing &&
          _clock.elapsedMilliseconds - _lastQueueSaveMs >= 5000) {
        _lastQueueSaveMs = _clock.elapsedMilliseconds;
        unawaited(_rememberQueue());
      }
    });
    return player;
  }

  /// Starts Android's decoder registration outside the launch frame.
  void warmPlaybackEngine() {
    engine;
  }

  void _listenForDisconnect() {
    if (_disconnectListenerStarted || _disposed) return;
    _disconnectListenerStarted = true;
    unawaited(() async {
      try {
        final events =
            becomingNoisyEvents ??
            (await AudioSession.instance).becomingNoisyEventStream;
        if (_disposed) return;
        _disconnectSubscription = events.listen((_) {
          _muteResumeVersion = null;
          if ((settings?.pauseOnDisconnect ?? true) &&
              _disconnectPause == null &&
              (_playRequested || _engine?.playing == true)) {
            // pause() synchronously clears the play request, then pauses both
            // crossfade decks without a fade and saves the current cursor.
            _disconnectPause = pause().whenComplete(
              () => _disconnectPause = null,
            );
            unawaited(_disconnectPause);
          }
        });
      } catch (_) {
        _disconnectListenerStarted = false;
      }
    }());
  }

  void _configurePlaybackSettings() {
    _configureCrossfade();
    if (settings?.restrictMutedPlayback != true ||
        settings?.resumeOnUnmute != true) {
      _muteResumeVersion = null;
    }
    if (settings?.restrictMutedPlayback == true && !_disposed) {
      _listenForMediaVolume();
      unawaited(_checkMuteRestriction());
    }
  }

  void _listenForMediaVolume() {
    if (_volumeListenerStarted ||
        _disposed ||
        settings?.restrictMutedPlayback != true) {
      return;
    }
    _volumeListenerStarted = true;
    unawaited(() async {
      try {
        await _backendReady;
        if (_disposed) return;
        _volumeSubscription = mediaVolume.changes.listen(
          (volume) => unawaited(_onMediaVolumeChanged(volume)),
          onError: (Object _) {},
        );
      } catch (_) {
        _volumeListenerStarted = false;
      }
    }());
  }

  Future<void> _onMediaVolumeChanged(int volume) async {
    if (volume == 0) {
      await _checkMuteRestriction(volume: volume);
      return;
    }
    final version = _muteResumeVersion;
    if (volume < 0 || version == null || _resumingMuteVersion == version) {
      return;
    }
    _resumingMuteVersion = version;
    try {
      await _mutePause;
      // Musicolet's cause flag: only a pause caused by mute may resume.
      if (!_disposed &&
          version == _muteResumeVersion &&
          version == _playIntentVersion &&
          settings?.restrictMutedPlayback == true &&
          settings?.resumeOnUnmute == true &&
          !_playRequested &&
          _engine?.playing != true) {
        await _play(muteVersion: version);
      }
    } finally {
      if (_resumingMuteVersion == version) _resumingMuteVersion = null;
    }
  }

  /// One policy for both a play request and a system-volume change.
  Future<bool> _checkMuteRestriction({
    int? volume,
    bool notifyBlockedRequest = false,
  }) async {
    if (_disposed) return false;
    if (settings?.restrictMutedPlayback != true) return true;
    if (volume == null) {
      try {
        await _backendReady;
        if (_disposed) return false;
        volume = await mediaVolume.read();
      } catch (_) {
        // An unavailable volume API must not become a decoding/playback error.
        return !_disposed;
      }
    }
    if (_disposed) return false;
    if (settings?.restrictMutedPlayback != true || volume != 0) {
      return true;
    }
    final wasPlaying = _playRequested || _engine?.playing == true;
    if (notifyBlockedRequest || (wasPlaying && _mutePause == null)) {
      // Feedback must not delay playback controls or become a playback error.
      unawaited(mediaVolume.showMutedNotice().catchError((Object _) {}));
    }
    if (wasPlaying) {
      _mutePause ??= _pause(muted: true).whenComplete(() => _mutePause = null);
      try {
        await _mutePause;
      } catch (_) {
        // pause already cleared intent and paused both decks; persistence may fail.
      }
    }
    return false;
  }

  final errors = StreamController<String>.broadcast();
  final AppSettings? settings;
  late final SoundCheck _soundCheck = SoundCheck(
    enabled: () => settings?.soundCheckEnabled ?? true,
  );

  Future<void> setSoundCheckEnabled(bool enabled) async {
    try {
      await settings?.setSoundCheckEnabled(enabled);
    } finally {
      if (Platform.isAndroid && _engine != null) {
        await JustAudioMediaKit.refreshSoundCheck();
      }
    }
  }

  final Future<void> _backendReady;
  Future<void> get playbackBackendReady => _backendReady;
  final Future<Map<String, String>> Function(List<String>)
  _resolvePlaybackPaths;
  Map<String, String> _playbackPaths = const {};
  AudioServiceRepeatMode _savedRepeat = AudioServiceRepeatMode.none;
  AudioServiceRepeatMode get savedRepeatMode => _savedRepeat;
  bool _playRequested = false;
  bool _sourcePrepared = false;
  Future<void> _preferencesReady = Future.value();
  Future<void> _modeCommands = Future.value();
  bool _startingTracks = false;
  bool _closingPlayback = false;
  Future<void>? _stopWork;
  bool _loading = false;
  bool _movingQueue = false;
  bool _restoringQueue = false;
  bool _queueSaveSuspended = false;
  PlaybackQueueSnapshot? _restoreSnapshot;
  ({List<Track> tracks, String root, int index, bool shuffle, bool playAll})?
  _startAfterRestore;
  RestoredShuffleOrder? _queueShuffleOrder;
  int _lastQueueSaveMs = -5000;
  String? _playbackError;
  Completer<void>? _loadFailure;
  int _generation = 0;
  final _updates = PlaybackUpdates();
  final _clock = Stopwatch()..start();
  late final Stream<PlaybackState> controlsState = playbackState.distinct(
    samePlaybackControls,
  );
  late final Stream<bool> playingState = playbackState
      .map((state) => state.playing)
      .distinct();

  SonoraPlayer({
    this.settings,
    Future<void>? backendReady,
    this.engineFactory,
    this.becomingNoisyEvents,
    this.mediaVolume = const MediaVolume(),
    Future<Map<String, String>> Function(List<String>)? playbackPathResolver,
  }) : _backendReady = backendReady ?? Future<void>.value(),
       _resolvePlaybackPaths = playbackPathResolver ?? _androidPlaybackPaths {
    settings?.addListener(_configurePlaybackSettings);
    _configurePlaybackSettings();
  }

  Future<void> _applyStoredPreferences({bool forceShuffle = false}) =>
      _command(() async {
        _savedRepeat = settings?.repeatMode ?? AudioServiceRepeatMode.none;
        final snapshot = queue.value.isEmpty || _restoringQueue
            ? settings?.queueSnapshot
            : null;
        await _applyRepeat(snapshot?.repeatMode ?? savedRepeatMode);
        final shuffled =
            snapshot?.shuffleEnabled ?? settings?.shuffleEnabled == true;
        if (forceShuffle || shuffled) {
          await engine.setShuffleModeEnabled(shuffled);
        }
        _broadcast(force: true);
      });

  /// Re-reads values after startup settings I/O completes. The player exists
  /// before that I/O so the first usable screen is not delayed.
  Future<void> reloadStoredPreferences() {
    final next = _preferencesReady.then(
      (_) => _applyStoredPreferences(forceShuffle: true),
    );
    _preferencesReady = next;
    return next;
  }

  void reportStartupError(Object error) {
    errors.add('앱 초기화를 완료하지 못했습니다. 다시 실행해 주세요.\n$error');
  }

  bool _validIndex(int? index) =>
      index != null && index >= 0 && index < queue.value.length;

  void _error(Object error) {
    _muteResumeVersion = null;
    unawaited(_manualCrossfade.cancel());
    _playRequested = false;
    _sourcePrepared = false;
    final pending = _loadFailure;
    if (pending != null && !pending.isCompleted) pending.completeError(error);
    final message =
        '재생할 수 없습니다. 파일 손상 또는 기기에서 지원하지 않는 코덱/컨테이너일 수 있습니다.\n$error';
    if (_playbackError != message) errors.add(message);
    _playbackError = message;
    _broadcast();
  }

  void _broadcast({bool force = false}) {
    final failed = _playbackError != null;
    final playing =
        !failed &&
        _playRequested &&
        engine.processingState != ProcessingState.completed;
    final next = playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        Platform.isAndroid ? _notificationExit : MediaControl.stop,
      ],
      systemActions: {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: [0, 1, 2],
      // Clearing/replacing sources briefly emits idle. Publishing that idle
      // stops Android's media service, so keep the loading state until done.
      processingState: failed
          ? AudioProcessingState.error
          : (_loading || _startingTracks) && !_sourcePrepared
          ? AudioProcessingState.loading
          : switch (engine.processingState) {
              ProcessingState.idle => AudioProcessingState.idle,
              ProcessingState.loading => AudioProcessingState.loading,
              ProcessingState.buffering => AudioProcessingState.buffering,
              ProcessingState.ready => AudioProcessingState.ready,
              ProcessingState.completed => AudioProcessingState.completed,
            },
      playing: playing,
      errorCode: failed ? 1 : null,
      errorMessage: _playbackError,
      updatePosition: engine.position,
      bufferedPosition: engine.bufferedPosition,
      speed: engine.speed,
      queueIndex: _validIndex(engine.currentIndex) ? engine.currentIndex : null,
      shuffleMode: engine.shuffleModeEnabled
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none,
      repeatMode: switch (_manualCrossfade.logicalLoopMode ?? engine.loopMode) {
        LoopMode.off => AudioServiceRepeatMode.none,
        LoopMode.one => AudioServiceRepeatMode.one,
        LoopMode.all => AudioServiceRepeatMode.all,
      },
    );
    if (_updates.shouldSend(next, _clock.elapsed, force: force)) {
      playbackState.add(next);
    }
  }

  /// Header shuffle starts shuffled with repeat off; header play starts with
  /// both modes off. A song selection disables shuffle and restores the last
  /// explicitly chosen repeat mode from memory. Mini-player play only resumes.
  Future<void> startTracks(
    List<Track> tracks,
    String root, {
    int index = 0,
    bool shuffle = false,
    bool playAll = false,
  }) async {
    final pendingStop = _stopWork;
    if (pendingStop != null) await pendingStop;
    if (tracks.isEmpty || _closingPlayback) {
      return;
    }
    if (index < 0 || index >= tracks.length) {
      _error(RangeError.index(index, tracks));
      return;
    }
    // The library is intentionally interactive before Android finishes
    // loading libmpv. Preserve an immediate first tap and execute it as soon
    // as the backend is attached instead of ignoring it or creating a player
    // against a half-registered plugin.
    final intentVersion = _playIntentVersion;
    await _backendReady;
    if (_disposed || _closingPlayback) return;
    if (settings?.restrictMutedPlayback == true &&
        (!await _checkMuteRestriction(notifyBlockedRequest: true) ||
            intentVersion != _playIntentVersion)) {
      return;
    }
    _muteResumeVersion = null;
    if (_restoringQueue) {
      // The library is already interactive while its persisted source opens.
      // Keep the last header/row command instead of requiring a second tap.
      _startAfterRestore = (
        tracks: List<Track>.of(tracks),
        root: root,
        index: index,
        shuffle: shuffle,
        playAll: playAll,
      );
      _playRequested = true;
      _broadcast(force: true);
      return;
    }
    if (_loading || _startingTracks) return;
    _startingTracks = true;
    // Publish the selected song before PLAYING can create its notification.
    mediaItem.add(tracks[index].media(root));
    _playRequested = true;
    _sourcePrepared = false;
    _broadcast(force: true);
    final generation = _generation;
    try {
      await _preferencesReady;
      await _modeCommand(() async {
        await setShuffleMode(
          shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
          remember: false,
        );
        if (generation != _generation) return;
        await _applyRepeat(
          shuffle || playAll ? AudioServiceRepeatMode.none : savedRepeatMode,
        );
      });
      if (generation != _generation) return;
      await loadTracks(tracks, root, index: index);
    } finally {
      _startingTracks = false;
      _broadcast(force: true);
    }
  }

  Future<void> loadTracks(
    List<Track> tracks,
    String root, {
    int index = 0,
  }) async {
    if (tracks.isEmpty || _loading || _closingPlayback) return;
    _soundCheck.register(tracks, root, playbackPaths: _playbackPaths);
    if (index < 0 || index >= tracks.length) {
      _error(RangeError.index(index, tracks));
      return;
    }
    final items = tracks.map((t) => t.media(root)).toList();
    final sequence = engine.sequence;
    final loadedQueue = queue.value;
    final reuseSources =
        Platform.isAndroid &&
        _playbackError == null &&
        engine.processingState != ProcessingState.idle &&
        sequence.length == items.length &&
        loadedQueue.length == items.length &&
        items.asMap().entries.every(
          (entry) =>
              loadedQueue[entry.key].id == entry.value.id &&
              (sequence[entry.key].tag as MediaItem?)?.id == entry.value.id,
        );
    final generation = ++_generation;
    _loading = true;
    _sourcePrepared = false;
    // Preserve a mini-player play request made while startup restore is still
    // preparing. A restore with no user input remains paused.
    if (!_startingTracks && !_restoringQueue) _playRequested = true;
    _queueSaveSuspended = false;
    _playbackError = null;
    _broadcast();
    try {
      await _manualCrossfade.cancel();
      _queueTracks
        ..clear()
        ..addEntries(tracks.map((track) => MapEntry(track.id, track)));
      if (reuseSources) {
        // Library rows often select another item in the already loaded queue.
        // Keep that queue and its output alive instead of pausing and reopening
        // every source. An indexed seek also restarts a selected current song.
        await engine.seek(Duration.zero, index: index);
      } else {
        await engine.pause();
        if (generation != _generation) return;
        // MediaKit opens every content URI synchronously and appends fd://
        // playlists one entry at a time. Readable device files can use its
        // single loadlist path, just as the integrated 147 library did.
        final playbackPaths = await _resolvePlaybackPaths([
          items[index].id,
          ...items.indexed
              .where((entry) => entry.$1 != index)
              .map((entry) => entry.$2.id),
        ]);
        if (generation != _generation) return;
        _playbackPaths = playbackPaths;
        _soundCheck.register(tracks, root, playbackPaths: playbackPaths);
        queue.add(items);
        final failure = _loadFailure = Completer<void>();
        // The Android bridge reports a decoder error on its error stream but may
        // leave load() pending. Race the error so the UI can load another track.
        await Future.any<void>([
          engine
              .setAudioSources(
                items
                    .map(
                      (m) => AudioSource.uri(
                        (playbackPaths[m.id] ?? m.id).startsWith('content://')
                            ? Uri.parse(playbackPaths[m.id] ?? m.id)
                            : Uri.file(playbackPaths[m.id] ?? m.id),
                        tag: m,
                      ),
                    )
                    .toList(),
                // Prepare the selected source now, including a paused startup
                // restore. The first play tap must not reload this queue.
                preload: true,
                initialIndex: index,
                initialPosition: _restoreSnapshot == null
                    ? Duration.zero
                    : Duration(milliseconds: _restoreSnapshot!.positionMs),
                shuffleOrder: _queueShuffleOrder = RestoredShuffleOrder(
                  _restoreSnapshot?.shuffleOrder,
                ),
              )
              .then((_) {}),
          failure.future,
        ]).timeout(const Duration(seconds: 20));
      }
      // A replacement may keep both index and duration unchanged. Do not rely
      // on distinct decoder streams to refresh the new track's metadata.
      if (_validIndex(engine.currentIndex) &&
          mediaItem.value != queue.value[engine.currentIndex!]) {
        mediaItem.add(queue.value[engine.currentIndex!]);
      }
      _sourcePrepared =
          generation == _generation &&
          engine.processingState == ProcessingState.ready;
      if (!_restoringQueue &&
          _playRequested &&
          generation == _generation &&
          (settings?.restrictMutedPlayback != true ||
              await _checkMuteRestriction()) &&
          _playRequested &&
          generation == _generation) {
        // The selected source is ready. Start its audio before finishing the
        // queue permutation or writing the snapshot; neither needs silence.
        unawaited(
          engine.play().catchError((Object error) {
            if (generation == _generation) _error(error);
          }),
        );
      }
      if (engine.shuffleModeEnabled && !_restoringQueue) {
        await engine.shuffle();
      }
    } catch (error) {
      if (generation == _generation) _error(error);
      try {
        await engine.stop();
      } catch (_) {
        /* Preserve the source error. */
      }
    } finally {
      _loadFailure = null;
      // A swipe can close playback while the decoder is still loading. Ensure
      // that late completion cannot bring the closed session back to life.
      if (generation != _generation) await _command(engine.stop);
      _loading = false;
      _broadcast();
    }
    if (_playbackError == null && generation == _generation) {
      await _rememberQueue();
    }
  }

  Future<void> _rememberQueue() async {
    if (settings == null ||
        _engine == null ||
        _loading ||
        _movingQueue ||
        _closingPlayback ||
        _restoringQueue ||
        _queueSaveSuspended ||
        engine.processingState == ProcessingState.idle ||
        _playbackError != null ||
        !_validIndex(engine.currentIndex)) {
      return;
    }
    final ids = queue.value.map((item) => item.extras?['trackId']).toList();
    if (ids.any((id) => id is! String) ||
        !validPermutation(engine.shuffleIndices, ids.length)) {
      return;
    }
    try {
      await settings!.setQueueSnapshot(
        PlaybackQueueSnapshot(
          trackIds: ids.cast<String>(),
          shuffleOrder: engine.shuffleIndices,
          index: engine.currentIndex!,
          positionMs: engine.position.inMilliseconds,
          shuffleEnabled: engine.shuffleModeEnabled,
          repeatMode: switch (_manualCrossfade.logicalLoopMode ??
              engine.loopMode) {
            LoopMode.off => AudioServiceRepeatMode.none,
            LoopMode.one => AudioServiceRepeatMode.one,
            LoopMode.all => AudioServiceRepeatMode.all,
          },
        ),
      );
    } catch (_) {
      errors.add('대기열을 저장하지 못했습니다. 저장 공간을 확인해 주세요.');
    }
  }

  void refreshTrackMetadata(Track track, String root) {
    _soundCheck.invalidate(track, root);
    if (_queueTracks.containsKey(track.id)) _queueTracks[track.id] = track;
    if (Platform.isAndroid && _engine != null) {
      unawaited(JustAudioMediaKit.refreshSoundCheck());
    }
    final List<MediaItem> currentQueue = queue.value;
    bool changed = false;
    final List<MediaItem> updatedQueue = currentQueue.map((MediaItem item) {
      if (item.extras?['trackId'] != track.id) return item;
      changed = true;
      final MediaItem updated = track.media(root);
      return updated.duration == null && item.duration != null
          ? updated.copyWith(duration: item.duration)
          : updated;
    }).toList();
    if (!changed) return;
    queue.add(updatedQueue);
    final String? currentId = mediaItem.value?.extras?['trackId'] as String?;
    final int index = updatedQueue.indexWhere(
      (MediaItem item) => item.extras?['trackId'] == currentId,
    );
    if (index >= 0) mediaItem.add(updatedQueue[index]);
  }

  /// Prepare the saved source and cursor paused before showing playback UI.
  Future<void> restoreQueue(List<Track> libraryTracks, String root) async {
    final saved = settings?.queueSnapshot;
    if (saved == null ||
        queue.value.isNotEmpty ||
        _startingTracks ||
        _loading) {
      return;
    }
    final byId = {for (final track in libraryTracks) track.id: track};
    final snapshot = saved.retaining(byId.keys.toSet());
    if (snapshot == null) {
      await settings?.setQueueSnapshot(null);
      return;
    }
    _restoringQueue = true;
    _restoreSnapshot = snapshot;
    final restoredTracks = snapshot.trackIds.map((id) => byId[id]!).toList();
    // Cached metadata is enough to paint and operate the mini-player. Native
    // source preparation continues below without blocking the library screen.
    final restoredItems = restoredTracks
        .map((track) => track.media(root))
        .toList();
    queue.add(restoredItems);
    mediaItem.add(restoredItems[snapshot.index]);
    _broadcast(force: true);
    ({List<Track> tracks, String root, int index, bool shuffle, bool playAll})?
    deferred;
    var resumePreparedSource = false;
    try {
      await _preferencesReady;
      await _modeCommand(() async {
        // Restore the modes belonging to this queue, not the last explicit
        // toggle preferences. A header shuffle/play command is temporary but
        // must survive restarting this same queue.
        _savedRepeat = settings?.repeatMode ?? AudioServiceRepeatMode.none;
        await _applyRepeat(snapshot.repeatMode ?? savedRepeatMode);
        await engine.setShuffleModeEnabled(
          snapshot.shuffleEnabled ?? settings?.shuffleEnabled == true,
        );
      });
      await loadTracks(restoredTracks, root, index: snapshot.index);
    } finally {
      deferred = _startAfterRestore;
      _startAfterRestore = null;
      resumePreparedSource =
          deferred == null &&
          _playRequested &&
          _sourcePrepared &&
          _playbackError == null;
      _restoringQueue = false;
      _restoreSnapshot = null;
    }
    if (deferred != null) {
      await startTracks(
        deferred.tracks,
        deferred.root,
        index: deferred.index,
        shuffle: deferred.shuffle,
        playAll: deferred.playAll,
      );
      return;
    }
    if (resumePreparedSource &&
        (settings?.restrictMutedPlayback != true ||
            await _checkMuteRestriction()) &&
        _playRequested) {
      // One mini-player tap during loading resumes the prepared engine.
      await _command(engine.play);
    }
    await _rememberQueue();
  }

  Future<void> _command(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      _error(error);
    }
  }

  @override
  Future<void> play() => _play();

  Future<void> _play({int? muteVersion}) async {
    // A quick return to the app must resume after native resource release,
    // rather than dropping the first tap or racing the old decoder teardown.
    final pendingStop = _stopWork;
    if (pendingStop != null) await pendingStop;
    if (_closingPlayback || queue.value.isEmpty || _playbackError != null) {
      return;
    }
    final intentVersion = _playIntentVersion;
    if (settings?.restrictMutedPlayback == true &&
        (!await _checkMuteRestriction(
              notifyBlockedRequest: muteVersion == null,
            ) ||
            intentVersion != _playIntentVersion)) {
      return;
    }
    if (muteVersion != null &&
        (muteVersion != _muteResumeVersion ||
            settings?.restrictMutedPlayback != true ||
            settings?.resumeOnUnmute != true)) {
      return;
    }
    if (_disposed || _closingPlayback) return;
    _listenForMediaVolume();
    _muteResumeVersion = null;
    _playRequested = true;
    _broadcast(force: true);
    // Defer only until decoding is prepared. A later snapshot write must not
    // hold a user's play request for an already prepared source.
    if ((_loading || _startingTracks) && !_sourcePrepared) return;
    _queueSaveSuspended = false;
    _manualCrossfade.resume();
    await _command(() async {
      if (engine.processingState == ProcessingState.completed) {
        await engine.seek(Duration.zero, index: engine.currentIndex);
      }
      if (_playRequested) await engine.play();
    });
  }

  @override
  Future<void> pause() => _pause();

  Future<void> _pause({bool muted = false}) async {
    _playIntentVersion++;
    _muteResumeVersion =
        muted &&
            _playRequested &&
            _engine?.processingState != ProcessingState.completed
        ? _playIntentVersion
        : null;
    _playRequested = false;
    _broadcast(force: true);
    await _command(() async {
      await _manualCrossfade.pause();
      await engine.pause();
    });
    await _rememberQueue();
  }

  @override
  Future<void> seek(Duration position) async {
    if (!_loading) {
      await _command(() async {
        await _manualCrossfade.cancel();
        await engine.seek(position);
      });
      _broadcast(force: true);
      await _rememberQueue();
    }
  }

  /// Move a queued item to its final zero-based index without restarting audio.
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (_loading ||
        !_validIndex(oldIndex) ||
        newIndex < 0 ||
        newIndex >= queue.value.length) {
      return;
    }
    final target = newIndex;
    if (target == oldIndex) return;
    _loading = true;
    _movingQueue = true;
    _broadcast();
    try {
      await _manualCrossfade.cancel();
      if (engine.shuffleModeEnabled && _queueShuffleOrder != null) {
        final order = List<int>.of(engine.effectiveIndices);
        final from = order.indexOf(oldIndex);
        final to = order.indexOf(target);
        order.insert(to, order.removeAt(from));
        _queueShuffleOrder!.restoreNext(order);
        await engine.shuffle();
        queue.add(List.of(queue.value));
      } else {
        await engine
            .moveAudioSource(oldIndex, target)
            .timeout(const Duration(seconds: 20));
      }
      // Preserve decoder-updated durations rather than replacing them with
      // the source's original tags, which may have no duration yet.
      final metadata = {for (final item in queue.value) item.id: item};
      final items = engine.sequence.map((source) {
        final tag = source.tag as MediaItem;
        return metadata[tag.id] ?? tag;
      }).toList();
      queue.add(items);
      if (_validIndex(engine.currentIndex)) {
        mediaItem.add(items[engine.currentIndex!]);
      }
    } catch (error) {
      _error(error);
    } finally {
      _movingQueue = false;
      _loading = false;
      _broadcast();
      await _rememberQueue();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (!_loading && _validIndex(index)) {
      await _command(() async {
        await _manualCrossfade.cancel();
        await engine.seek(Duration.zero, index: index);
      });
    }
  }

  @override
  Future<void> skipToNext() async {
    if (!_loading && engine.hasNext) {
      await _command(() async {
        await _manualCrossfade.cancel();
        await engine.seekToNext();
      });
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_loading) return;
    await _command(() async {
      await _manualCrossfade.cancel();
      if (engine.position > const Duration(seconds: 3)) {
        await engine.seek(Duration.zero);
      } else if (engine.hasPrevious) {
        await engine.seekToPrevious();
      }
    });
  }

  @override
  Future<void> setShuffleMode(
    AudioServiceShuffleMode shuffleMode, {
    bool remember = true,
  }) => (remember ? _modeCommand : _command)(() async {
    await _preferencesReady;
    await _manualCrossfade.cancel();
    final enabled = shuffleMode != AudioServiceShuffleMode.none;
    if (enabled && !engine.shuffleModeEnabled && !_startingTracks) {
      await engine.shuffle();
    }
    if (engine.shuffleModeEnabled != enabled) {
      await engine.setShuffleModeEnabled(enabled);
    }
    _broadcast(force: true);
    if (remember) {
      try {
        await settings?.setShuffleEnabled(enabled);
      } catch (_) {
        errors.add('셔플 상태를 저장하지 못했습니다. 저장 공간을 확인해 주세요.');
      }
      await _rememberQueue();
    }
  });

  Future<void> _modeCommand(Future<void> Function() action) {
    final next = _modeCommands.then((_) => _command(action));
    _modeCommands = next;
    return next;
  }

  Future<void> _applyRepeat(AudioServiceRepeatMode mode) async {
    await _manualCrossfade.cancel();
    final loop = switch (mode) {
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => LoopMode.all,
      _ => LoopMode.off,
    };
    if (engine.loopMode != loop) await engine.setLoopMode(loop);
    _broadcast(force: true);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    await _preferencesReady;
    await _modeCommand(() async {
      await _applyRepeat(repeatMode);
      _savedRepeat = switch (engine.loopMode) {
        LoopMode.off => AudioServiceRepeatMode.none,
        LoopMode.one => AudioServiceRepeatMode.one,
        LoopMode.all => AudioServiceRepeatMode.all,
      };
      try {
        await settings?.setRepeatMode(_savedRepeat);
      } catch (_) {
        // A preference save failure must not stop the current audio stream.
        errors.add('반복 상태를 저장하지 못했습니다. 저장 공간을 확인해 주세요.');
      }
      await _rememberQueue();
    });
  }

  /// Close the current session without changing imported files or preferences.
  Future<void> closePlayback() async {
    if (_closingPlayback) return;
    _closingPlayback = true;
    // Empty metadata first so decoder index/duration callbacks cannot restore
    // the card while the native output is stopping.
    queue.add(const <MediaItem>[]);
    mediaItem.add(null);
    try {
      try {
        await settings?.setQueueSnapshot(null);
      } catch (_) {
        errors.add('닫힌 대기열을 저장하지 못했습니다. 저장 공간을 확인해 주세요.');
      }
      await stop();
    } finally {
      _closingPlayback = false;
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    // Android also sends this when the actual activity connection is removed.
    // Home/app switching and configuration changes do not use that callback.
    if (_playRequested ||
        _engine?.playing == true ||
        _loading ||
        _startingTracks ||
        _restoringQueue) {
      return;
    }
    await stop();
  }

  @override
  Future<void> stop() => _stopWork ??= _stopAndRememberQueue().whenComplete(
    () => _stopWork = null,
  );

  Future<void> _stopAndRememberQueue() async {
    _muteResumeVersion = null;
    _playIntentVersion++;
    _generation++;
    _playRequested = false;
    _sourcePrepared = false;
    final current = _engine;
    // Silence immediately; finish writing the paused cursor before publishing
    // idle lets Android destroy the service and its Flutter engine.
    if (current != null) {
      await _command(() async {
        await _manualCrossfade.pause();
        await current.pause();
      });
    }
    await _rememberQueue();
    // Deactivating just_audio can emit cached index/order/position changes
    // after stop() has returned. Keep those callbacks from replacing the last
    // playable queue snapshot until playback is explicitly loaded or resumed.
    _queueSaveSuspended = true;
    await _command(() async {
      await _manualCrossfade.cancel();
      // just_audio.stop deactivates/disposes MediaKit's native player while
      // retaining the Dart source/cursor for a later play or saved restoration.
      await current?.stop();
    });
    if (Platform.isAndroid) {
      try {
        await (await AudioSession.instance).setActive(false);
      } catch (_) {
        // A missing platform session must not prevent service shutdown.
      }
    }
    await super.stop();
  }
}
