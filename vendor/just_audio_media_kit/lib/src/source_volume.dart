import 'dart:math' as math;

/// mpv's percentage is cubic: PCM gain = (volume / 100)^3.
/// Keep this conversion at the native boundary, not in the gain policy.
double nativeVolumeForLinearGain(double gain) =>
    (100 * math.pow(gain.isFinite ? gain.clamp(0.0, 4.0) : 1, 1 / 3))
        .toDouble();

/// Keep requested volume separate from per-source gain. Native volume events
/// must never feed amplified/attenuated values back into requested volume.
class SourceVolume {
  SourceVolume({required this.resolveGain, required this.writeVolume});
  final Future<double> Function(String) resolveGain;
  final Future<void> Function(double) writeVolume;
  String _source = '';
  double requested = 1;
  double _gain = 1;
  int _revision = 0;

  Future<void> prepare(String source, {bool resetBeforeRead = true}) async {
    final revision = ++_revision;
    _source = source;
    // Called within mpv's on_load hook, before the next decoder can output.
    // Always clear the old source's gain, including missing metadata.
    if (resetBeforeRead) {
      _gain = 1;
      await writeVolume(requested);
    }
    double gain;
    try {
      gain = source.isEmpty ? 1 : await resolveGain(source);
    } catch (_) {
      gain = 1;
    }
    if (revision != _revision) return;
    _gain = gain.isFinite ? gain.clamp(0.0, 4.0) : 1;
    await writeVolume(requested * _gain);
  }

  // A settings change on the same playing source must not briefly jump to
  // unity before the updated gain is available.
  Future<void> refresh() => prepare(_source, resetBeforeRead: false);

  Future<void> setRequested(double value) async {
    requested = value.clamp(0.0, 1.0);
    await writeVolume(requested * _gain);
  }

  void dispose() => _revision++;
}
