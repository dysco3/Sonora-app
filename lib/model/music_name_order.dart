/// Name ordering shared by library browsing, playlist sorting and song picking.
/// Case is ignored. Each kana sorts hiragana first, then matching katakana,
/// before moving to the next kana: あ… → ア… → い… → イ… .
class MusicNameOrder {
  final Map<String, List<int>> _keys = {};

  int compare(String a, String b) {
    final left = _keys.putIfAbsent(a, () => _key(a));
    final right = _keys.putIfAbsent(b, () => _key(b));
    final length = left.length < right.length ? left.length : right.length;
    for (int i = 0; i < length; i++) {
      final order = left[i].compareTo(right[i]);
      if (order != 0) return order;
    }
    return left.length.compareTo(right.length);
  }

  static const _voicedBases = {
    0x304b,
    0x304d,
    0x304f,
    0x3051,
    0x3053,
    0x3055,
    0x3057,
    0x3059,
    0x305b,
    0x305d,
    0x305f,
    0x3061,
    0x3064,
    0x3066,
    0x3068,
    0x306f,
    0x3072,
    0x3075,
    0x3078,
    0x307b,
  };
  static const _semiVoicedBases = {0x306f, 0x3072, 0x3075, 0x3078, 0x307b};

  static List<int> _key(String text) {
    final runes = text.toLowerCase().runes.toList();
    final result = <int>[];
    for (int i = 0; i < runes.length; i++) {
      var rune = runes[i];
      final katakana = rune >= 0x30a1 && rune <= 0x30f6;
      if (katakana) rune -= 0x60;
      // Filesystem names may use decomposed dakuten/handakuten. Give them the
      // same key as the precomposed spelling, preserving the original display.
      if (i + 1 < runes.length) {
        if (runes[i + 1] == 0x3099) {
          if (rune == 0x3046) {
            rune = 0x3094;
            i++;
          } else if (_voicedBases.contains(rune)) {
            rune++;
            i++;
          }
        } else if (runes[i + 1] == 0x309a && _semiVoicedBases.contains(rune)) {
          rune += 2;
          i++;
        }
      }
      result.add(rune * 2 + (katakana ? 1 : 0));
    }
    return result;
  }
}

/// Stable ties keep prior order; keys are cached only for this sorting pass.
List<T> sortedByMusicName<T>(Iterable<T> values, String Function(T) label) {
  final order = MusicNameOrder();
  final rows = values.indexed
      .map((row) => (row.$1, row.$2, label(row.$2)))
      .toList();
  rows.sort((a, b) {
    final comparison = order.compare(a.$3, b.$3);
    return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
  });
  return rows.map((row) => row.$2).toList();
}
