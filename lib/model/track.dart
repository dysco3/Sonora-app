import 'package:audio_service/audio_service.dart';
import 'package:path/path.dart' as p;

class AudioInfo {
  const AudioInfo({
    this.codec = 'Unknown',
    this.sampleRate,
    this.bits,
    this.channels,
    this.channelLayout,
    this.bitrate,
    this.atmos = false,
    this.evidence = '정보 미확인',
  });
  final String codec, evidence;
  final String? channelLayout;
  final int? sampleRate, bits, channels, bitrate;
  final bool atmos;
  bool get dolby => atmos || codec == 'E-AC-3' || codec == 'AC-3';
  String get channelLabel {
    final layout = channelLayout;
    if (dolby &&
        layout != null &&
        RegExp(r'^\d+\.\d+(?:\.\d+)?$').hasMatch(layout)) {
      return '${layout}ch';
    }
    return channels == null ? 'ch 미확인' : '${channels}ch';
  }

  bool get lossless => ['FLAC', 'ALAC', 'PCM'].contains(codec);
  String get label {
    if (atmos) return 'Dolby Atmos';
    if (codec == 'E-AC-3') return '돌비 디지털 플러스';
    if (codec == 'AC-3') return '돌비 디지털';
    if (lossless) {
      return (sampleRate ?? 0) > 48000 ? '고해상도 무손실' : '무손실';
    }
    return codec == 'Unknown' ? '미확인' : codec;
  }

  String get detail => [
    codec == 'Unknown' ? '코덱 미확인' : codec,
    if (!dolby)
      bits == null ? (lossless ? '비트 깊이 미확인' : '비트 깊이 해당 없음') : '${bits}bit',
    sampleRate == null ? '샘플레이트 미확인' : '${sampleRate! / 1000}kHz',
    channelLabel,
  ].join(' · ');
  String get bitrateLabel => bitrate != null && bitrate! > 0
      ? '${(bitrate! / 1000).round()}kbps'
      : '비트레이트 미확인';
  AudioInfo withBitrate(int? value) => AudioInfo(
    codec: codec,
    sampleRate: sampleRate,
    bits: bits,
    channels: channels,
    channelLayout: channelLayout,
    bitrate: value,
    atmos: atmos,
    evidence: evidence,
  );
  Map<String, dynamic> toJson() => {
    'codec': codec,
    'sampleRate': sampleRate,
    'bits': bits,
    'channels': channels,
    'channelLayout': channelLayout,
    'bitrate': bitrate,
    'atmos': atmos,
    'evidence': evidence,
  };
  factory AudioInfo.fromJson(Map<String, dynamic> j) => AudioInfo(
    codec: j['codec'] ?? 'Unknown',
    sampleRate: j['sampleRate'],
    bits: j['bits'],
    channels: j['channels'],
    channelLayout: j['channelLayout'] is String ? j['channelLayout'] : null,
    bitrate: j['bitrate'],
    atmos: j['atmos'] ?? false,
    evidence: j['evidence'] ?? '정보 미확인',
  );
}

class Track {
  const Track({
    required this.id,
    required this.file,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.added,
    required this.info,
    this.art,
    this.artworkReadVersion = 0,
    this.tagReadVersion = 0,
    this.tagReadError,
    this.musicoletManaged = false,
    this.sourceModified = 0,
    this.fullCoverArt,
    this.durationMs,
    this.number = 0,
    this.discNumber = 0,
    this.discTotal = 0,
    this.discTagsRead = false,
    this.year,
    this.yearRead = false,
    this.albumArtist,
    this.releaseDate,
    this.copyright,
    this.albumDetailsRead = false,
  });
  final String id, file, title, artist, album, genre;
  final String? art;
  final int artworkReadVersion;
  final int tagReadVersion;
  final String? tagReadError;
  final bool musicoletManaged;
  final int sourceModified;
  // Legacy field retained only to preserve older library JSON on update.
  // Custom cover editing and display have been removed.
  final String? fullCoverArt;
  final int added, number, discNumber, discTotal;
  final bool discTagsRead;
  final int? durationMs, year;
  // Old libraries lazily read release years when their album is opened.
  final bool yearRead;
  final String? albumArtist, releaseDate, copyright;
  final bool albumDetailsRead;
  final AudioInfo info;
  // Source classification only: a removed file or revoked URI can still fail
  // when opened. Checking every source here would block library scrolling.
  bool get isLocalSource {
    if (file.trim().isEmpty) return false;
    if (p.isAbsolute(file)) return true;
    final scheme = Uri.tryParse(file)?.scheme.toLowerCase();
    return scheme == '' || scheme == 'file' || scheme == 'content';
  }

  bool get referencesOriginal =>
      file.startsWith('content://') || p.isAbsolute(file);
  String path(String root) => referencesOriginal ? file : p.join(root, file);
  String? artPath(String root) => art == null ? null : p.join(root, art!);
  MediaItem media(String root) => MediaItem(
    id: path(root),
    title: title,
    artist: artist,
    album: album,
    duration: durationMs == null ? null : Duration(milliseconds: durationMs!),
    artUri: art == null ? null : Uri.file(artPath(root)!),
    extras: {'trackId': id},
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'file': file,
    'title': title,
    'artist': artist,
    'album': album,
    'genre': genre,
    'added': added,
    'info': info.toJson(),
    'art': art,
    'artworkReadVersion': artworkReadVersion,
    'tagReadVersion': tagReadVersion,
    'tagReadError': tagReadError,
    'musicoletManaged': musicoletManaged,
    'sourceModified': sourceModified,
    'fullCoverArt': fullCoverArt,
    'durationMs': durationMs,
    'number': number,
    'discNumber': discNumber,
    'discTotal': discTotal,
    'discTagsRead': discTagsRead,
    'year': year,
    'yearRead': yearRead,
    'albumArtist': albumArtist,
    'releaseDate': releaseDate,
    'copyright': copyright,
    'albumDetailsRead': albumDetailsRead,
  };
  factory Track.fromJson(Map<String, dynamic> j) => Track(
    id: j['id'],
    file: j['file'],
    title: j['title'],
    artist: j['artist'],
    album: j['album'],
    genre: j['genre'],
    added: j['added'],
    info: AudioInfo.fromJson(j['info']),
    art: j['art'],
    artworkReadVersion: j['artworkReadVersion'] ?? 0,
    tagReadVersion: j['tagReadVersion'] ?? 0,
    tagReadError: j['tagReadError'],
    musicoletManaged: j['musicoletManaged'] ?? false,
    sourceModified: j['sourceModified'] ?? 0,
    fullCoverArt: j['fullCoverArt'],
    durationMs: j['durationMs'],
    number: j['number'] ?? 0,
    discNumber: j['discNumber'] ?? 0,
    discTotal: j['discTotal'] ?? 0,
    discTagsRead: j['discTagsRead'] ?? false,
    year: j['year'],
    yearRead: j['yearRead'] ?? false,
    albumArtist: j['albumArtist'],
    releaseDate: j['releaseDate'],
    copyright: j['copyright'],
    albumDetailsRead: j['albumDetailsRead'] ?? false,
  );
}

class Playlist {
  Playlist({required this.id, required this.name, List<String>? tracks})
    : tracks = tracks ?? [];
  final String id;
  String name;
  final List<String> tracks;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'tracks': tracks};
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    id: j['id'],
    name: j['name'],
    tracks: List<String>.from(j['tracks']),
  );
}
