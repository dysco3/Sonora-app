import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../model/playback_queue_snapshot.dart';
import '../model/track.dart';

/// The verified manual curves: LOGARITHMIC(base 2) in, EXPONENTIAL(base 10) out.
({double incoming, double outgoing}) manualCrossfadeGains(double progress) {
  final t = progress.clamp(0.0, 1.0);
  return (
    incoming: math.log(1 + t) / math.ln2,
    outgoing: (math.pow(10, 1 - t) - 1) / 9,
  );
}

bool areConsecutiveAlbumTracks(Track? from, Track? to) {
  if (from == null || to == null || from.number < 1 || to.number < 1) {
    return false;
  }
  String normalized(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  String artist(Track track) => normalized(
    (track.albumArtist?.trim().isNotEmpty ?? false)
        ? track.albumArtist!
        : track.artist,
  );
  return normalized(from.album).isNotEmpty &&
      normalized(from.album) == normalized(to.album) &&
      artist(from) == artist(to) &&
      from.discNumber == to.discNumber &&
      from.number + 1 == to.number;
}

bool canManuallyCrossfade({
  required Track? from,
  required Track? to,
  required Duration? fromDuration,
  required Duration? toDuration,
  required Duration fadeDuration,
  required LoopMode loopMode,
}) =>
    from != null &&
    to != null &&
    (from.id != to.id || loopMode != LoopMode.off) &&
    !areConsecutiveAlbumTracks(from, to) &&
    fromDuration != null &&
    toDuration != null &&
    fromDuration >= fadeDuration * 2 &&
    toDuration >= fadeDuration * 2;

class ManualCrossfadeState {
  const ManualCrossfadeState({
    this.overlapping = false,
    this.progress = 0,
    this.outgoingGain = 1,
    this.incomingGain = 0,
    this.fromIndex,
    this.toIndex,
  });
  final bool overlapping;
  final double progress, outgoingGain, incomingGain;
  final int? fromIndex, toIndex;
}

class _Overlap {
  _Overlap(
    this.outgoing,
    this.incoming,
    this.fromIndex,
    this.toIndex,
    this.loop,
    this.duration,
    this.start,
    this.shuffleOrder,
  );
  final AudioPlayer outgoing, incoming;
  final int fromIndex, toIndex;
  final RestoredShuffleOrder shuffleOrder;
  final LoopMode loop;
  final Duration duration, start;
  bool started = false, promoted = false;
  double progress = 0;
  Stopwatch? waiting;
}

/// Owns only the secondary decoder. The service remains the queue/media owner.
/// Start is scheduled on the outgoing clock; gain follows the incoming clock.
/// Native outgoing EOF can reset its clock before buffered audio drains.
/// Using the incoming media clock also freezes the fade while paused.
class ManualCrossfade {
  ManualCrossfade({
    required this.active,
    required this.create,
    required this.promote,
    required this.items,
    required this.track,
    required this.playbackPath,
    required this.allowed,
  });
  final AudioPlayer Function() active;
  final AudioPlayer Function() create;
  final void Function(AudioPlayer) promote;
  final List<MediaItem> Function() items;
  final Track? Function(MediaItem) track;
  final String Function(MediaItem) playbackPath;
  final bool Function() allowed;
  bool enabled = false;
  int seconds = 6;
  int _revision = 0;
  bool _updating = false, _paused = false;
  Timer? _ticker;
  AudioPlayer? _preparing;
  _Overlap? _overlap;
  (AudioPlayer, int?)? _attempted;
  ManualCrossfadeState state = const ManualCrossfadeState();
  LoopMode? get logicalLoopMode => _overlap?.loop;
  RestoredShuffleOrder? get incomingShuffleOrder => _overlap?.shuffleOrder;
  bool get overlapping => _overlap?.started == true;

  void configure(bool enabled, int seconds) {
    seconds = seconds.clamp(1, 12);
    if (this.enabled == enabled && this.seconds == seconds) return;
    this.enabled = enabled;
    this.seconds = seconds;
    unawaited(
      cancel().then((_) {
        _attempted = null;
      }),
    );
  }

  Future<void> _retire(AudioPlayer player) async {
    try {
      await player.pause();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  Future<void> cancel({bool retry = true}) async {
    _revision++;
    _ticker?.cancel();
    _ticker = null;
    if (retry) _attempted = null;
    final preparing = _preparing;
    _preparing = null;
    final overlap = _overlap;
    _overlap = null;
    state = const ManualCrossfadeState();
    _paused = false;
    if (overlap != null) {
      final current = active();
      final other = identical(current, overlap.outgoing)
          ? overlap.incoming
          : overlap.outgoing;
      // Silence the other decoder before a seek/skip can start a new source.
      try {
        await other.pause();
      } catch (_) {}
      unawaited(_retire(other));
      try {
        await current.setVolume(1);
      } catch (_) {}
      try {
        await current.setLoopMode(overlap.loop);
      } catch (_) {}
    }
    if (preparing != null &&
        (overlap == null || !identical(preparing, overlap.incoming))) {
      unawaited(_retire(preparing));
    }
  }

  Future<void> pause() async {
    _paused = true;
    _ticker?.cancel();
    _ticker = null;
    final overlap = _overlap;
    overlap?.waiting?.reset();
    if (overlap?.started == true) {
      await Future.wait([overlap!.outgoing.pause(), overlap.incoming.pause()]);
    }
  }

  void resume() {
    _paused = false;
    final overlap = _overlap;
    if (overlap != null) _startTicker();
    if (overlap?.started == true) {
      _play(overlap!.outgoing);
      _play(overlap.incoming);
    }
  }

  void _play(AudioPlayer player) {
    final owner = _overlap;
    unawaited(
      player.play().catchError((Object _) async {
        if (owner != null && identical(_overlap, owner)) {
          await cancel(retry: false);
        }
      }),
    );
  }

  void _startTicker() {
    if (_paused) return;
    _ticker ??= Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => unawaited(tick()),
    );
  }

  Future<void> tick() async {
    if (!enabled || _updating || _paused || !allowed()) return;
    _updating = true;
    final revision = _revision;
    try {
      final overlap = _overlap;
      if (overlap != null) {
        await _advance(overlap);
        return;
      }
      final outgoing = active();
      final index = outgoing.currentIndex;
      final next = outgoing.nextIndex;
      final queue = items();
      final duration = outgoing.duration;
      final fade = Duration(seconds: seconds);
      if (!outgoing.playing ||
          outgoing.processingState != ProcessingState.ready ||
          duration == null ||
          index == null ||
          next == null ||
          index < 0 ||
          next < 0 ||
          index >= queue.length ||
          next >= queue.length ||
          identical(outgoing, _preparing) ||
          _attempted == (outgoing, index)) {
        return;
      }
      if (!canManuallyCrossfade(
        from: track(queue[index]),
        to: track(queue[next]),
        fromDuration: duration,
        toDuration: queue[next].duration,
        fadeDuration: fade,
        loopMode: outgoing.loopMode,
      )) {
        return;
      }
      if (duration - outgoing.position > fade * 2) return;
      _attempted = (outgoing, index);
      final incoming = _preparing = create();
      await incoming.setVolume(0);
      await incoming.setSpeed(outgoing.speed);
      final order = RestoredShuffleOrder(outgoing.shuffleIndices);
      final load = incoming.setAudioSources(
        queue.map((item) {
          final path = playbackPath(item);
          return AudioSource.uri(
            path.startsWith('content://') ? Uri.parse(path) : Uri.file(path),
            tag: item,
          );
        }).toList(),
        initialIndex: next,
        initialPosition: Duration.zero,
        shuffleOrder: order,
      );
      await Future.any([
        load,
        incoming.errorStream.first.then<Duration?>((error) => throw error),
      ]).timeout(const Duration(seconds: 8));
      if (revision != _revision ||
          !identical(active(), outgoing) ||
          outgoing.currentIndex != index) {
        unawaited(_retire(incoming));
        return;
      }
      await incoming.setLoopMode(outgoing.loopMode);
      await incoming.setShuffleModeEnabled(outgoing.shuffleModeEnabled);
      if (revision != _revision) {
        unawaited(_retire(incoming));
        return;
      }
      final actual = incoming.duration;
      if (actual == null ||
          actual < fade * 2 ||
          outgoing.position >= duration ||
          duration - outgoing.position < fade) {
        unawaited(_retire(incoming));
        return;
      }
      _preparing = null;
      _overlap = _Overlap(
        outgoing,
        incoming,
        index,
        next,
        outgoing.loopMode,
        fade,
        duration - fade,
        order,
      );
      _startTicker();
    } catch (_) {
      // Failure to prewarm a second decoder must not stop the audible source.
      if (revision == _revision) await cancel(retry: false);
    } finally {
      _updating = false;
    }
  }

  Future<void> _advance(_Overlap overlap) async {
    final out = overlap.outgoing, incoming = overlap.incoming;
    if (!out.playing || _paused) return;
    final states = [out.processingState, incoming.processingState];
    if (states.any((state) => state != ProcessingState.ready)) {
      final recoverable = states.every(
        (state) =>
            state == ProcessingState.ready ||
            state == ProcessingState.buffering ||
            state == ProcessingState.loading,
      );
      // AVPlayer reports buffering briefly on play/resume. It is not a
      // decoder failure, and cancelling here would discard the prepared song.
      overlap.waiting ??= Stopwatch()..start();
      if (recoverable &&
          overlap.waiting!.elapsed < const Duration(seconds: 8)) {
        return;
      }
      await cancel(retry: false);
      return;
    }
    overlap.waiting = null;
    if (!overlap.started) {
      if (out.currentIndex != overlap.fromIndex) {
        await cancel();
        return;
      }
      if (out.position < overlap.start) return;
      overlap.started = true;
      // Keep the outgoing deck from auto-starting a third stream at its EOF.
      await out.setLoopMode(LoopMode.one);
      if (!identical(_overlap, overlap) || _paused) return;
      _play(incoming);
    }
    if (out.processingState != ProcessingState.ready ||
        incoming.processingState != ProcessingState.ready) {
      return;
    }
    // Native timestamps may settle backwards just after pause/resume.
    // Never reverse the gain envelopes when that correction arrives.
    final t = overlap.progress = math.max(
      overlap.progress,
      (incoming.position.inMicroseconds / overlap.duration.inMicroseconds)
          .clamp(0.0, 1.0),
    );
    final gains = manualCrossfadeGains(t);
    await Future.wait([
      out.setVolume(gains.outgoing),
      incoming.setVolume(gains.incoming),
    ]);
    if (!identical(_overlap, overlap)) return;
    state = ManualCrossfadeState(
      overlapping: true,
      progress: t,
      outgoingGain: gains.outgoing,
      incomingGain: gains.incoming,
      fromIndex: overlap.fromIndex,
      toIndex: overlap.toIndex,
    );
    if (!overlap.promoted && gains.incoming >= gains.outgoing) {
      overlap.promoted = true;
      promote(incoming);
    }
    if ((gains.outgoing < .05 && gains.incoming > .95) || t >= 1) {
      if (!overlap.promoted) promote(incoming);
      _overlap = null;
      _ticker?.cancel();
      _ticker = null;
      await out.pause();
      await incoming.setVolume(1);
      state = const ManualCrossfadeState();
      _attempted = null;
      unawaited(_retire(out));
    }
  }
}
