import 'package:media_kit/media_kit.dart';

void Function() installSourceLoadHook(
  Player player,
  Future<void> Function(String) callback,
) =>
    () {};

Future<void> writeSourceVolume(Player player, double value) =>
    player.setVolume(value * 100);

Future<bool> reorderNativePlaylist(
        Player player, List<(int, int)> moves, List<Media> ordered) async =>
    false;

Future<void> configurePlaybackCache(Player player) async {}

Future<void> setProperty(Player player, String key, dynamic value) {
  // noop
  return Future.value();
}

Future<({bool active, double? audioPts})?> readNativePlayback(
        Player player) async =>
    null;
