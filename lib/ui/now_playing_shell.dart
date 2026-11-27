part of 'app.dart';

enum _PlaybackPane { cover, lyrics, queue }

/// One player page owns the presentation, panel content and fixed transport.
/// Switching a panel never creates another route or an overlay over controls.
class NowPlaying extends StatefulWidget {
  const NowPlaying({super.key, required this.library, required this.player});
  final Library library;
  final SonoraPlayer player;

  @override
  State<NowPlaying> createState() => _NowPlayingState();
}

class _NowPlayingState extends State<NowPlaying>
    with SingleTickerProviderStateMixin {
  late final AnimationController presentation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );
  late final CurvedAnimation movement = CurvedAnimation(
    parent: presentation,
    curve: Curves.fastOutSlowIn,
    reverseCurve: Curves.fastOutSlowIn.flipped,
  );
  _PlaybackPane pane = _PlaybackPane.cover;
  _PlaybackPane detail = _PlaybackPane.queue;

  void selectPane(_PlaybackPane value) {
    if (value == pane) return;
    setState(() {
      pane = value;
      if (value != _PlaybackPane.cover) detail = value;
    });
    final target = value == _PlaybackPane.cover ? 0.0 : 1.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      presentation.value = target;
    } else {
      if (target == 0) {
        presentation.reverse();
      } else {
        presentation.forward();
      }
    }
  }

  @override
  void dispose() {
    movement.dispose();
    presentation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: pane == _PlaybackPane.cover,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) selectPane(_PlaybackPane.cover);
    },
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xff242a28),
        body: ListenableBuilder(
          listenable: widget.library,
          builder: (context, _) => StreamBuilder<MediaItem?>(
            stream: widget.player.mediaItem,
            initialData: widget.player.mediaItem.value,
            builder: (context, snapshot) {
              final media = snapshot.data;
              final track = widget.library.tracks
                  .where((track) => track.id == media?.extras?['trackId'])
                  .firstOrNull;
              return _buildPage(context, media, track);
            },
          ),
        ),
      ),
    ),
  );

  Widget _buildPage(BuildContext context, MediaItem? media, Track? track) {
    final screen = MediaQuery.sizeOf(context);
    final safeTop = MediaQuery.viewPaddingOf(context).top;
    final side = screen.width < 380 ? 24.0 : 32.0;
    final width = math.min(540.0, screen.width - side * 2);
    final left = (screen.width - width) / 2;
    final headerTop = math.max(safeTop + 24, screen.height * .10);
    final smallCover = Rect.fromLTWH(left, headerTop, 56, 56);
    final titleTop = math.max(
      safeTop + 42,
      screen.height * NowPlayingLayout.titleTopFraction,
    );
    const titleStyle = TextStyle(
      color: _nowPlayingIvory,
      fontSize: 22,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: -.55,
    );
    const artistStyle = TextStyle(
      color: _nowPlayingMuted,
      fontSize: 17,
      height: 1.2,
    );
    double textHeight(
      String text,
      TextStyle style,
      int lines,
      double maxWidth,
    ) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: lines,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final titleHeight =
        textHeight(media?.title ?? '', titleStyle, 2, width - 38) +
        3 +
        textHeight(media?.artist ?? '', artistStyle, 1, width - 38);
    final compactHeight =
        textHeight(
          media?.title ?? '',
          titleStyle.copyWith(fontSize: 16, letterSpacing: 0),
          1,
          width - 68,
        ) +
        textHeight(
          media?.artist ?? '',
          artistStyle.copyWith(fontSize: 13),
          1,
          width - 68,
        );
    final largeTitle = Rect.fromLTWH(left, titleTop, width - 38, titleHeight);
    final smallTitle = Rect.fromLTWH(
      left + 68,
      headerTop + (56 - compactHeight) / 2,
      width - 68,
      compactHeight,
    );

    return AnimatedBuilder(
      animation: movement,
      builder: (context, _) {
        final progress = movement.value;
        final largeTitleOpacity = (1 - progress * 3).clamp(0.0, 1.0);
        final smallTitleOpacity = ((progress - .75) * 4).clamp(0.0, 1.0);
        final surfaceBounds = Rect.lerp(
          NowPlayingLayout.artworkRect(screen),
          smallCover,
          progress,
        )!;
        return Stack(
          key: const Key('now-playing-shell'),
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: _PlaybackBackdrop(track: track, root: widget.library.root),
            ),
            if (progress > 0)
              IgnorePointer(
                ignoring: pane == _PlaybackPane.cover || progress < .99,
                child: Opacity(
                  opacity: progress,
                  child: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    child: detail == _PlaybackPane.lyrics
                        ? LyricsScreen(
                            key: const PageStorageKey('player-lyrics-content'),
                            library: widget.library,
                            player: widget.player,
                            embedded: true,
                          )
                        : QueueScreen(
                            key: const PageStorageKey('player-queue-content'),
                            library: widget.library,
                            player: widget.player,
                            embedded: true,
                          ),
                  ),
                ),
              ),
            // Presentation is painted in this page, below the fixed transport.
            // Only the cover moves. The full-screen backdrop never shrinks or switches palettes.
            IgnorePointer(
              child: SizedBox.expand(
                key: const Key('now-playing-full-cover-artwork'),
                child: Stack(
                  children: [
                    Positioned.fromRect(
                      rect: surfaceBounds,
                      child: RepaintBoundary(
                        child: _PlaybackArtworkSurface(
                          key: const Key('playback-presentation-surface'),
                          backgroundFraction: 0,
                          artwork: Artwork(
                            track: track,
                            root: widget.library.root,
                            size: surfaceBounds.width,
                            cornerRadius: 10 * progress,
                            decodePixels: playbackArtworkPixels(
                              screen,
                              MediaQuery.devicePixelRatioOf(context),
                            ),
                            imageKey: const Key('now-playing-artwork-image'),
                            fit: BoxFit.contain,
                            alignment: Alignment.lerp(
                              Alignment.topCenter,
                              Alignment.center,
                              progress,
                            )!,
                            semanticLabel: '원본 앨범아트 전체',
                            errorArtwork: const _NowPlayingFallbackArt(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IgnorePointer(
              child: ClipPath(
                clipper: AlbumRevealClipper(surfaceBounds, 10 * progress),
                child: _PlaybackArtworkSurface(
                  backgroundFraction: 1,
                  paintArtwork: false,
                  paintBase: false,
                  artwork: Artwork(
                    track: track,
                    root: widget.library.root,
                    cornerRadius: 0,
                  ),
                ),
              ),
            ),
            if (media != null && progress < 1)
              Positioned.fromRect(
                rect: largeTitle,
                child: IgnorePointer(
                  child: Opacity(
                    key: const Key('playback-large-title-opacity'),
                    opacity: largeTitleOpacity,
                    child: _PlaybackTrackTitle(
                      key: const Key('playback-track-title'),
                      media: media,
                      titleStyle: titleStyle,
                      artistStyle: artistStyle,
                      lines: 2,
                      gap: 3,
                    ),
                  ),
                ),
              ),
            if (media != null && progress > 0)
              Positioned.fromRect(
                rect: smallTitle,
                child: IgnorePointer(
                  child: Opacity(
                    key: const Key('playback-compact-title-opacity'),
                    opacity: smallTitleOpacity,
                    child: _PlaybackTrackTitle(
                      key: const Key('playback-compact-track-title'),
                      media: media,
                      titleStyle: titleStyle.copyWith(
                        fontSize: 16,
                        letterSpacing: 0,
                      ),
                      artistStyle: artistStyle.copyWith(fontSize: 13),
                      lines: 1,
                      gap: 0,
                    ),
                  ),
                ),
              ),
            if (media == null && progress == 0)
              Positioned(
                top: titleTop,
                left: left,
                width: width,
                child: const Text('음악을 선택하세요', textAlign: TextAlign.center),
              ),
            if (media != null && progress < 1)
              Positioned(
                top: largeTitle.top,
                left: left + width - 38,
                width: 38,
                height: largeTitle.height,
                child: IgnorePointer(
                  ignoring: pane != _PlaybackPane.cover,
                  child: Opacity(
                    opacity: largeTitleOpacity,
                    child: IconButton(
                      key: const Key('now-playing-tag-editor'),
                      tooltip: '태그 편집',
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      constraints: const BoxConstraints.tightFor(
                        width: 38,
                        height: 44,
                      ),
                      alignment: Alignment.centerRight,
                      color: _nowPlayingMuted,
                      iconSize: 22,
                      onPressed: track == null
                          ? null
                          : () => showTrackTagEditor(
                              context,
                              library: widget.library,
                              player: widget.player,
                              track: track,
                            ),
                      icon: const Icon(Icons.info_outline),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: safeTop,
              left: (screen.width - 96) / 2,
              width: 96,
              height: 42,
              child: SizedBox(
                key: Key(
                  pane == _PlaybackPane.cover
                      ? 'now-playing-close-area'
                      : 'queue-close',
                ),
              ),
            ),
            if (progress > 0)
              Positioned(
                top: headerTop,
                left: left,
                width: width,
                height: 56,
                child: IgnorePointer(
                  child: SizedBox(
                    key: Key(
                      detail == _PlaybackPane.lyrics
                          ? 'lyrics-current-track'
                          : 'queue-current-track',
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: pane == _PlaybackPane.cover
                  ? screen.height * .55
                  : headerTop + 56,
              child: const _NowPlayingDragRegion(),
            ),
            if (media != null)
              _PlaybackTransport(
                key: const Key('playback-fixed-transport'),
                player: widget.player,
                track: track,
                root: widget.library.root,
                media: media,
                pane: pane,
                onPaneChanged: selectPane,
                top: math.max(
                  screen.height * NowPlayingLayout.seekCenterFraction - 12,
                  largeTitle.bottom,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A single lower-edge color and gradient remain behind every player pane.
class _PlaybackBackdrop extends StatelessWidget {
  const _PlaybackBackdrop({required this.track, required this.root});
  final Track? track;
  final String root;
  @override
  Widget build(BuildContext context) {
    final path = track?.artPath(root);
    final shade = _PlaybackArtworkSurface(
      backgroundFraction: 1,
      paintArtwork: false,
      paintBase: false,
      artwork: Artwork(track: track, root: root, cornerRadius: 0),
    );
    return SizedBox.expand(
      key: const Key('playback-backdrop'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (path == null)
            const _NowPlayingFallback()
          else
            FutureBuilder<Color>(
              key: ValueKey(path),
              future: nowPlayingArtworkEdgeTone(path),
              builder: (context, snapshot) => ColoredBox(
                key: const Key('playback-backdrop-color'),
                color: snapshot.data ?? const Color(0xff242a28),
              ),
            ),
          shade,
        ],
      ),
    );
  }
}

class _PlaybackTrackTitle extends StatelessWidget {
  const _PlaybackTrackTitle({
    super.key,
    required this.media,
    required this.titleStyle,
    required this.artistStyle,
    required this.lines,
    required this.gap,
  });
  final MediaItem media;
  final TextStyle titleStyle, artistStyle;
  final int lines;
  final double gap;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: OverflowBox(
      alignment: Alignment.topLeft,
      minHeight: 0,
      maxHeight: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            media.title,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          SizedBox(height: gap),
          Text(
            media.artist ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: artistStyle,
          ),
        ],
      ),
    ),
  );
}

/// This subtree stays mounted when presentation and content panes change.
class _PlaybackTransport extends StatelessWidget {
  const _PlaybackTransport({
    super.key,
    required this.player,
    required this.track,
    required this.root,
    required this.media,
    required this.pane,
    required this.onPaneChanged,
    required this.top,
  });
  final SonoraPlayer player;
  final Track? track;
  final String root;
  final MediaItem media;
  final _PlaybackPane pane;
  final ValueChanged<_PlaybackPane> onPaneChanged;
  final double top;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final side = screen.width < 380 ? 24.0 : 32.0;
    final width = math.min(540.0, screen.width - side * 2);
    final left = (screen.width - width) / 2;
    final seekTop = top;
    final labelsHeight = NowPlayingLayout.seekLabelsHeight(
      screen.height,
      MediaQuery.textScalerOf(context).scale(12) * 1.2,
    );
    final actionsGap = math.max(
      3.0,
      screen.height * NowPlayingLayout.actionsCenterFraction -
          (seekTop + 24 + math.max(48.0, labelsHeight) + 4 + 76 + 24),
    );
    final actionInset = (screen.width * .24 - left - 24)
        .clamp(0.0, math.max(0.0, (width - 144) / 2))
        .toDouble();
    final lyrics = pane == _PlaybackPane.lyrics;
    final queue = pane == _PlaybackPane.queue;
    final cover = pane == _PlaybackPane.cover;
    return Positioned(
      top: seekTop,
      left: left,
      width: width,
      bottom: MediaQuery.viewPaddingOf(context).bottom,
      child: SingleChildScrollView(
        child: Column(
          children: [
            SeekBar(
              player: player,
              duration: media.duration ?? Duration.zero,
              track: track,
              root: root,
              showThumb: false,
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 76,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: '이전 곡',
                    color: _nowPlayingIvory,
                    iconSize: 50,
                    onPressed: player.skipToPrevious,
                    icon: const Icon(Icons.fast_rewind_rounded),
                  ),
                  PlayButton(player: player, large: true, bare: true),
                  IconButton(
                    tooltip: '다음 곡',
                    color: _nowPlayingIvory,
                    iconSize: 50,
                    onPressed: player.skipToNext,
                    icon: const Icon(Icons.fast_forward_rounded),
                  ),
                ],
              ),
            ),
            SizedBox(height: actionsGap),
            StreamBuilder<PlaybackState>(
              stream: player.controlsState,
              initialData: player.playbackState.value,
              builder: (context, snapshot) {
                final state = snapshot.data;
                final repeated =
                    state?.repeatMode != null &&
                    state?.repeatMode != AudioServiceRepeatMode.none;
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: actionInset),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      key: const Key('now-playing-actions'),
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (lyrics)
                          IconButton(
                            key: const Key('lyrics-active-button'),
                            tooltip: '가사 닫기',
                            constraints: const BoxConstraints.tightFor(
                              width: 48,
                              height: 48,
                            ),
                            style: IconButton.styleFrom(
                              foregroundColor: const Color(0xff28243b),
                              backgroundColor: const Color(0xbfffffff),
                            ),
                            onPressed: () => onPaneChanged(_PlaybackPane.cover),
                            icon: const Icon(Icons.lyrics_outlined),
                          )
                        else
                          LyricsButton(
                            buttonKey: Key(
                              cover ? 'now-playing-lyrics' : 'queue-lyrics',
                            ),
                            track: track,
                            root: root,
                            color: _nowPlayingMuted,
                            onOpen: () => onPaneChanged(_PlaybackPane.lyrics),
                          ),
                        IconButton(
                          key: Key(
                            cover
                                ? 'now-playing-queue'
                                : lyrics
                                ? 'lyrics-queue-button'
                                : 'queue-active-button',
                          ),
                          tooltip: queue ? '재생 대기열 닫기' : '재생 대기열',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          color: _nowPlayingMuted,
                          style: queue
                              ? IconButton.styleFrom(
                                  foregroundColor: const Color(0xff28243b),
                                  backgroundColor: const Color(0xbfffffff),
                                )
                              : null,
                          onPressed: () => onPaneChanged(
                            queue ? _PlaybackPane.cover : _PlaybackPane.queue,
                          ),
                          icon: const Icon(Icons.queue_music_rounded),
                        ),
                        IconButton(
                          key: Key(
                            cover ? 'now-playing-repeat' : 'queue-repeat',
                          ),
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          tooltip: '반복: ${state?.repeatMode.name ?? 'none'}',
                          color: repeated ? _nowPlayingIvory : _nowPlayingMuted,
                          onPressed: playbackModesAvailable(player, state)
                              ? () => player.setRepeatMode(
                                  switch (state?.repeatMode ??
                                      AudioServiceRepeatMode.none) {
                                    AudioServiceRepeatMode.none =>
                                      AudioServiceRepeatMode.all,
                                    AudioServiceRepeatMode.all =>
                                      AudioServiceRepeatMode.one,
                                    _ => AudioServiceRepeatMode.none,
                                  },
                                )
                              : null,
                          icon: Icon(
                            state?.repeatMode == AudioServiceRepeatMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            StreamBuilder<PlaybackState>(
              stream: player.controlsState,
              builder: (context, snapshot) {
                final state = snapshot.data;
                return state?.processingState == AudioProcessingState.error
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          state?.errorMessage ?? '재생 오류',
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      )
                    : const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
  }
}
