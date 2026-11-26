import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Share one screen flag across overlapping lyrics routes during transitions.
class ScreenAwake {
  static const _channel = MethodChannel('dev.sonora/screen_awake');
  static final _owners = <Object>{};
  static bool _requested = false;
  static bool? _applied = false;
  static bool _updating = false;

  static void request(Object owner, bool enabled) {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    if (enabled) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    final next = _owners.isNotEmpty;
    if (next == _requested && next == _applied) return;
    _requested = next;
    if (!_updating) unawaited(_update());
  }

  static Future<void> _update() async {
    _updating = true;
    try {
      // Serialize writes and always finish with the latest visible route state.
      while (_applied != _requested) {
        final next = _requested;
        await _channel.invokeMethod<void>('setEnabled', next);
        _applied = next;
      }
    } on MissingPluginException {
      _applied = null;
      // Non-mobile previews do not provide a native screen flag.
    } on PlatformException catch (error) {
      _applied = null;
      debugPrint('Could not update lyrics screen flag: ${error.code}');
    } finally {
      _updating = false;
    }
  }
}
