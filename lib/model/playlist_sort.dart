import 'track.dart';
import 'music_name_order.dart';

enum PlaylistSort {
  title('제목순'),
  artist('아티스트순'),
  album('앨범순'),
  recentlyAdded('최근 추가순');

  const PlaylistSort(this.label);
  final String label;
}

List<Track> sortedPlaylistTracks(List<Track> tracks, PlaylistSort sort) {
  final rows = tracks.indexed.toList();
  final names = MusicNameOrder();
  rows.sort((a, b) {
    final order = switch (sort) {
      PlaylistSort.title => names.compare(a.$2.title, b.$2.title),
      PlaylistSort.artist => names.compare(a.$2.artist, b.$2.artist),
      PlaylistSort.album => names.compare(a.$2.album, b.$2.album),
      PlaylistSort.recentlyAdded => b.$2.added.compareTo(a.$2.added),
    };
    return order == 0 ? a.$1.compareTo(b.$1) : order;
  });
  return rows.map((row) => row.$2).toList();
}
