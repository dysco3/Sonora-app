import 'dart:convert';

import 'track.dart';
import 'release_date.dart';
import 'music_name_order.dart';

/// Album identity does not depend on a song's performer/featured artist.
/// Existing libraries use the same rule without rewriting their metadata.
class AlbumGroups {
  AlbumGroups(Iterable<Track> tracks) {
    final dates = <String, Set<String>>{};
    for (final track in tracks) {
      final album = key(track);
      _labels.putIfAbsent(album, () => title(track));
      final date =
          normalizeReleaseDate(track.releaseDate) ??
          (track.year != null && track.year! > 0 && track.year! <= 9999
              ? '${track.year}'.padLeft(4, '0')
              : null);
      if (date != null) (dates[album] ??= {}).add(date);
    }
    for (final entry in dates.entries) {
      // Prefer a precise date over a year/month prefix from another track.
      final values =
          entry.value
              .where(
                (date) =>
                    !entry.value.any((other) => other.startsWith('$date-')),
              )
              .toList()
            ..sort();
      _releaseDates[entry.key] = values.first;
    }
  }

  final Map<String, String> _labels = {};
  final Map<String, String> _releaseDates = {};
  final Map<Track, String> _keys = {};
  final _nameOrder = MusicNameOrder();
  static final _whitespace = RegExp(r'\s+');
  static String _spacing(String text) =>
      text.trim().replaceAll(_whitespace, ' ');
  static String _normalized(String text) => _spacing(text).toLowerCase();
  static String title(Track track) =>
      _spacing(track.album).isEmpty ? '알 수 없는 앨범' : _spacing(track.album);

  // Track is immutable. Normalize its album once instead of during each tile
  // layout when a long library is scrolling.
  String key(Track track) => _keys.putIfAbsent(track, () => _makeKey(track));

  static String _makeKey(Track track) {
    final album = _normalized(title(track));
    // Missing album tags must not merge every untagged artist into one album.
    final unknown = album == '알 수 없는 앨범';
    return jsonEncode([album, unknown ? _normalized(track.artist) : '']);
  }

  /// Compare cached album metadata without scanning tracks during scrolling.
  int newestFirst(String a, String b) {
    final left = _releaseDates[a], right = _releaseDates[b];
    if (left != null && right == null) return -1;
    if (left == null && right != null) return 1;
    if (left != null && right != null) {
      final date = right.compareTo(left);
      if (date != 0) return date;
    }
    final title = _nameOrder.compare(label(a), label(b));
    return title == 0 ? a.compareTo(b) : title;
  }

  String label(String key) => _labels[key] ?? '알 수 없는 앨범';
}
