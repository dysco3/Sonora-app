import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';

import 'src/set_property.dart';
import 'src/source_volume.dart';

/// An [AudioPlayerPlatform] which wraps `package:media_kit`'s [Player]
class MediaKitPlayer extends AudioPlayerPlatform {
  static const kErrorCode = 1;

  /// `package:media_kit`'s [Player]
  late final Player _player;
  late final SourceVolume _sourceVolume;
  void Function()? _removeSourceLoadHook;
  final Map<String, String> _sourceUris = {};

  Future<void> _prepareSourceVolume(String nativeSource) =>
      _sourceVolume.prepare(
        _sourceUris[nativeSource] ?? '',
      );

  Future<void> refreshSoundCheck() => _sourceVolume.refresh();

  /// The subscriptions that have to be disposed
  late final List<StreamSubscription> _streamSubscriptions;

  final _readyCompleter = Completer<void>();

  /// Completes when the player is ready
  Future<void> ready() => _readyCompleter.future;

  Future<void> _configure() async {
    try {
      await configurePlaybackCache(_player);
      if (JustAudioMediaKit.prefetchPlaylist) {
        await setProperty(_player, 'prefetch-playlist', 'yes');
      }
      _readyCompleter.complete();
    } catch (error, stack) {
      _readyCompleter.completeError(error, stack);
    }
  }

  static final _logger = Logger('MediaKitPlayer');

  final _eventController = StreamController<PlaybackEventMessage>.broadcast();
  final _dataController = StreamController<PlayerDataMessage>.broadcast();

  ProcessingStateMessage _processingState = ProcessingStateMessage.idle;
  Duration _bufferedPosition = Duration.zero;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  bool _mediaOpened = false;
  int? _errorCode;
  String? _errorMessage;
  Completer<Duration?>? _loadCompleter;
  final Duration packetRecoveryTimeout;
  final Duration packetRecoveryObservationWindow;
  Timer? _packetRecoveryTimer;
  String? _packetError;
  double? _packetOutputPts;
  Duration? _packetPosition;
  int _packetRecoveryGeneration = 0;
  int _packetRecoveryDeadlineMs = 0;
  bool _packetRecoveryProbePending = false;

  /// The index that's currently playing
  int _currentIndex = 0;
  List<AudioSourceMessage> _sources = [];
  final List<String> _nativeSourceIds = [];
  String? _activeSourceId;
  List<int> _shuffleOrder = [];
  bool _shuffling = false;
  bool _reordering = false;
  static const _sourceId = 'sonoraSourceId';

  List<int> _validatedOrder(List<int> order) =>
      order.length == _sources.length &&
              order.toSet().length == _sources.length &&
              order.every((i) => i >= 0 && i < _sources.length)
          ? List.of(order)
          : List.generate(_sources.length, (i) => i);

  int _sourceIndex(int nativeIndex) {
    final id = nativeIndex >= 0 && nativeIndex < _nativeSourceIds.length
        ? _nativeSourceIds[nativeIndex]
        : null;
    return _sources.indexWhere((source) => source.id == id);
  }

  int _nativeIndex(int index) => _nativeSourceIds.indexOf(_sources[index].id);

  /// Keep the native order identical to just_audio's permutation. mpv's own
  /// random shuffle would disagree with Dart's next/previous and metadata.
  Future<void> _syncOrder() async {
    if (!_mediaOpened || _sources.isEmpty) return;
    final order = _shuffling
        ? _validatedOrder(_shuffleOrder)
        : List.generate(_sources.length, (i) => i);
    final currentId = _activeSourceId;
    _reordering = true;
    try {
      final working = List<String>.of(_nativeSourceIds);
      final moves = <(int, int)>[];
      for (var target = 0; target < order.length; target++) {
        final from = working.indexOf(_sources[order[target]].id);
        if (from < 0) throw StateError('Missing native queue source');
        if (from != target) {
          working.insert(target, working.removeAt(from));
          moves.add((from, from > target ? target : target + 1));
        }
      }
      if (moves.isNotEmpty) {
        final mediaById = {
          for (final media in _player.state.playlist.medias)
            (media.extras?[_sourceId]): media,
        };
        final ordered = working.map((id) => mediaById[id]!).toList();
        if (!await reorderNativePlaylist(_player, moves, ordered)) {
          for (final move in moves) {
            await _player.move(move.$1, move.$2);
          }
        }
        _nativeSourceIds
          ..clear()
          ..addAll(working);
      }
      final index = _sources.indexWhere((source) => source.id == currentId);
      if (index >= 0) _currentIndex = index;
    } finally {
      _reordering = false;
    }
    _updatePlaybackEvent();
  }

  final Future<({bool active, double? audioPts})?> Function()?
      _nativePlaybackProbe;
  final _nativeProbeClock = Stopwatch()..start();
  bool _nativeProbePending = false;
  int _nativeProbeAtMs = -250;
  int _nativeReadinessRevision = 0;
  double? _nativeOutputPts;

  void _invalidateNativeReadiness() {
    _nativeReadinessRevision++;
    _nativeOutputPts = null;
    _nativeProbeAtMs = -250;
  }

  /// [LoadRequest.initialPosition] or [seek] request before [Player.play] was called and/or finished loading.
  Duration? _setPosition;

  Media? get _currentMedia {
    var medias = _player.state.playlist.medias;
    final index = _player.state.playlist.index;
    if (index < 0 || index >= medias.length) return null;
    return medias[index];
  }

  // An injected backend is already configured; used to replay native event
  // ordering in regression tests without creating a second mpv instance.
  MediaKitPlayer(
    super.id, {
    Player? backend,
    this.packetRecoveryTimeout = const Duration(seconds: 3),
    this.packetRecoveryObservationWindow = const Duration(milliseconds: 1500),
    Future<({bool active, double? audioPts})?> Function()? nativePlaybackProbe,
  }) : _nativePlaybackProbe = nativePlaybackProbe {
    _player = backend ??
        Player(
          configuration: PlayerConfiguration(
            // Neutral pitch/speed must not add scaletempo before float conversion.
            pitch: !Platform.isAndroid && JustAudioMediaKit.pitch,
            protocolWhitelist: JustAudioMediaKit.protocolWhitelist,
            title: JustAudioMediaKit.title,
            bufferSize: JustAudioMediaKit.bufferSize,
            logLevel: JustAudioMediaKit.mpvLogLevel,
            ready: () => unawaited(_configure()),
          ),
        );
    if (backend != null) _readyCompleter.complete();
    _sourceVolume = SourceVolume(
      resolveGain: (source) async =>
          await JustAudioMediaKit.soundCheckGainResolver?.call(source) ?? 1,
      writeVolume: (volume) => writeSourceVolume(_player, volume),
    );
    if (Platform.isAndroid) {
      _removeSourceLoadHook =
          installSourceLoadHook(_player, _prepareSourceVolume);
    }

    _streamSubscriptions = [
      _player.stream.duration.listen((duration) {
        if (_currentMedia?.extras?['overrideDuration'] != null) return;

        if (_setPosition != null && duration.inSeconds > 0) {
          unawaited(_player.seek(_setPosition!));
          _setPosition = null;
        }
        _updateDuration(duration);
        _updatePlaybackEvent();
      }),
      _player.stream.position.listen((position) {
        _position = position;
        final start = _currentMedia?.start;
        if (start != null) _position -= start;
        if (_position < Duration.zero) _position = Duration.zero;
        _updatePlaybackEvent();
      }),
      _player.stream.buffering.listen((isBuffering) {
        if (isBuffering &&
            _processingState != ProcessingStateMessage.buffering) {
          _invalidateNativeReadiness();
        }
        final start = _currentMedia?.start;
        if (!isBuffering && start != null && _bufferedPosition <= start) {
          // Not ready yet, will be triggered by _player.stream.buffer
          return;
        }
        if (_processingState == ProcessingStateMessage.loading) {
          if (!isBuffering && _mediaOpened) {
            _processingState = ProcessingStateMessage.ready;
            if (_loadCompleter?.isCompleted != true) {
              _loadCompleter?.complete(_duration);
            }
          }
        } else if (_processingState != ProcessingStateMessage.completed ||
            isBuffering) {
          _processingState = isBuffering
              ? ProcessingStateMessage.buffering
              : ProcessingStateMessage.ready;
          if (_duration == null) {
            _updateDuration(_player.state.duration);
          }
        }
        _errorCode = null;
        _errorMessage = null;
        _updatePlaybackEvent();
      }),
      _player.stream.buffer.listen((buffer) {
        _bufferedPosition = buffer;
        // Detect ready for clipping audio source
        final start = _currentMedia?.start;
        if (!_player.state.buffering &&
            _mediaOpened &&
            start != null &&
            _bufferedPosition > start) {
          _processingState = ProcessingStateMessage.ready;
          if (_loadCompleter?.isCompleted != true) {
            _loadCompleter?.complete(_duration);
          }
        }
        _updatePlaybackEvent();
      }),
      _player.stream.volume.listen((volume) {
        _dataController.add(PlayerDataMessage(volume: _sourceVolume.requested));
      }),
      _player.stream.completed.listen((completed) {
        if (completed &&
            _packetError != null &&
            _player.state.audioParams.format == null) {
          _failPlayback('${_packetError!} No audio could be decoded.');
          return;
        }
        if (completed) _clearPacketRecovery();
        _bufferedPosition = _position = Duration.zero;
        if (completed &&
            // is at the end of the [Playlist]
            _player.state.playlist.index ==
                _player.state.playlist.medias.length - 1 &&
            // is not looping (technically this shouldn't be fired if the player is looping)
            _player.state.playlistMode == PlaylistMode.none) {
          _processingState = ProcessingStateMessage.completed;
        }
        _errorCode = null;
        _errorMessage = null;

        _updatePlaybackEvent();
      }),
      _player.stream.error.listen((error) {
        // mpv's lavc decoder logs this for a rejected packet and continues
        // decoding subsequent packets. Publishing idle here disposes mpv.
        if (error.trim() == 'Error decoding audio.' && _errorCode == null) {
          _watchPacketRecovery(error);
          return;
        }
        final errorUri = RegExp(r'Failed to open (.*)\.').firstMatch(error)?[1];
        if (errorUri == null || errorUri == _currentMedia?.uri) {
          _failPlayback(error);
        }
        _logger.severe('ERROR OCCURRED: $error');
      }),
      _player.stream.playlist.listen((playlist) {
        if (_reordering) return;
        // mpv emits index -1 while replacing a playlist or rejecting a file.
        // just_audio indexes its own sequence using this event, so a sentinel
        // must never cross the platform boundary.
        final mapped =
            playlist.index >= 0 && playlist.index < playlist.medias.length
                ? _sourceIndex(playlist.index)
                : -1;
        final index = mapped >= 0 ? mapped : 0;
        if (mapped >= 0) _activeSourceId = _sources[mapped].id;
        if (_currentIndex != index) {
          _clearPacketRecovery();
          _invalidateNativeReadiness();
          _bufferedPosition = _position = Duration.zero;
          _currentIndex = index;
          _duration = _currentMedia?.extras?['overrideDuration'];
        }
        _updatePlaybackEvent();
      }),
      _player.stream.playlistMode.listen((playlistMode) {
        _dataController.add(
          PlayerDataMessage(loopMode: _playlistModeToLoopMode(playlistMode)),
        );
      }),
      _player.stream.pitch.listen((pitch) {
        _dataController.add(PlayerDataMessage(pitch: pitch));
      }),
      _player.stream.rate.listen((rate) {
        _dataController.add(PlayerDataMessage(speed: rate));
      }),
      _player.stream.log.listen((event) {
        // ignore: avoid_print
        print("MPV: [${event.level}] ${event.prefix}: ${event.text}");
      }),
    ];
  }

  void _failPlayback(String error) {
    _clearPacketRecovery();
    _processingState = ProcessingStateMessage.idle;
    _errorCode = kErrorCode;
    _errorMessage = error;
    final pending = _loadCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
          PlatformException(code: '$kErrorCode', message: error));
    }
    _updatePlaybackEvent();
  }

  void _clearPacketRecovery() {
    _packetRecoveryGeneration++;
    _packetRecoveryTimer?.cancel();
    _packetRecoveryTimer = null;
    _packetError = null;
    _packetOutputPts = null;
    _packetPosition = null;
  }

  void _watchPacketRecovery(String error) {
    _logger
        .warning('Audio packet rejected; waiting for decoder recovery: $error');
    if (_packetError == null) {
      _packetError = error;
      _packetRecoveryDeadlineMs = _nativeProbeClock.elapsedMilliseconds +
          packetRecoveryTimeout.inMilliseconds;
    }
    _packetRecoveryTimer ??= Timer.periodic(const Duration(milliseconds: 150),
        (_) => unawaited(_checkPacketRecovery()));
  }

  Future<void> _checkPacketRecovery() async {
    if (_packetRecoveryProbePending || _packetError == null) return;
    if (_processingState == ProcessingStateMessage.completed) {
      _clearPacketRecovery();
      return;
    }
    if (!_playing && _loadCompleter?.isCompleted == true) {
      _packetRecoveryTimer?.cancel();
      _packetRecoveryTimer = null;
      return;
    }
    final generation = _packetRecoveryGeneration;
    _packetRecoveryProbePending = true;
    try {
      final snapshot =
          await (_nativePlaybackProbe?.call() ?? readNativePlayback(_player));
      if (generation != _packetRecoveryGeneration || _packetError == null) {
        return;
      }
      final pts = snapshot?.audioPts;
      final previousPts = _packetOutputPts;
      final previousPosition = _packetPosition;
      _packetPosition = _position;
      // Old decoded PCM can continue playing briefly after a decoder failure.
      // Observe beyond the configured 1s PCM + 500ms output buffers before
      // treating output progress as proof that decoding actually recovered.
      final observedLongEnough = _nativeProbeClock.elapsedMilliseconds -
              (_packetRecoveryDeadlineMs -
                  packetRecoveryTimeout.inMilliseconds) >=
          packetRecoveryObservationWindow.inMilliseconds;
      if (snapshot?.active == true && pts != null && pts.isFinite) {
        _packetOutputPts = pts;
        if (observedLongEnough &&
            previousPts != null &&
            pts - previousPts >= .025) {
          _logger.fine(
              'Audio packet recovery confirmed: audioPts=$previousPts->$pts');
          _clearPacketRecovery();
          return;
        }
      } else if (_player.platform is! NativePlayer &&
          snapshot == null &&
          observedLongEnough &&
          previousPosition != null &&
          _position - previousPosition >= const Duration(milliseconds: 25) &&
          _player.state.playing &&
          !_player.state.buffering) {
        // Other MediaKit backends can expose native progress through streams.
        _clearPacketRecovery();
        return;
      }
      if (_nativeProbeClock.elapsedMilliseconds >= _packetRecoveryDeadlineMs) {
        _failPlayback('${_packetError!} Playback did not recover.');
      }
    } catch (error) {
      if (generation == _packetRecoveryGeneration &&
          _packetError != null &&
          _nativeProbeClock.elapsedMilliseconds >= _packetRecoveryDeadlineMs) {
        _failPlayback('${_packetError!} Playback did not recover.');
      }
    } finally {
      _packetRecoveryProbePending = false;
    }
  }

  void _updateDuration(Duration duration) {
    final start = _currentMedia?.start;
    final end = _currentMedia?.end;
    if (end != null) duration = end;
    if (start != null) duration -= start;
    _duration = duration;
  }

  PlaylistMode _loopModeToPlaylistMode(LoopModeMessage loopMode) {
    return switch (loopMode) {
      LoopModeMessage.off => PlaylistMode.none,
      LoopModeMessage.one => PlaylistMode.single,
      LoopModeMessage.all => PlaylistMode.loop,
    };
  }

  LoopModeMessage _playlistModeToLoopMode(PlaylistMode playlistMode) {
    return switch (playlistMode) {
      PlaylistMode.none => LoopModeMessage.off,
      PlaylistMode.single => LoopModeMessage.one,
      PlaylistMode.loop => LoopModeMessage.all,
    };
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _eventController.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      _dataController.stream;

  void _reconcileReadiness() {
    if (!_mediaOpened ||
        _errorCode != null ||
        (_processingState != ProcessingStateMessage.loading &&
            _processingState != ProcessingStateMessage.buffering)) {
      return;
    }
    // The buffering=false event can arrive before open() returns, or be
    // coalesced while another stream delivers progress. The backend snapshot
    // can also become stale; verify native audio output in that case.
    final native = _player.state;
    final media = _currentMedia;
    if (media == null) return;
    if (native.buffering) {
      unawaited(_checkNativeOutputReadiness());
      return;
    }
    final start = media.start;
    if (start != null && _bufferedPosition <= start) return;
    // open() submits a command, not necessarily a decoded file. Do not treat
    // its initial zero/empty state as ready before the source is identified.
    if (native.duration <= Duration.zero && native.audioParams.format == null) {
      return;
    }
    if (_duration == null || _duration! <= Duration.zero) {
      _updateDuration(native.duration);
    }
    final previous = _processingState;
    _processingState = ProcessingStateMessage.ready;
    final pending = _loadCompleter;
    if (pending != null && !pending.isCompleted) pending.complete(_duration);
    _logger.fine('ready sync: previous=$previous nativeBuffering=false '
        'positionMs=${_position.inMilliseconds}');
  }

  /// Recover a stale wrapper flag only after two native output observations.
  /// Queries run only while loading/buffering and never change the audio stream.
  Future<void> _checkNativeOutputReadiness() async {
    if (_nativeProbePending ||
        !_mediaOpened ||
        _errorCode != null ||
        !_player.state.playing ||
        _nativeProbeClock.elapsedMilliseconds - _nativeProbeAtMs < 250) {
      return;
    }
    final media = _currentMedia;
    if (media == null ||
        (_player.state.duration <= Duration.zero &&
            _player.state.audioParams.format == null)) {
      return;
    }
    final start = media.start;
    if (start != null && _bufferedPosition <= start) return;
    final revision = _nativeReadinessRevision;
    _nativeProbePending = true;
    _nativeProbeAtMs = _nativeProbeClock.elapsedMilliseconds;
    try {
      final snapshot =
          await (_nativePlaybackProbe?.call() ?? readNativePlayback(_player));
      if (revision != _nativeReadinessRevision ||
          !_mediaOpened ||
          !_player.state.playing ||
          _errorCode != null ||
          media.uri != _currentMedia?.uri ||
          (_processingState != ProcessingStateMessage.loading &&
              _processingState != ProcessingStateMessage.buffering)) {
        return;
      }
      final pts = snapshot?.audioPts;
      if (snapshot?.active != true || pts == null || !pts.isFinite || pts < 0) {
        _nativeOutputPts = null;
        return;
      }
      final previousPts = _nativeOutputPts;
      _nativeOutputPts = pts;
      // audio-pts follows audio submitted to the output, not the UI clock.
      if (previousPts == null || pts - previousPts < .025) return;
      final previous = _processingState;
      if (_duration == null || _duration! <= Duration.zero) {
        _updateDuration(_player.state.duration);
      }
      _processingState = ProcessingStateMessage.ready;
      final pending = _loadCompleter;
      if (pending != null && !pending.isCompleted) pending.complete(_duration);
      _logger.fine(
          'native output ready: previous=$previous wrapperBuffering=${_player.state.buffering} audioPts=$previousPts->$pts');
      _updatePlaybackEvent();
    } catch (error) {
      // Missing properties or disposal cannot turn a failed source into ready.
      _nativeOutputPts = null;
      _logger.fine('native readiness probe unavailable: $error');
    } finally {
      _nativeProbePending = false;
    }
  }

  /// Updates the playback event
  void _updatePlaybackEvent() {
    _reconcileReadiness();
    _eventController.add(
      PlaybackEventMessage(
        processingState: _processingState,
        updateTime: DateTime.now(),
        updatePosition: _position,
        bufferedPosition: _bufferedPosition,
        duration: _duration,
        icyMetadata: null,
        currentIndex: _currentIndex,
        androidAudioSessionId: null,
        errorCode: _errorCode,
        errorMessage: _errorMessage,
      ),
    );
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _clearPacketRecovery();
    _sourceUris.clear();
    _logger.finest('load(${request.toMap()})');
    _invalidateNativeReadiness();
    _mediaOpened = false;
    _loadCompleter = Completer();
    // A native error may arrive during open(), before load() awaits this future.
    // Attach an error observer immediately; the await below still receives it.
    _loadCompleter!.future.ignore();
    _currentIndex = request.initialIndex ?? 0;
    _bufferedPosition = Duration.zero;
    _position = Duration.zero;
    _duration = null;
    _processingState = ProcessingStateMessage.loading;
    _errorCode = null;
    _errorMessage = null;
    _updatePlaybackEvent();

    if (request.audioSourceMessage is ConcatenatingAudioSourceMessage) {
      final audioSource =
          request.audioSourceMessage as ConcatenatingAudioSourceMessage;
      _sources = List.of(audioSource.children);
      _shuffleOrder = _validatedOrder(audioSource.shuffleOrder);
      final order =
          _shuffling ? _shuffleOrder : List.generate(_sources.length, (i) => i);
      _nativeSourceIds
        ..clear()
        ..addAll(order.map((i) => _sources[i].id));
      _activeSourceId = _sources[_currentIndex].id;
      final playable = Playlist(
        order.map((i) => _convertAudioSourceIntoMediaKit(_sources[i])).toList(),
        index: order.indexOf(_currentIndex),
      );

      await _player.open(playable, play: _playing);
    } else {
      _sources = [request.audioSourceMessage];
      _shuffleOrder = [0];
      _nativeSourceIds
        ..clear()
        ..add(request.audioSourceMessage.id);
      _activeSourceId = request.audioSourceMessage.id;
      final playable = _convertAudioSourceIntoMediaKit(
        request.audioSourceMessage,
      );
      _logger.finest('playable is ${playable.toString()}');
      await _player.open(playable, play: _playing);
    }
    _mediaOpened = true;

    if (request.initialPosition != null) {
      _setPosition = _position = request.initialPosition!;
      // The duration event can also precede open completion. Apply a pending
      // non-zero start now in that case instead of waiting for another event.
      // Opening already starts at zero; do not add a redundant native seek.
      if (_player.state.duration > Duration.zero) {
        final position = _setPosition!;
        _setPosition = null;
        if (position > Duration.zero) await _player.seek(position);
      }
    }

    _updatePlaybackEvent();
    final duration = await _loadCompleter?.future;
    return LoadResponse(duration: duration);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    _playing = true;
    if (_packetError != null && _packetRecoveryTimer == null) {
      _packetRecoveryDeadlineMs = _nativeProbeClock.elapsedMilliseconds +
          packetRecoveryTimeout.inMilliseconds;
      _watchPacketRecovery(_packetError!);
    }
    if (_mediaOpened) {
      await _player.play();
    }
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    _playing = false;
    if (_mediaOpened) {
      await _player.pause();
    }
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) {
    return _sourceVolume
        .setRequested(request.volume)
        .then((value) => SetVolumeResponse());
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) {
    return _player.setRate(request.speed).then((_) => SetSpeedResponse());
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) {
    if (Platform.isAndroid && request.pitch == 1.0) {
      return Future.value(SetPitchResponse());
    }
    return _player.setPitch(request.pitch).then((_) => SetPitchResponse());
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _player.setPlaylistMode(_loopModeToPlaylistMode(request.loopMode));
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async {
    final shuffling = request.shuffleMode != ShuffleModeMessage.none;
    _shuffling = shuffling;
    await _syncOrder();

    _dataController.add(
      PlayerDataMessage(
        shuffleMode:
            shuffling ? ShuffleModeMessage.all : ShuffleModeMessage.none,
      ),
    );
    return SetShuffleModeResponse();
  }

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
      SetShuffleOrderRequest request) async {
    final source = request.audioSourceMessage;
    if (source is ConcatenatingAudioSourceMessage) {
      _shuffleOrder = _validatedOrder(source.shuffleOrder);
      if (_shuffling) await _syncOrder();
    }
    return SetShuffleOrderResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    _clearPacketRecovery();
    _logger.finest('seek(${request.toMap()})');
    _invalidateNativeReadiness();
    if (request.index != null) {
      _setPosition = null;
      final index = _nativeIndex(request.index!);
      if (index < 0) throw RangeError.index(request.index!, _sources);
      await _player.jump(index);
      if (!_playing) await _player.pause();
    }

    final position = request.position;
    if (position != null) {
      _position = position;

      final start = _currentMedia?.start;
      var nativePosition = position;
      if (start != null) nativePosition += start;
      if (request.index != null && nativePosition == Duration.zero) {
        // jump already opens the selected entry at its beginning. An immediate
        // second seek can reach mpv before that entry is loaded and fail.
      } else if (_player.state.duration.inSeconds > 0) {
        await _player.seek(nativePosition);
      } else {
        _setPosition = nativePosition;
      }
    } else {
      _position = Duration.zero;
    }

    // reset position on seek
    _updatePlaybackEvent();
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    // _logger.fine('concatenatingInsertAll(${request.toMap()})');
    _sources.insertAll(request.index, request.children);
    for (final source in request.children) {
      _nativeSourceIds.add(source.id);
      await _player.add(_convertAudioSourceIntoMediaKit(source));
    }
    _shuffleOrder = _validatedOrder(request.shuffleOrder);
    await _syncOrder();

    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    for (var i = request.endIndex - 1; i >= request.startIndex; i--) {
      final nativeIndex = _nativeIndex(i);
      _nativeSourceIds.removeAt(nativeIndex);
      await _player.remove(nativeIndex);
    }
    _sources.removeRange(request.startIndex, request.endIndex);
    _shuffleOrder = _validatedOrder(request.shuffleOrder);
    await _syncOrder();

    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
    ConcatenatingMoveRequest request,
  ) async {
    final source = _sources.removeAt(request.currentIndex);
    _sources.insert(request.newIndex, source);
    _shuffleOrder = _validatedOrder(request.shuffleOrder);
    await _syncOrder();
    return ConcatenatingMoveResponse();
  }

  /// Release the resources used by this player.
  Future<void> release() async {
    _removeSourceLoadHook?.call();
    _sourceVolume.dispose();
    _clearPacketRecovery();
    _logger.info('releasing player resources');
    _invalidateNativeReadiness();
    _mediaOpened = false;
    await _player.dispose();
    // cancel all stream subscriptions
    for (final StreamSubscription subscription in _streamSubscriptions) {
      unawaited(subscription.cancel());
    }
    _streamSubscriptions.clear();
  }

  /// Converts an [AudioSourceMessage] into a [Media] for playback
  Media _convertAudioSourceIntoMediaKit(AudioSourceMessage audioSource) {
    switch (audioSource) {
      case final UriAudioSourceMessage uriSource:
        final media = Media(uriSource.uri,
            httpHeaders: audioSource.headers,
            extras: {_sourceId: audioSource.id});
        _sourceUris[media.uri] = uriSource.uri;
        return media;

      // removed because it doesn't seem to be actually working.
      // Related media-kit issue: https://github.com/media-kit/media-kit/issues/28
      // case final SilenceAudioSourceMessage silenceSource:
      //   // from https://github.com/bleonard252/just_audio_mpv/blob/main/lib/src/mpv_player.dart#L137
      //   return Media(
      //     'av://lavfi:anullsrc=d=${silenceSource.duration.inMilliseconds}ms',
      //     extras: {'overrideDuration': silenceSource.duration},
      //   );

      case final ClippingAudioSourceMessage clippingSource:
        final media = Media(
          clippingSource.child.uri,
          start: clippingSource.start,
          end: clippingSource.end,
          extras: {_sourceId: audioSource.id},
        );
        _sourceUris[media.uri] = clippingSource.child.uri;
        return media;

      default:
        throw UnsupportedError(
          '${audioSource.runtimeType} is currently not supported',
        );
    }
  }
}
