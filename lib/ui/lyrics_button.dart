import 'package:flutter/material.dart';

import '../model/track.dart';
import '../services/lyrics.dart';

class LyricsButton extends StatefulWidget {
  const LyricsButton({
    super.key,
    required this.buttonKey,
    required this.track,
    required this.root,
    required this.color,
    required this.onOpen,
  });
  final Key buttonKey;
  final Track? track;
  final String root;
  final Color color;
  final VoidCallback onOpen;

  @override
  State<LyricsButton> createState() => _LyricsButtonState();
}

class _LyricsButtonState extends State<LyricsButton> {
  String? path;
  Future<String?>? lyrics;

  void _load() {
    path = widget.track?.path(widget.root);
    lyrics = path == null ? null : cachedEmbeddedLyrics(path!);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LyricsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.track?.path(widget.root) != path) _load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ValueKey(path),
    future: lyrics,
    builder: (context, snapshot) {
      final text = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final track = widget.track;
      final enabled = track != null && text != null && text.isNotEmpty;
      return IconButton(
        key: widget.buttonKey,
        tooltip: '가사',
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        color: widget.color,
        disabledColor: widget.color.withValues(alpha: .22),
        onPressed: enabled ? widget.onOpen : null,
        icon: const Icon(Icons.lyrics_outlined),
      );
    },
  );
}
