import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../model/editable_track_tags.dart';
import '../model/track.dart';
import '../services/library.dart';
import '../services/player.dart';

const Color _accent = Color(0xffbded9a);
const Color _canvas = Color(0xff101612);
const Color _panel = Color(0xff1b241e);

Future<Track?> showTrackTagEditor(
  BuildContext context, {
  required Library library,
  required SonoraPlayer player,
  required Track track,
}) async {
  return Navigator.of(context).push<Track>(
    MaterialPageRoute<Track>(
      builder: (_) =>
          TrackTagEditor(library: library, player: player, track: track),
    ),
  );
}

class TrackTagEditor extends StatefulWidget {
  const TrackTagEditor({
    super.key,
    required this.library,
    required this.player,
    required this.track,
  });

  final Library library;
  final SonoraPlayer player;
  final Track track;

  @override
  State<TrackTagEditor> createState() => _TrackTagEditorState();
}

class _TrackTagEditorState extends State<TrackTagEditor> {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  final ScrollController scrollController = ScrollController();
  final Map<String, TextEditingController> controllers = {};
  EditableTrackTags? loaded;
  Uint8List? artwork;
  String? artworkMimeType;
  Object? error;
  bool saving = false;
  bool allowDiscard = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final EditableTrackTags tags = await widget.library.loadTrackTags(
        widget.track,
      );
      if (!mounted) return;
      loaded = tags;
      artwork = tags.artwork;
      artworkMimeType = tags.artworkMimeType;
      for (final MapEntry<String, String> entry in <String, String>{
        'title': tags.title,
        'album': tags.album,
        'artist': tags.artist,
        'albumArtist': tags.albumArtist,
        'composer': tags.composer,
        'genre': tags.genre,
        'lyricist': tags.lyricist,
        'trackNumber': tags.trackNumber,
        'trackTotal': tags.trackTotal,
        'discNumber': tags.discNumber,
        'discTotal': tags.discTotal,
        'year': tags.year,
        'comment': tags.comment,
        'lyrics': tags.lyrics,
        'copyright': tags.copyright,
      }.entries) {
        controllers[entry.key] = TextEditingController(text: entry.value)
          ..addListener(_changed);
      }
      setState(() {});
    } catch (caught) {
      if (!mounted) return;
      setState(() => error = caught);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get _dirty {
    final initial = loaded;
    if (initial == null || allowDiscard) return false;
    final before = initial.toMap();
    return controllers.entries.any(
          (entry) => entry.value.text != before[entry.key],
        ) ||
        !listEquals(artwork, initial.artwork) ||
        artworkMimeType != initial.artworkMimeType;
  }

  Future<void> _confirmDiscard() async {
    if (saving) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('변경사항을 버릴까요?'),
        content: const Text('저장하지 않은 태그 변경사항이 있습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('계속 편집'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('버리기'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => allowDiscard = true);
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    for (final TextEditingController controller in controllers.values) {
      controller.dispose();
    }
    scrollController.dispose();
    super.dispose();
  }

  TextEditingController _controller(String key) => controllers[key]!;

  Future<void> _editLyrics() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final String? lyrics = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) =>
            _EmbeddedLyricsEditor(initialValue: _controller('lyrics').text),
      ),
    );
    if (lyrics != null) _controller('lyrics').text = lyrics;
  }

  Future<void> _chooseArtwork() async {
    final PlatformFile? file = await FilePicker.pickFile(type: FileType.image);
    if (file == null || !mounted) return;
    final Uint8List bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      _message('선택한 이미지를 읽지 못했습니다.');
      return;
    }
    if (bytes.length > 20 * 1024 * 1024) {
      _message('앨범 표지는 20MB 이하 이미지를 선택해 주세요.');
      return;
    }
    final String extension = (file.extension ?? '').toLowerCase();
    setState(() {
      artwork = bytes;
      artworkMimeType = switch (extension) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
    });
  }

  Future<void> _save() async {
    if (saving || !formKey.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => saving = true);
    try {
      final EditableTrackTags tags = EditableTrackTags(
        title: _controller('title').text,
        album: _controller('album').text,
        artist: _controller('artist').text,
        albumArtist: _controller('albumArtist').text,
        composer: _controller('composer').text,
        genre: _controller('genre').text,
        lyricist: _controller('lyricist').text,
        trackNumber: _controller('trackNumber').text,
        trackTotal: _controller('trackTotal').text,
        discNumber: _controller('discNumber').text,
        discTotal: _controller('discTotal').text,
        year: _controller('year').text,
        comment: _controller('comment').text,
        lyrics: _controller('lyrics').text,
        copyright: _controller('copyright').text,
        artwork: artwork,
        artworkMimeType: artworkMimeType,
      );
      final Track updated = await widget.library.saveTrackTags(
        widget.track,
        tags,
      );
      widget.player.refreshTrackMetadata(updated, widget.library.root);
      if (mounted) Navigator.pop(context, updated);
    } catch (caught) {
      if (mounted) {
        setState(() => saving = false);
        _message('태그를 저장하지 못했습니다: $caught');
      }
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving && !_dirty,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) _confirmDiscard();
    },
    child: Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        backgroundColor: _panel,
        surfaceTintColor: Colors.transparent,
        title: const Text('태그 편집'),
        actions: [
          TextButton(
            key: const Key('tag-editor-save'),
            onPressed: loaded == null || saving ? null : _save,
            child: saving
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('저장'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: error != null
          ? _ErrorState(error: error!, retry: _load)
          : loaded == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Form(
                key: formKey,
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
                  children: [
                    _ArtworkEditor(
                      artwork: artwork,
                      choose: _chooseArtwork,
                      remove: artwork == null
                          ? null
                          : () => setState(() {
                              artwork = null;
                              artworkMimeType = null;
                            }),
                    ),
                    const SizedBox(height: 20),
                    TextButton.icon(
                      key: const Key('tag-editor-lyrics-button'),
                      onPressed: _editLyrics,
                      icon: const Icon(Icons.lyrics_outlined),
                      label: const Text('가사 편집'),
                    ),
                    const SizedBox(height: 18),
                    _field('제목', 'title', required: true),
                    _field('앨범', 'album'),
                    _field('아티스트', 'artist'),
                    _field('앨범 아티스트', 'albumArtist'),
                    _field('작곡가', 'composer'),
                    _field('장르', 'genre'),
                    _field('작사가', 'lyricist'),
                    Row(
                      children: [
                        Expanded(child: _numberField('트랙 번호', 'trackNumber')),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(10, 22, 10, 0),
                          child: Text('/'),
                        ),
                        Expanded(child: _numberField('전체 트랙', 'trackTotal')),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(child: _numberField('디스크 번호', 'discNumber')),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(10, 22, 10, 0),
                          child: Text('/'),
                        ),
                        Expanded(child: _numberField('전체 디스크', 'discTotal')),
                      ],
                    ),
                    _dateField(),
                    _field('저작권', 'copyright'),
                    _field('설명', 'comment', lines: 4),
                  ],
                ),
              ),
            ),
    ),
  );

  Widget _field(
    String label,
    String key, {
    bool required = false,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _controller(key),
      minLines: lines,
      maxLines: lines,
      textInputAction: lines == 1
          ? TextInputAction.next
          : TextInputAction.newline,
      decoration: InputDecoration(labelText: label),
      validator: required
          ? (String? value) =>
                value == null || value.trim().isEmpty ? '제목을 입력해 주세요.' : null
          : null,
    ),
  );

  Widget _numberField(String label, String key, {int? maxLength}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _controller(key),
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.next,
      maxLength: maxLength,
      buildCounter: maxLength == null
          ? null
          : (
              _, {
              required int currentLength,
              required bool isFocused,
              int? maxLength,
            }) => null,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _dateField() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: const Key('tag-editor-release-date'),
      controller: _controller('year'),
      keyboardType: TextInputType.datetime,
      textInputAction: TextInputAction.next,
      maxLength: 10,
      buildCounter: (
        _, {
        required int currentLength,
        required bool isFocused,
        int? maxLength,
      }) => null,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9-]'))],
      decoration: const InputDecoration(
        labelText: '발매일',
        hintText: 'YYYY-MM-DD',
      ),
      validator: (String? value) {
        final String text = value?.trim() ?? '';
        if (text.isEmpty) return null;
        final RegExpMatch? match = RegExp(r'^(\d{4})(?:-(\d{2})-(\d{2}))?$')
            .firstMatch(text);
        if (match == null) return 'YYYY 또는 YYYY-MM-DD 형식으로 입력해 주세요.';
        if (match[2] == null) return null;
        final int year = int.parse(match[1]!);
        final int month = int.parse(match[2]!);
        final int day = int.parse(match[3]!);
        final DateTime date = DateTime(year, month, day);
        if (date.year != year || date.month != month || date.day != day) {
          return '올바른 날짜를 입력해 주세요.';
        }
        return null;
      },
    ),
  );
}

class _EmbeddedLyricsEditor extends StatefulWidget {
  const _EmbeddedLyricsEditor({required this.initialValue});

  final String initialValue;

  @override
  State<_EmbeddedLyricsEditor> createState() => _EmbeddedLyricsEditorState();
}

class _EmbeddedLyricsEditorState extends State<_EmbeddedLyricsEditor> {
  late final TextEditingController controller;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const Key('embedded-lyrics-editor'),
    backgroundColor: _canvas,
    appBar: AppBar(
      backgroundColor: _panel,
      surfaceTintColor: Colors.transparent,
      title: const Text('가사 편집'),
      actions: [
        TextButton(
          key: const Key('embedded-lyrics-done'),
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('완료'),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: TextField(
          key: const Key('embedded-lyrics-field'),
          controller: controller,
          expands: true,
          minLines: null,
          maxLines: null,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
            alignLabelWithHint: true,
            labelText: '가사',
            hintText: '파일에 저장할 가사를 입력하세요.',
          ),
        ),
      ),
    ),
  );
}

class _ArtworkEditor extends StatelessWidget {
  const _ArtworkEditor({
    required this.artwork,
    required this.choose,
    required this.remove,
  });

  final Uint8List? artwork;
  final VoidCallback choose;
  final VoidCallback? remove;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      dimension: 220,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: _panel,
              child: artwork == null
                  ? const Icon(Icons.album, size: 92, color: Colors.white24)
                  : Image.memory(artwork!, fit: BoxFit.cover),
            ),
          ),
          Positioned(
            right: 8,
            bottom: 8,
            child: Row(
              children: [
                _ArtworkButton(
                  tooltip: '앨범 표지 변경',
                  icon: Icons.edit,
                  onPressed: choose,
                ),
                if (remove != null) ...[
                  const SizedBox(width: 8),
                  _ArtworkButton(
                    tooltip: '앨범 표지 삭제',
                    icon: Icons.delete_outline,
                    onPressed: remove!,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _ArtworkButton extends StatelessWidget {
  const _ArtworkButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: .72),
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: tooltip,
      color: _accent,
      onPressed: onPressed,
      icon: Icon(icon),
    ),
  );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.retry});

  final Object error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 42),
          const SizedBox(height: 12),
          Text('태그를 불러오지 못했습니다.\n$error', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: retry, child: const Text('다시 시도')),
        ],
      ),
    ),
  );
}
