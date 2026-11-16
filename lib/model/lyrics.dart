/// A timestamp can contain several simultaneous lines (for example a duet).
class LyricCue {
  const LyricCue(this.start, this.lines);
  final Duration start;
  final List<String> lines;
  String get text => lines.join('\n');
}

/// A displayed line can have genuine timestamps, or remain purely textual.
class LyricDisplayLine {
  const LyricDisplayLine(this.text, this.cueIndices);
  final String text;
  final List<int> cueIndices;
  bool get isTimed => cueIndices.isNotEmpty;
  bool isActive(int cue) => cueIndices.contains(cue);
}

/// Embedded LRC, mixed timed/plain lines, or unchanged plain-text lyrics.
class LyricsDocument {
  LyricsDocument._(
    this.plainText,
    this.cues,
    this.displayLines,
    this.hasUntimedLines,
  ) {
    final first = List<int>.filled(cues.length, -1);
    for (var i = 0; i < displayLines.length; i++) {
      for (final cue in displayLines[i].cueIndices) {
        if (first[cue] < 0) first[cue] = i;
      }
    }
    _firstDisplayLine = List.unmodifiable(first);
  }
  final String plainText;
  final List<LyricCue> cues;
  final List<LyricDisplayLine> displayLines;
  final bool hasUntimedLines;
  late final List<int> _firstDisplayLine;
  bool get isTimed => cues.isNotEmpty;
  int displayIndexForCue(int cue) =>
      cue < 0 || cue >= cues.length ? -1 : _firstDisplayLine[cue];

  static final _timestamp = RegExp(r'\[(\d+):([0-5]\d)(?:\.(\d{1,3}))?\]');
  static final _offset = RegExp(
    r'^\[offset:\s*([+-]?\d+)\s*\]$',
    caseSensitive: false,
  );
  static final _metadata = RegExp(
    r'^\[(?:ar|al|ti|au|by|length|offset|re|ve|id):[^\]]*\]$',
    caseSensitive: false,
  );
  static final _wordTime = RegExp(r'<\d+:[0-5]\d(?:\.\d{1,3})?>');

  factory LyricsDocument.parse(
    String source, {
    bool preserveLineBreaks = false,
  }) {
    final rows = <({int time, int order, String text})>[];
    final sourceLines = <({String text, List<int> times})>[];
    var hasPlainText = false;
    var offset = 0;
    var order = 0;
    var parsedSource = source.replaceAll('\uFEFF', '');
    if (preserveLineBreaks) {
      parsedSource = parsedSource
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
    }
    for (final raw in parsedSource.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      final adjustment = _offset.firstMatch(line);
      if (adjustment != null) {
        offset = (int.tryParse(adjustment[1]!) ?? 0).clamp(
          -60000000000,
          60000000000,
        );
        continue;
      }
      if (_metadata.hasMatch(line)) continue;
      // Only leading timestamps define cues. Brackets within lyrics stay text.
      final stamps = <RegExpMatch>[];
      var end = 0;
      for (final stamp in _timestamp.allMatches(line)) {
        if (stamp.start != end) break;
        stamps.add(stamp);
        end = stamp.end;
      }
      final times = <int>[];
      for (final stamp in stamps) {
        final minutes = int.tryParse(stamp[1]!);
        if (minutes == null || minutes > 1000000) continue;
        final fraction = (stamp[3] ?? '').padRight(3, '0');
        times.add(
          minutes * 60000 + int.parse(stamp[2]!) * 1000 + int.parse(fraction),
        );
      }
      if (times.isEmpty) {
        // Preserve ordinary text and malformed timing as text, never guess times.
        sourceLines.add((
          text: preserveLineBreaks ? _expandBreaks(raw) : raw,
          times: const [],
        ));
        if (line.isNotEmpty) hasPlainText = true;
        continue;
      }
      final content = line.substring(end).trim().replaceAll(_wordTime, '');
      final text = preserveLineBreaks ? _expandBreaks(content) : content;
      sourceLines.add((text: text, times: times));
      for (final time in times) {
        rows.add((time: time, order: order++, text: text));
      }
    }
    // In LRC, a positive offset advances the lyrics by that many milliseconds.
    final adjusted =
        rows
            .map(
              (row) => (
                time: (row.time - offset).clamp(0, 0x7fffffffffffffff),
                order: row.order,
                text: row.text,
              ),
            )
            .toList()
          ..sort((a, b) {
            final comparison = a.time.compareTo(b.time);
            return comparison != 0 ? comparison : a.order.compareTo(b.order);
          });
    final cues = <LyricCue>[];
    for (var i = 0; i < adjusted.length;) {
      final time = adjusted[i].time;
      final lines = <String>[];
      while (i < adjusted.length && adjusted[i].time == time) {
        lines.add(adjusted[i++].text);
      }
      cues.add(
        LyricCue(Duration(milliseconds: time), List.unmodifiable(lines)),
      );
    }
    final mixed = hasPlainText && cues.isNotEmpty;
    final display = <LyricDisplayLine>[];
    if (mixed || (preserveLineBreaks && cues.isNotEmpty)) {
      final cueByTime = {
        for (var i = 0; i < cues.length; i++) cues[i].start.inMilliseconds: i,
      };
      // Keep untimed translations, introductions and stanza breaks in their
      // original positions. Their cue lists stay empty, so they cannot seek or
      // acquire fabricated timing. Repeated stamps still use the real timeline.
      for (final line in sourceLines) {
        final indices =
            line.times
                .map(
                  (time) =>
                      cueByTime[(time - offset).clamp(0, 0x7fffffffffffffff)]!,
                )
                .toSet()
                .toList()
              ..sort();
        display.add(LyricDisplayLine(line.text, List.unmodifiable(indices)));
      }
    } else {
      for (var i = 0; i < cues.length; i++) {
        display.add(LyricDisplayLine(cues[i].text, List.unmodifiable([i])));
      }
    }
    return LyricsDocument._(
      source,
      List.unmodifiable(cues),
      List.unmodifiable(display),
      mixed,
    );
  }

  // Expand only within a displayed lyric, so an inline break keeps its genuine
  // timestamp. Never assign the surrounding time to separate untimed rows.
  static String _expandBreaks(String text) => text
      .replaceAll(r'\r\n', '\n')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\r', '\n');

  /// Binary search handles seeks, repeat and positions before the first cue.
  int activeIndex(Duration position) {
    if (position.isNegative) return -1;
    // LRC resolves to milliseconds. Native PCM seek can land one sample before
    // its target (for example 5.999977s for 6s at 44.1kHz); round only sub-ms
    // precision so a paused tap selects that cue without moving the audio.
    final milliseconds = (position.inMicroseconds + 500) ~/ 1000;
    var low = 0;
    var high = cues.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (cues[middle].start.inMilliseconds <= milliseconds) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }
}
