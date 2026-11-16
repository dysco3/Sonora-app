import 'package:flutter/material.dart';

import '../model/track.dart';
import '../services/library.dart';
import 'compact_song_row.dart';
import 'playlist_song_picker.dart';

class PlaylistEditor extends StatefulWidget {
  const PlaylistEditor({
    super.key,
    required this.library,
    required this.playlist,
    required this.artworkBuilder,
  });
  final Library library;
  final Playlist playlist;
  final Widget Function(Track track) artworkBuilder;

  @override
  State<PlaylistEditor> createState() => _PlaylistEditorState();
}

class _PlaylistEditorState extends State<PlaylistEditor> {
  late final draft = List<Track>.of(
    widget.library.playlistTracks(widget.playlist),
  );
  final selected = <String>{};
  bool saving = false;

  Future<void> addSongs() async {
    final picked = await showPlaylistSongPicker(
      context: context,
      name: widget.playlist.name,
      tracks: widget.library.tracks,
      existingIds: draft.map((track) => track.id).toSet(),
    );
    if (!mounted || picked == null) return;
    setState(() {
      final existing = draft.map((track) => track.id).toSet();
      draft.addAll(picked.where((track) => existing.add(track.id)));
    });
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.library.updatePlaylistTracks(
        widget.playlist,
        draft.map((track) => track.id),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        Navigator.pop(context);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('편집 내용을 저장하지 못했습니다: $error')));
    }
  }

  ButtonStyle get roundButtonStyle => IconButton.styleFrom(
    fixedSize: const Size(52, 52),
    foregroundColor: Colors.white,
    backgroundColor: Colors.white.withValues(alpha: .12),
    disabledForegroundColor: Colors.white38,
    disabledBackgroundColor: Colors.white.withValues(alpha: .06),
    shape: CircleBorder(
      side: BorderSide(color: Colors.white.withValues(alpha: .16)),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !saving,
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '편집 취소',
          onPressed: saving ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_ios_new),
        ),
        title: Text(widget.playlist.name),
        actions: [
          TextButton(
            key: const Key('playlist-edit-done'),
            onPressed: saving ? null : save,
            child: Text(saving ? '저장 중' : '완료'),
          ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: saving,
        child: Stack(
          children: [
            if (draft.isEmpty)
              const Center(child: Text('재생목록에 곡을 추가하세요'))
            else
              _PlaylistDragOverlay(
                child: ReorderableListView.builder(
                  key: const Key('playlist-edit-list'),
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.only(bottom: 112),
                  itemCount: draft.length,
                  onReorderItem: (oldIndex, newIndex) => setState(() {
                    draft.insert(newIndex, draft.removeAt(oldIndex));
                  }),
                  itemBuilder: (context, index) {
                    final track = draft[index];
                    final checked = selected.contains(track.id);
                    return CompactSongRow(
                      key: ValueKey('playlist-edit-${track.id}'),
                      track: track,
                      artwork: widget.artworkBuilder(track),
                      selected: checked,
                      prefix: Icon(
                        checked ? Icons.check_circle : Icons.circle_outlined,
                        color: checked
                            ? Theme.of(context).colorScheme.primary
                            : Colors.white38,
                        size: 24,
                      ),
                      onTap: () => setState(() {
                        if (!selected.add(track.id)) selected.remove(track.id);
                      }),
                      trailing: ReorderableDragStartListener(
                        key: ValueKey('playlist-drag-${track.id}'),
                        index: index,
                        child: Semantics(
                          label: '곡 순서 이동',
                          child: const SizedBox(
                            width: 40,
                            height: 48,
                            child: Icon(Icons.menu, color: Colors.white38),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 16,
              child: SafeArea(
                top: false,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      key: const Key('playlist-edit-delete'),
                      tooltip: '선택한 곡 삭제',
                      style: roundButtonStyle,
                      onPressed: selected.isEmpty
                          ? null
                          : () => setState(() {
                              draft.removeWhere(
                                (track) => selected.contains(track.id),
                              );
                              selected.clear();
                            }),
                      icon: const Icon(Icons.delete_outline, size: 28),
                    ),
                    IconButton(
                      key: const Key('playlist-edit-add'),
                      tooltip: '보관함에서 추가',
                      style: roundButtonStyle,
                      onPressed: widget.library.tracks.isEmpty
                          ? null
                          : addSongs,
                      icon: const Icon(Icons.add, size: 30),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Keep the reorder proxy inside the list's layer, below the editor controls.
/// Its default appearance and drag animation still belong to ReorderableListView.
class _PlaylistDragOverlay extends StatefulWidget {
  const _PlaylistDragOverlay({required this.child});

  final Widget child;

  @override
  State<_PlaylistDragOverlay> createState() => _PlaylistDragOverlayState();
}

class _PlaylistDragOverlayState extends State<_PlaylistDragOverlay> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(covariant _PlaylistDragOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ClipRect(child: Overlay(initialEntries: [_entry]));
}
