import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../model/track.dart';
import 'descriptor_file.dart';
import 'probe.dart';
import 'sound_check_tags.dart';
import 'source_reader.dart';

/// A playback target, not a loudness inherent in a lossless codec or a system
/// volume setting. Quiet tracks get 4 dB more requested gain than the old target.
const soundCheckTargetLufs = -10.0;

/// ReplayGain track adjustments target its 89 dB reference (approximately
/// -18 LUFS). Shift that adjustment to the same target used for LUFS/iTunNORM.
/// This does not pretend the tag's dB adjustment is a measured LUFS value.
const _replayGainReferenceLufs = -18.0;

/// Apply one gain to the whole track, including lossless sources.
/// Quiet tracks may be raised up to 4x, within any supplied peak headroom.
/// Tracks at or above the target keep their original level.
double soundCheckGain(
  double? loudness, {
  double targetLufs = soundCheckTargetLufs,
  bool allowBoost = true,
  double? peakDb,
}) {
  if (loudness == null || !loudness.isFinite || !targetLufs.isFinite) return 1;
  return _gainFromDb(
    targetLufs - loudness,
    allowBoost: allowBoost,
    peakDb: peakDb,
  );
}

double _gainFromDb(
  double adjustment, {
  bool allowBoost = true,
  double? peakDb,
}) {
  if (!adjustment.isFinite || adjustment <= 0 || !allowBoost) return 1;
  var gain = math.pow(10, adjustment / 20).toDouble().clamp(1.0, 4.0);
  if (gain > 1 && peakDb != null && peakDb.isFinite) {
    // Use the larger of signalled true/sample peaks. Never reduce below unity
    // solely to repair a pre-existing positive peak in a quiet source.
    final headroom = math.pow(10, -peakDb / 20).toDouble();
    gain = math.min(gain, math.max(1, headroom));
  }
  return gain;
}

/// Read only a bounded portion of metadata, in a worker isolate.
double readSoundCheckGain(String path) {
  final file = readableAudioFile(path);
  // Validate the actual audio rather than trusting an extension/library label.
  final info = probeAudio(file);
  if (info.codec == 'Unknown') return 1;
  final metadata = readSoundCheckMetadata(file);
  if (metadata.loudness == null && metadata.gainDb != null) {
    return _gainFromDb(
      metadata.gainDb! + soundCheckTargetLufs - _replayGainReferenceLufs,
      peakDb: metadata.peakDb,
    );
  }
  return soundCheckGain(metadata.loudness, peakDb: metadata.peakDb);
}

class SoundCheck {
  SoundCheck({required this.enabled, this.readGain = readSoundCheckGain});

  final bool Function() enabled;
  final double Function(String) readGain;
  final Map<String, Track> _tracks = {};
  final Map<String, Future<double>> _cache = {};

  String _key(String source) =>
      source.startsWith('file:') ? Uri.parse(source).toFilePath() : source;

  void register(
    List<Track> tracks,
    String root, {
    Map<String, String> playbackPaths = const {},
  }) {
    _tracks
      ..clear()
      ..addEntries(tracks.map((track) => MapEntry(track.path(root), track)));
    for (final track in tracks) {
      final resolved = playbackPaths[track.path(root)];
      if (resolved != null) _tracks[resolved] = track;
    }
  }

  void invalidate(Track track, String root) {
    final path = track.path(root);
    for (final key in _tracks.keys.toList()) {
      if (_tracks[key]?.id == track.id) {
        _tracks[key] = track;
        _cache.remove(key);
      }
    }
    _cache.remove(path);
  }

  Future<double> gainForSource(String source) async {
    final path = _key(source);
    final track = _tracks[path];
    if (!enabled() || track == null) return 1;
    final pending = _cache.remove(path) ?? _read(path);
    _cache[path] = pending;
    if (_cache.length > 256) _cache.remove(_cache.keys.first);
    final gain = await pending;
    // Settings or tags may change while a document provider is opening a file.
    if (!enabled() || _tracks[path] != track) return 1;
    return gain.isFinite ? gain.clamp(1.0, 4.0) : 1;
  }

  Future<double> _read(String path) async {
    try {
      return await withReadableAudio(
        path,
        (readPath) => compute(readGain, readPath),
      ).timeout(const Duration(seconds: 2));
    } catch (_) {
      // Unavailable/malformed metadata must never prevent audio playback.
      _cache.remove(path);
      return 1;
    }
  }
}
