import 'package:flutter/material.dart';

import '../model/track.dart';
import '../model/music_name_order.dart';

Future<List<Track>?> showPlaylistSongPicker({
  required BuildContext context,
  required String name,
  required List<Track> tracks,
  required Set<String> existingIds,
}) {
  final sorted = sortedByMusicName(tracks, (track) => track.title);
  return showModalBottomSheet<List<Track>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .85,
      child: PlaylistSongPicker(
        name: name,
        tracks: sorted,
        existingIds: existingIds,
      ),
    ),
  );
}

class PlaylistSongPicker extends StatefulWidget {
  const PlaylistSongPicker({
    super.key,
    required this.name,
    required this.tracks,
    required this.existingIds,
  });
  final String name;
  final List<Track> tracks;
  final Set<String> existingIds;

  @override
  State<PlaylistSongPicker> createState() => _PlaylistSongPickerState();
}

class _PlaylistSongPickerState extends State<PlaylistSongPicker> {
  String query = '';
  final selected = <String, Track>{};

  @override
  Widget build(BuildContext context) {
    final search = query.trim().toLowerCase();
    final rows = widget.tracks
        .where(
          (t) => '${t.title} ${t.artist} ${t.album}'.toLowerCase().contains(
            search,
          ),
        )
        .toList();
    final selectable = rows
        .where((track) => !widget.existingIds.contains(track.id))
        .toList();
    final allSelected =
        selectable.isNotEmpty &&
        selectable.every((track) => selected.containsKey(track.id));
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            ListTile(
              title: const Text('보관함에서 추가하기'),
              subtitle: Text(widget.name),
              trailing: IconButton(
                tooltip: '취소',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '노래, 아티스트, 앨범 검색',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${selected.length}곡 선택',
                      style: const TextStyle(color: Colors.white54),
                    ),
                  ),
                  TextButton(
                    key: const Key('playlist-select-all'),
                    onPressed: selectable.isEmpty
                        ? null
                        : () => setState(() {
                            for (final track in selectable) {
                              if (allSelected) {
                                selected.remove(track.id);
                              } else {
                                selected.putIfAbsent(track.id, () => track);
                              }
                            }
                          }),
                    child: Text(allSelected ? '전체 해제' : '전체 선택'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        widget.tracks.isEmpty
                            ? '보관함에 음악을 먼저 추가하세요'
                            : '검색 결과가 없습니다',
                      ),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final track = rows[index];
                        final added = widget.existingIds.contains(track.id);
                        return CheckboxListTile(
                          key: ValueKey('playlist-pick-${track.id}'),
                          title: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            added ? '${track.artist} · 추가됨' : track.artist,
                          ),
                          value: added || selected.containsKey(track.id),
                          onChanged: added
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    selected[track.id] = track;
                                  } else {
                                    selected.remove(track.id);
                                  }
                                }),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('playlist-confirm-add'),
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(context, selected.values.toList()),
                  child: Text(
                    selected.isEmpty ? '추가' : '${selected.length}곡 추가',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
