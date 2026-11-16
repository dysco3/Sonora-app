import 'dart:typed_data';

class EditableTrackTags {
  const EditableTrackTags({
    required this.title,
    required this.album,
    required this.artist,
    required this.albumArtist,
    required this.composer,
    required this.genre,
    required this.lyricist,
    required this.trackNumber,
    required this.trackTotal,
    required this.discNumber,
    required this.discTotal,
    required this.year,
    required this.comment,
    required this.lyrics,
    required this.copyright,
    this.artwork,
    this.artworkMimeType,
  });

  final String title;
  final String album;
  final String artist;
  final String albumArtist;
  final String composer;
  final String genre;
  final String lyricist;
  final String trackNumber;
  final String trackTotal;
  final String discNumber;
  final String discTotal;
  final String year;
  final String comment;
  final String lyrics;
  final String copyright;
  final Uint8List? artwork;
  final String? artworkMimeType;

  EditableTrackTags copyWith({
    Uint8List? artwork,
    String? artworkMimeType,
    bool removeArtwork = false,
  }) => EditableTrackTags(
    title: title,
    album: album,
    artist: artist,
    albumArtist: albumArtist,
    composer: composer,
    genre: genre,
    lyricist: lyricist,
    trackNumber: trackNumber,
    trackTotal: trackTotal,
    discNumber: discNumber,
    discTotal: discTotal,
    year: year,
    comment: comment,
    lyrics: lyrics,
    copyright: copyright,
    artwork: removeArtwork ? null : artwork ?? this.artwork,
    artworkMimeType: removeArtwork
        ? null
        : artworkMimeType ?? this.artworkMimeType,
  );

  Map<String, dynamic> toMap() => {
    'title': title,
    'album': album,
    'artist': artist,
    'albumArtist': albumArtist,
    'composer': composer,
    'genre': genre,
    'lyricist': lyricist,
    'trackNumber': trackNumber,
    'trackTotal': trackTotal,
    'discNumber': discNumber,
    'discTotal': discTotal,
    'year': year,
    'comment': comment,
    'lyrics': lyrics,
    'copyright': copyright,
    'artwork': artwork,
    'artworkMimeType': artworkMimeType,
  };

  factory EditableTrackTags.fromMap(Map<String, dynamic> map) =>
      EditableTrackTags(
        title: map['title'] as String? ?? '',
        album: map['album'] as String? ?? '',
        artist: map['artist'] as String? ?? '',
        albumArtist: map['albumArtist'] as String? ?? '',
        composer: map['composer'] as String? ?? '',
        genre: map['genre'] as String? ?? '',
        lyricist: map['lyricist'] as String? ?? '',
        trackNumber: map['trackNumber'] as String? ?? '',
        trackTotal: map['trackTotal'] as String? ?? '',
        discNumber: map['discNumber'] as String? ?? '',
        discTotal: map['discTotal'] as String? ?? '',
        year: map['year'] as String? ?? '',
        comment: map['comment'] as String? ?? '',
        lyrics: map['lyrics'] as String? ?? '',
        copyright: map['copyright'] as String? ?? '',
        artwork: map['artwork'] as Uint8List?,
        artworkMimeType: map['artworkMimeType'] as String?,
      );
}
