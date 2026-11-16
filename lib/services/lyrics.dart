import 'descriptor_file.dart';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';

import 'source_reader.dart';
import 'audio_tags.dart';

/// Read embedded lyrics from the copy or the original document, without writes.
Future<String?> readEmbeddedLyrics(String path) async {
  if (usesDocumentTags) {
    final tags = await readAudioTags(path, artwork: false);
    final value = (tags['lyrics'] as String?)?.trim();
    return value == null || value.isEmpty ? null : value;
  }
  return withReadableAudio(path, (readPath) => compute(_readLyrics, readPath));
}

void invalidateEmbeddedLyrics(String path) => _cache.remove(path);

String? _readLyrics(String path) {
  final value = readMetadata(
    readableAudioFile(path),
    getImage: false,
  ).lyrics?.trim();
  return value == null || value.isEmpty ? null : value;
}

// Share the result between the
// player and queue, keeping only the most recently viewed 32 files in memory.
final _cache = <String, Future<String?>>{};
Future<String?> cachedEmbeddedLyrics(String path) {
  final existing = _cache.remove(path);
  if (existing != null) {
    _cache[path] = existing;
    return existing;
  }
  final result = readEmbeddedLyrics(path).onError((_, _) => null);
  _cache[path] = result;
  if (_cache.length > 32) _cache.remove(_cache.keys.first);
  return result;
}
