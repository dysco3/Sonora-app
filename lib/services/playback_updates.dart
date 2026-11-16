import 'package:audio_service/audio_service.dart';

/// Position is interpolated by audio_service between these snapshots.
/// Transport changes and time discontinuities must bypass the heartbeat.
class PlaybackUpdates {
  PlaybackState? _last;
  Duration _sentAt = Duration.zero;

  bool shouldSend(PlaybackState next, Duration now, {bool force = false}) {
    final last = _last;
    final elapsed = now - _sentAt;
    final advancing =
        last != null &&
        last.playing &&
        last.processingState == AudioProcessingState.ready;
    final expected = last == null
        ? Duration.zero
        : last.updatePosition +
              (advancing
                  ? Duration(
                      microseconds: (elapsed.inMicroseconds * last.speed)
                          .round(),
                    )
                  : Duration.zero);
    final drift = (next.updatePosition - expected).inMilliseconds.abs();
    if (!force &&
        last != null &&
        samePlaybackControls(last, next) &&
        drift <= 250 &&
        elapsed < const Duration(seconds: 1)) {
      return false;
    }
    _last = next;
    _sentAt = now;
    return true;
  }
}

/// UI controls do not depend on position or buffered bytes.
bool samePlaybackControls(PlaybackState a, PlaybackState b) =>
    a.playing == b.playing &&
    a.processingState == b.processingState &&
    a.queueIndex == b.queueIndex &&
    a.speed == b.speed &&
    a.repeatMode == b.repeatMode &&
    a.shuffleMode == b.shuffleMode &&
    a.errorCode == b.errorCode &&
    a.errorMessage == b.errorMessage;
