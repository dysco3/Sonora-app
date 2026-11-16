import 'release_date.dart';
import 'track.dart';

String normalizeArtist(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

class AlbumDisc {
  const AlbumDisc(this.number, this.tracks);
  final int number;
  final List<Track> tracks;
}

class AlbumDetails {
  AlbumDetails(this.tracks);
  final List<Track> tracks;

  static int discOf(Track track) => track.discNumber > 0 ? track.discNumber : 1;
  late final List<Track> orderedTracks =
      (tracks.indexed.toList()..sort((a, b) {
            final disc = discOf(a.$2).compareTo(discOf(b.$2));
            if (disc != 0) return disc;
            final number = a.$2.number.compareTo(b.$2.number);
            return number == 0 ? a.$1.compareTo(b.$1) : number;
          }))
          .map((entry) => entry.$2)
          .toList();
  late final List<AlbumDisc> discs = () {
    final groups = <int, List<Track>>{};
    for (final track in orderedTracks) {
      groups.putIfAbsent(discOf(track), () => []).add(track);
    }
    return groups.entries
        .map((entry) => AlbumDisc(entry.key, entry.value))
        .toList();
  }();
  bool get isMultiDisc =>
      discs.length > 1 ||
      tracks.any((track) => track.discNumber > 1 || track.discTotal > 1);

  List<String> unique(Iterable<String> values) {
    final result = <String, String>{};
    for (final text in values) {
      final key = normalizeArtist(text);
      if (key.isNotEmpty) result.putIfAbsent(key, () => text.trim());
    }
    return result.values.toList();
  }

  late final String? creditedArtist = _creditedArtist();

  String? _creditedArtist() {
    final explicit = unique(tracks.map((t) => t.albumArtist ?? ''));
    if (explicit.length == 1) return explicit.single;
    if (explicit.length > 1) return null;
    final artists = unique(tracks.map((t) => t.artist));
    return artists.length == 1 && artists.single != '알 수 없는 아티스트'
        ? artists.single
        : null;
  }

  String get artistLabel =>
      creditedArtist ??
      (unique(tracks.map((t) => t.artist)).every((s) => s == '알 수 없는 아티스트')
          ? '알 수 없는 아티스트'
          : '여러 아티스트');

  bool showTrackArtist(Track track) {
    final albumArtist = creditedArtist;
    return track.artist.trim().isNotEmpty &&
        (albumArtist == null ||
            normalizeArtist(track.artist) != normalizeArtist(albumArtist));
  }

  String get genre {
    final genres = unique(tracks.map((t) => t.genre))
        .where(
          (g) => !{
            '미분류',
            'unknown',
            'unknown genre',
            '알 수 없는 장르',
          }.contains(g.toLowerCase()),
        )
        .toList();
    return genres.isEmpty ? '미분류' : genres.join(' / ');
  }

  String? get yearLabel {
    final years =
        tracks
            .map((track) {
              final date = normalizeReleaseDate(track.releaseDate);
              return date == null
                  ? track.year
                  : int.parse(date.split('-').first);
            })
            .whereType<int>()
            .where((year) => year > 0 && year <= 9999)
            .toSet()
            .toList()
          ..sort();
    if (years.isEmpty) return null;
    return years.length == 1
        ? '${years.single}'
        : '${years.first}–${years.last}';
  }

  String get summary => [genre, ?yearLabel].join(' · ');

  // Preserve the source labels and deduplicate across codecs (e.g. FLAC/ALAC).
  late final List<AudioInfo> qualities = () {
    final labels = <String, AudioInfo>{};
    for (final track in orderedTracks) {
      labels.putIfAbsent(track.info.label, () => track.info);
    }
    int priority(AudioInfo info) => info.atmos
        ? 0
        : info.codec == 'E-AC-3'
        ? 1
        : info.codec == 'AC-3'
        ? 2
        : 3;
    return [
      for (var rank = 0; rank < 4; rank++)
        ...labels.values.where((info) => priority(info) == rank),
    ];
  }();

  String? get releaseLabel {
    final dates = tracks
        .map(
          (t) =>
              normalizeReleaseDate(t.releaseDate) ??
              (t.year != null && t.year! > 0 && t.year! <= 9999
                  ? '${t.year}'.padLeft(4, '0')
                  : null),
        )
        .whereType<String>()
        .toSet()
        .toList();
    // A less precise tag within the same date adds no second release date.
    final all = List<String>.of(dates);
    dates.removeWhere((date) => all.any((other) => other.startsWith('$date-')));
    dates.sort();
    if (dates.isEmpty) return null;
    if (dates.length == 1) return formatReleaseDate(dates.single);
    return '${formatReleaseDate(dates.first)} – ${formatReleaseDate(dates.last)}';
  }

  String get countAndTime {
    if (tracks.any((t) => t.durationMs == null)) return '${tracks.length}곡';
    final totalMs = tracks.fold<int>(0, (sum, t) => sum + t.durationMs!);
    final minutes = (totalMs / Duration.millisecondsPerMinute).round();
    return '${tracks.length}곡 · $minutes분';
  }

  List<String> get copyrights => unique(tracks.map((t) => t.copyright ?? ''));
}
