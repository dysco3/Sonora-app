import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../model/editable_track_tags.dart';
import '../model/release_date.dart';
import 'album_tags.dart';
import 'descriptor_file.dart';

Map<String, dynamic> readEditableTrackTags(
  String path, {
  bool artwork = true,
  bool lyrics = true,
}) {
  final File file = readableAudioFile(path);
  final AudioMetadata common = readMetadata(file, getImage: artwork);
  final ParserTag detailed = readAllMetadata(file, getImage: artwork);
  final String releaseDate =
      readAlbumTags(file)['releaseDate'] ?? _yearText(common.year);

  String albumArtist = common.albumArtist ?? '';
  String composer = '';
  String lyricist = '';
  String comment = '';
  String copyright = '';
  switch (detailed) {
    case Mp3Metadata metadata:
      albumArtist = metadata.bandOrOrchestra ?? albumArtist;
      composer = metadata.composer ?? '';
      lyricist = metadata.textWriter ?? '';
      comment = metadata.comments.isEmpty ? '' : metadata.comments.first.text;
      copyright = metadata.copyrightMessage ?? '';
    case Mp4Metadata metadata:
      albumArtist = metadata.albumArtist ?? albumArtist;
      composer = metadata.composer ?? '';
      lyricist = metadata.lyricist ?? '';
      comment = metadata.comment ?? '';
      copyright = metadata.copyright ?? '';
    case VorbisMetadata metadata:
      albumArtist = metadata.albumArtist.firstOrNull ?? albumArtist;
      composer = metadata.composer.firstOrNull ?? '';
      lyricist = metadata.unknowns['LYRICIST'] ?? '';
      comment = metadata.comment.firstOrNull ?? '';
      copyright = metadata.copyright.firstOrNull ?? '';
    case RiffMetadata metadata:
      albumArtist = metadata.unknowns['IAAR'] ?? albumArtist;
      composer = metadata.unknowns['IMUS'] ?? '';
      lyricist = metadata.unknowns['ILYC'] ?? '';
      comment = metadata.comment ?? '';
      copyright = metadata.copyright ?? '';
    case ApeMetadata metadata:
      albumArtist = metadata.albumArtist ?? albumArtist;
      composer = metadata.composer ?? '';
      lyricist = metadata.unknowns['LYRICIST'] ?? '';
      comment = metadata.comment ?? '';
      copyright = metadata.copyright ?? '';
  }

  final Picture? picture = common.pictures.firstOrNull;
  return EditableTrackTags(
    title: common.title ?? '',
    album: common.album ?? '',
    artist: common.artist ?? '',
    albumArtist: albumArtist,
    composer: composer,
    genre: common.genres.firstOrNull ?? '',
    lyricist: lyricist,
    trackNumber: _numberText(common.trackNumber),
    trackTotal: _numberText(common.trackTotal),
    discNumber: _numberText(common.discNumber),
    discTotal: _numberText(common.totalDisc),
    year: releaseDate,
    comment: comment,
    lyrics: lyrics ? common.lyrics ?? '' : '',
    copyright: copyright,
    artwork: picture?.bytes,
    artworkMimeType: picture?.mimetype,
  ).toMap()..['durationMs'] = common.duration?.inMilliseconds;
}

Map<String, dynamic> writeEditableTrackTags(Map<String, dynamic> arguments) {
  final File file = File(arguments['path'] as String);
  final EditableTrackTags tags = EditableTrackTags.fromMap(
    Map<String, dynamic>.from(arguments['tags'] as Map),
  );
  final DateTime? releaseDate = _parseReleaseDate(tags.year);
  updateMetadata(file, (ParserTag metadata) {
    metadata
      ..setTitle(_emptyToNull(tags.title))
      ..setAlbum(_emptyToNull(tags.album))
      ..setArtist(_emptyToNull(tags.artist))
      ..setAlbumArtist(_emptyToNull(tags.albumArtist))
      ..setComposer(_emptyToNull(tags.composer))
      ..setGenres(
        _emptyToNull(tags.genre) == null
            ? <String>[]
            : <String>[tags.genre.trim()],
      )
      ..setLyricist(_emptyToNull(tags.lyricist))
      ..setTrackNumber(_parseNumber(tags.trackNumber))
      ..setTrackTotal(_parseNumber(tags.trackTotal))
      ..setCD(_parseNumber(tags.discNumber), _parseNumber(tags.discTotal))
      ..setYear(releaseDate)
      ..setComment(_emptyToNull(tags.comment))
      ..setLyrics(_emptyToNull(tags.lyrics))
      ..setCopyright(_emptyToNull(tags.copyright));
    // ID3's legacy date companion carries DDMM alongside its year frame.
    // Keep the editor's full release day when writing this existing writer model.
    if (metadata is Mp3Metadata) {
      metadata.customMetadata['TDRL'] = tags.year.trim();
      metadata.date = tags.year.length == 10
          ? '${tags.year.substring(8, 10)}${tags.year.substring(5, 7)}'
          : null;
    }
    final List<Picture> pictures = tags.artwork == null
        ? <Picture>[]
        : <Picture>[
            Picture(
              tags.artwork!,
              tags.artworkMimeType ?? 'image/jpeg',
              PictureType.coverFront,
            ),
          ];
    metadata.setPictures(pictures);
  });
  final verified = readEditableTrackTags(file.path);
  final requested = tags.toMap();
  const numbers = {'trackNumber', 'trackTotal', 'discNumber', 'discTotal'};
  for (final entry in requested.entries) {
    if (entry.value is! String || entry.key == 'artworkMimeType') continue;
    String normalize(String text) => numbers.contains(entry.key)
        ? (int.tryParse(text.trim())?.toString() ?? '')
        : text.trim();
    if (normalize(entry.value as String) !=
        normalize(verified[entry.key] as String? ?? '')) {
      throw FormatException(
        '이 파일 형식에서 ${entry.key} 값을 그대로 저장하지 못했습니다. 원본은 변경하지 않았습니다.',
      );
    }
  }
  if (!listEquals(tags.artwork, verified['artwork'] as List<int>?)) {
    throw const FormatException('저장한 표지를 확인하지 못했습니다. 원본은 변경하지 않았습니다.');
  }
  return verified;
}

String _numberText(int? value) => value == null || value <= 0 ? '' : '$value';

String _yearText(DateTime? value) =>
    value == null || value.year <= 0 ? '' : '${value.year}';

DateTime? _parseReleaseDate(String value) {
  final String? normalized = normalizeReleaseDate(value);
  if (normalized == null) return null;
  final List<int> parts = normalized.split('-').map(int.parse).toList();
  return DateTime(
    parts[0],
    parts.length > 1 ? parts[1] : 1,
    parts.length > 2 ? parts[2] : 1,
  );
}

int? _parseNumber(String value) {
  final int? parsed = int.tryParse(value.trim());
  return parsed == null || parsed <= 0 ? null : parsed;
}

String? _emptyToNull(String value) {
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
