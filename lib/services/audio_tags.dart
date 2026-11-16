import 'dart:io';

import 'package:flutter/foundation.dart';

import 'source_reader.dart';
import 'tag_editor_service.dart';
import '../model/release_date.dart';

bool get usesDocumentTags {
  var android = Platform.isAndroid;
  assert(() {
    if (debugDefaultTargetPlatformOverride != null) {
      android = debugDefaultTargetPlatformOverride == TargetPlatform.android;
    }
    return true;
  }());
  return android;
}

/// Read original documents in a worker, with the descriptor owned until complete.
Future<Map<String, dynamic>> readAudioTags(
  String source, {
  bool artwork = true,
  bool lyrics = true,
}) => withReadableAudio(
  source,
  (path) =>
      compute(_readTags, {'path': path, 'artwork': artwork, 'lyrics': lyrics}),
);

Map<String, dynamic> _readTags(Map<String, dynamic> args) =>
    readEditableTrackTags(
      args['path'] as String,
      artwork: args['artwork'] as bool,
      lyrics: args['lyrics'] as bool,
    );

Map<String, String?> audioAlbumDetails(Map<String, dynamic> tags) {
  String? value(String key) {
    final text = (tags[key] as String?)?.replaceAll('\u0000', '').trim();
    return text == null || text.isEmpty ? null : text;
  }

  final disc = value('discNumber')?.split('/');
  return {
    'artist': value('artist'),
    'albumArtist': value('albumArtist'),
    'releaseDate': normalizeReleaseDate(value('year')),
    'copyright': value('copyright'),
    'discNumber': disc?.first,
    'discTotal': value('discTotal') ?? (disc?.length == 2 ? disc!.last : null),
  };
}
