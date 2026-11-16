# Sonora Android stability patch

Vendored from just_audio_media_kit 2.1.0 (https://github.com/Pato05/just_audio_media_kit). Original license is retained in LICENSE. iOS still uses the native just_audio backend.

Changes in lib/mediakit_player.dart:
- Bounds-check the native playlist index before accessing Media.
- Remove obsolete named library directives to satisfy the project analyzer.
- Normalize mpv's temporary -1/invalid index to 0 at the just_audio event boundary. just_audio 0.10.6 otherwise accesses sequence[-1] in its platform event handler. Reproduced on Android 17 while replacing a failed M4A queue.
- Complete pending load futures with a PlatformException when decoding fails; attach an error observer before awaiting native open to prevent an early unhandled future error.

Regression coverage: integration_test/player_test.dart repeatedly replaces valid queues, loads invalid audio, then recovers to ALAC. The background harness in tool/android_stability.py additionally verifies screen-off playback and a stable process ID. This is not evidence that every reported device crash has this cause.

Review these changes when upgrading the upstream package. Do not remove the path dependency without retaining equivalent guards and error completion.
