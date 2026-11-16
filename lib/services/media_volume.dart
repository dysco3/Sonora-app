import 'dart:io';

import 'package:flutter/services.dart';

/// System media volume, independent of crossfade or sound-check gain.
class MediaVolume {
  const MediaVolume();
  static const _methods = MethodChannel('dev.sonora/media_volume');
  static const _events = EventChannel('dev.sonora/media_volume_changes');

  Future<int?> read() async =>
      Platform.isAndroid ? _methods.invokeMethod<int>('get') : null;

  Future<void> showMutedNotice() async {
    if (Platform.isAndroid) {
      await _methods.invokeMethod<void>('showMutedNotice');
    }
  }

  Stream<int> get changes => Platform.isAndroid
      ? _events.receiveBroadcastStream().where((v) => v is int).cast<int>()
      : const Stream.empty();
}
