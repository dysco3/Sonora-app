import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/player.dart';

/// One pair of subscriptions for a list, rather than for every visible row.
typedef PlayingArtworkStatus = ({String? trackId, bool playing});

class PlayingArtworkState extends ValueNotifier<PlayingArtworkStatus> {
  PlayingArtworkState(this.player) : super((trackId: null, playing: false)) {
    _refresh();
    _media = player.mediaItem.listen((_) => _refresh());
    _controls = player.controlsState.listen((_) => _refresh());
  }

  final SonoraPlayer player;
  late final StreamSubscription<MediaItem?> _media;
  late final StreamSubscription<PlaybackState> _controls;
  bool _disposed = false;

  void _refresh() {
    if (_disposed) return;
    final state = player.playbackState.value;
    final id = player.mediaItem.value?.extras?['trackId'];
    final current =
        state.processingState == AudioProcessingState.ready &&
            state.errorCode == null &&
            id is String
        ? id
        : null;
    value = (trackId: current, playing: current != null && state.playing);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_media.cancel());
    unawaited(_controls.cancel());
    super.dispose();
  }
}

class PlayingSongArtwork extends StatelessWidget {
  const PlayingSongArtwork({
    super.key,
    required this.playback,
    required this.trackId,
    required this.child,
  });

  final ValueListenable<PlayingArtworkStatus> playback;
  final String trackId;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<PlayingArtworkStatus>(
        valueListenable: playback,
        child: child,
        builder: (context, state, artwork) => SongArtworkIndicator(
          current: state.trackId == trackId,
          playing: state.playing,
          child: artwork!,
        ),
      );
}

/// Keep the existing cover and row geometry; only the overlay animates.
class SongArtworkIndicator extends StatelessWidget {
  const SongArtworkIndicator({
    super.key,
    required this.current,
    required this.playing,
    required this.child,
  });

  final bool current;
  final bool playing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      if (current)
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ColoredBox(
                key: const Key('song-playing-mask'),
                color: const Color(0x52000000),
                child: Center(
                  child: Semantics(
                    label: playing ? '재생 중' : '일시정지',
                    child: DancingPlaybackBars(playing: playing),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// A decorative indicator, independent of the audio signal and volume.
class DancingPlaybackBars extends StatefulWidget {
  const DancingPlaybackBars({super.key, this.random, this.playing = true});

  final math.Random? random;
  final bool playing;

  @override
  State<DancingPlaybackBars> createState() => _DancingPlaybackBarsState();
}

class _DancingPlaybackBarsState extends State<DancingPlaybackBars>
    with SingleTickerProviderStateMixin {
  late final _random = widget.random ?? math.Random();
  late final _peaks = List.generate(4, (_) => _nextPeak());
  late final AnimationController _animation;
  bool _returning = false;

  double _nextPeak() => 1.6 + 14.4 * _random.nextDouble();

  @override
  void initState() {
    super.initState();
    _animation =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 270),
        )..addStatusListener((status) {
          if (status == AnimationStatus.reverse) _returning = true;
          if (status == AnimationStatus.forward && _returning) {
            _returning = false;
            for (var i = 0; i < _peaks.length; i++) {
              _peaks[i] = _nextPeak();
            }
          }
        });
    if (widget.playing) {
      _animation.repeat(reverse: true);
    } else {
      // A paused song enters with its bars already resting along the bottom.
      _animation.value = 0;
    }
  }

  @override
  void didUpdateWidget(covariant DancingPlaybackBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing == widget.playing) return;
    if (widget.playing) {
      _returning = false;
      _animation.repeat(reverse: true);
    } else {
      // Keep the mask and bars visible while settling to their minimum height.
      _animation.animateBack(
        0,
        duration: const Duration(milliseconds: 270),
        curve: Curves.linear,
      );
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const Key('song-playing-bars'),
      size: const Size.square(16),
      painter: _DancingBarPainter(_animation, _peaks),
    ),
  );
}

class _DancingBarPainter extends CustomPainter {
  _DancingBarPainter(this.animation, this.peaks) : super(repaint: animation);

  final Animation<double> animation;
  final List<double> peaks;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..isAntiAlias = false;
    for (var i = 0; i < 4; i++) {
      final height = 1.6 + (peaks[i] - 1.6) * animation.value;
      canvas.drawRect(Rect.fromLTWH(i * 4, 16 - height, 3, height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DancingBarPainter oldDelegate) =>
      animation != oldDelegate.animation || peaks != oldDelegate.peaks;
}
