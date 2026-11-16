import 'album_details.dart';
import 'track.dart';

/// Library browsing uses album credits; song performer tags stay unchanged.
class ArtistGroups {
  ArtistGroups(Iterable<Track> tracks) {
    for (final track in tracks) {
      final artist = title(track);
      final group = normalizeArtist(artist);
      _keys[track] = group;
      _labels.putIfAbsent(group, () => artist);
    }
  }

  final Map<Track, String> _keys = {};
  final Map<String, String> _labels = {};

  static String title(Track track) {
    final albumArtist = track.albumArtist?.trim();
    final artist = albumArtist != null && albumArtist.isNotEmpty
        ? albumArtist
        : track.artist.trim();
    return artist.isEmpty
        ? '알 수 없는 아티스트'
        : artist.replaceAll(RegExp(r'\s+'), ' ');
  }

  String key(Track track) => _keys[track] ?? normalizeArtist(title(track));
  String label(String key) => _labels[key] ?? '알 수 없는 아티스트';
}
