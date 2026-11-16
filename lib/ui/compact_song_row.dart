import 'package:flutter/material.dart';

import '../model/track.dart';

/// The same compact, 48-point artwork row in songs, playlists and editing.
class CompactSongRow extends StatelessWidget {
  const CompactSongRow({
    super.key,
    required this.track,
    required this.artwork,
    required this.onTap,
    this.prefix,
    this.trailing,
    this.selected = false,
  });
  final Track track;
  final Widget artwork;
  final VoidCallback? onTap;
  final Widget? prefix;
  final Widget? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ListTile(
        visualDensity: VisualDensity.standard,
        minTileHeight: 56,
        isThreeLine: false,
        minVerticalPadding: 2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        horizontalTitleGap: prefix == null ? 12 : 8,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (prefix != null) ...[
              SizedBox(width: 32, child: prefix),
              const SizedBox(width: 8),
            ],
            SizedBox(width: 48, height: 48, child: artwork),
          ],
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, height: 1.2),
            ),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 14,
                height: 1.2,
              ),
            ),
            Text(
              track.info.label,
              key: ValueKey('song-quality-${track.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 12,
                height: 1.2,
              ),
            ),
          ],
        ),
        selected: selected,
        selectedColor: Colors.white,
        onTap: onTap,
        trailing: trailing,
      ),
      const SizedBox(height: 1),
    ],
  );
}
