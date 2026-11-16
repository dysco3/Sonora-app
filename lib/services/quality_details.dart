import 'package:flutter/foundation.dart';

import '../model/track.dart';
import 'bitrate.dart';
import 'descriptor_file.dart';
import 'probe.dart';
import 'source_reader.dart';

/// Refresh legacy source details on demand; never modify the library or file.
Future<AudioInfo> resolveQualityDetails(Track track, String root) {
  final info = track.info;
  final knownBitrate = info.bitrate != null && info.bitrate! > 0;
  if (knownBitrate && (!info.dolby || info.channelLayout != null)) {
    return Future.value(info);
  }
  return withReadableAudio(
    track.path(root),
    (path) =>
        compute(_readQualityDetails, {'path': path, 'info': info.toJson()}),
  ).onError((_, _) => info);
}

AudioInfo _readQualityDetails(Map<String, dynamic> args) {
  final current = AudioInfo.fromJson(args['info'] as Map<String, dynamic>);
  final path = args['path'] as String;
  var channels = current.channels;
  var layout = current.channelLayout;
  if (current.dolby && layout == null) {
    try {
      final source = probeAudio(readableAudioFile(path));
      if (source.codec == current.codec) {
        channels = source.channels ?? channels;
        layout = source.channelLayout;
      }
    } catch (_) {
      // Existing metadata remains usable when the document cannot be probed.
    }
  }
  final bitrate = current.bitrate != null && current.bitrate! > 0
      ? current.bitrate
      : probeBitrate(path);
  return AudioInfo(
    codec: current.codec,
    bits: current.bits,
    sampleRate: current.sampleRate,
    channels: channels,
    channelLayout: layout,
    bitrate: bitrate,
    atmos: current.atmos,
    evidence: current.evidence,
  );
}
