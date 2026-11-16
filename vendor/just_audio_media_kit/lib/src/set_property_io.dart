import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';
import 'source_volume.dart';

void Function() installSourceLoadHook(
  Player player,
  Future<void> Function(String) callback,
) {
  if (player.platform is! NativePlayer) return () {};
  final native = player.platform as NativePlayer;
  Future<void> hook() async {
    final source =
        await native.getProperty('path', waitForInitialization: false);
    await callback(source);
  }

  native.onLoadHooks.add(hook);
  return () => native.onLoadHooks.remove(hook);
}

Future<void> writeSourceVolume(Player player, double value) async {
  if (player.platform is NativePlayer) {
    // Do not acquire Player's command lock or await an event reply inside an
    // on_load hook: mpv cannot continue the file until this callback returns.
    final native = player.platform as NativePlayer;
    // 4x linear gain is about 158.74 on mpv's cubic volume scale.
    await native.setProperty('volume-max', '160', waitForInitialization: false);
    await native.setProperty(
      'volume',
      '${nativeVolumeForLinearGain(value)}',
      waitForInitialization: false,
    );
  } else {
    await player.setVolume(value * 100);
  }
}

/// Apply the numeric move plan as one mpv command list, without rebuilding or
/// publishing MediaKit's entire playlist for every individual song.
Future<bool> reorderNativePlaylist(
    Player player, List<(int, int)> moves, List<Media> ordered) async {
  if (player.platform is! NativePlayer) return false;
  final native = player.platform as NativePlayer;
  await NativePlayer.lock.synchronized(() async {
    await native.waitForPlayerInitialization;
    await native.waitForVideoControllerInitializationIfAttached;
    final allowed = native.isPlaylistStateChangeAllowed;
    native.isPlaylistStateChangeAllowed = false;
    try {
      final command = moves
          .map((move) => 'no-osd playlist-move ${move.$1} ${move.$2}')
          .join('; ');
      final text = command.toNativeUtf8();
      try {
        final result = native.mpv.mpv_command_string(native.ctx, text.cast());
        if (result < 0) {
          throw StateError('Native playlist reorder failed: $result');
        }
      } finally {
        calloc.free(text);
      }
      // Async command acknowledgement drains the preceding native events while
      // transient playlist indexes remain suppressed.
      await native.command(['ignore'], waitForInitialization: false);
      final index = int.parse(await native.getProperty('playlist-playing-pos',
          waitForInitialization: false));
      native.current = ordered;
      native.state =
          native.state.copyWith(playlist: Playlist(ordered, index: index));
      // Publish once after updating NativePlayer's public current/state pair.
      // ignore: invalid_use_of_protected_member
      native.playlistController.add(native.state.playlist);
    } finally {
      native.isPlaylistStateChangeAllowed = allowed;
    }
  });
  return true;
}

Future<void> configurePlaybackCache(Player player) async {
  if (Platform.isAndroid) {
    // App-private imported files need no disk cache. mpv has no cache directory
    // configured here; retain its memory demuxer cache instead.
    await setProperty(player, 'cache-on-disk', 'no');
    // Leave time for decoder/scheduler delays while playing high-rate ALAC.
    // These buffer decoded PCM; imported source bytes stay intact.
    await setProperty(player, 'audio-buffer', '1.0');
    await setProperty(player, 'opensles-buffer-size-in-ms', '500');
    // Open the next local playlist entry before the current one ends.
    await setProperty(player, 'prefetch-playlist', 'yes');
    // Convert decoder PCM once, before all downstream processing. The fixed
    // contract keeps output stable across source depths/rates/layouts.
    await setProperty(
      player,
      'af',
      'format=format=float:srate=96000:channels=stereo',
    );
    await setProperty(player, 'audio-format', 'float');
    await setProperty(player, 'audio-samplerate', '96000');
    await setProperty(player, 'audio-channels', 'stereo');
    await setProperty(player, 'gapless-audio', 'yes');
  }
}

Future<void> setProperty(Player player, String key, dynamic value) async {
  if (player.platform is! NativePlayer) return;
  await (player.platform as NativePlayer).setProperty(key, value);
}

/// Read mpv itself: the media_kit buffering snapshot may miss its end event.
/// A valid output timestamp is required; playback intent alone is insufficient.
Future<({bool active, double? audioPts})?> readNativePlayback(
    Player player) async {
  if (!Platform.isAndroid || player.platform is! NativePlayer) return null;
  final native = player.platform as NativePlayer;
  final values = <String, String>{};
  for (final key in [
    'core-idle',
    'paused-for-cache',
    'pause',
    'seeking',
    'eof-reached'
  ]) {
    values[key] = await native.getProperty(key);
  }
  if (values.values.any((value) => value != 'yes' && value != 'no')) {
    return null;
  }
  final pts = double.tryParse(await native.getProperty('audio-pts'));
  return (active: values.values.every((value) => value == 'no'), audioPts: pts);
}
