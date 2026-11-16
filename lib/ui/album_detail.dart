import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/track.dart';
import '../model/album_details.dart';
import '../services/player.dart';
import 'artwork_image.dart';
import 'album_artwork_background.dart';
import 'floating_mini_player.dart';
import 'album_quality_summary.dart';

/// Grow the album backdrop and details together; bottom controls stay fixed.
class AlbumDetailRoute extends PageRouteBuilder<void> {
  AlbumDetailRoute({
    required WidgetBuilder builder,
    Rect? sourceRect,
    bool reduceMotion = false,
  }) : super(
         transitionDuration: reduceMotion
             ? Duration.zero
             : const Duration(milliseconds: 550),
         reverseTransitionDuration: reduceMotion
             ? Duration.zero
             : const Duration(milliseconds: 380),
         pageBuilder: (context, animation, _) => HeroMode(
           enabled: false,
           child: AlbumRouteMotion(
             animation: animation,
             sourceRect: sourceRect,
             child: builder(context),
           ),
         ),
         transitionsBuilder: (_, _, _, child) => child,
       );
}

/// The backdrop and detail content share this motion; bottom controls stay fixed.
class AlbumRouteMotion extends InheritedWidget {
  const AlbumRouteMotion({
    super.key,
    required this.animation,
    required this.sourceRect,
    required super.child,
  });
  final Animation<double> animation;
  final Rect? sourceRect;
  static AlbumRouteMotion? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AlbumRouteMotion>();
  @override
  bool updateShouldNotify(AlbumRouteMotion old) =>
      animation != old.animation || sourceRect != old.sourceRect;
}

class AlbumWindowTransition extends StatefulWidget {
  const AlbumWindowTransition({
    super.key,
    required this.animation,
    required this.child,
    this.sourceRect,
    this.viewportSize,
  });
  final Animation<double> animation;
  final Rect? sourceRect;
  // The backdrop paints through the footer while only details occupy the body.
  final Size? viewportSize;
  final Widget child;
  // The reference accelerates immediately and settles over about half a second.
  static const openingCurve = Cubic(.16, 1, .3, 1);

  @override
  State<AlbumWindowTransition> createState() => _AlbumWindowTransitionState();
}

class _AlbumWindowTransitionState extends State<AlbumWindowTransition> {
  late CurvedAnimation motion;

  void resolveMotion() {
    motion = CurvedAnimation(
      parent: widget.animation,
      curve: AlbumWindowTransition.openingCurve,
      reverseCurve: AlbumWindowTransition.openingCurve.flipped,
    );
  }

  @override
  void initState() {
    super.initState();
    resolveMotion();
  }

  @override
  void didUpdateWidget(AlbumWindowTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation) {
      motion.dispose();
      resolveMotion();
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: motion,
      child: widget.viewportSize == null
          ? RepaintBoundary(child: widget.child)
          : OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: widget.viewportSize!.width,
              maxWidth: widget.viewportSize!.width,
              minHeight: widget.viewportSize!.height,
              maxHeight: widget.viewportSize!.height,
              child: RepaintBoundary(child: widget.child),
            ),
      builder: (context, child) {
        final size = widget.viewportSize ?? constraints.biggest;
        final progress = motion.value;
        final start =
            widget.sourceRect ??
            Rect.fromCenter(
              center: size.center(Offset.zero),
              width: 48,
              height: 48,
            );
        final bounds = Rect.lerp(start, Offset.zero & size, progress)!;
        final scale = bounds.width / size.width;
        final radius =
            ui.lerpDouble(12, 28, progress)! *
            (1 -
                const Interval(
                  .92,
                  1,
                  curve: Curves.easeOut,
                ).transform(progress));
        final opacity = const Interval(
          0,
          .18,
          curve: Curves.easeOut,
        ).transform(progress);
        return IgnorePointer(
          ignoring: widget.animation.status != AnimationStatus.completed,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              Positioned.fromRect(
                rect: bounds,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: .24 * (1 - progress) * opacity,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                ),
              ),
              ClipPath(
                key: const Key('album-detail-transition'),
                clipper: AlbumRevealClipper(bounds, radius),
                child: Transform(
                  key: const Key('album-window-scale'),
                  transform: Matrix4.identity()
                    ..translateByDouble(bounds.left, bounds.top, 0, 1)
                    ..scaleByDouble(scale, scale, 1, 1),
                  child: Opacity(opacity: opacity, child: child),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class AlbumRevealClipper extends CustomClipper<Path> {
  const AlbumRevealClipper(this.bounds, this.radius);
  final Rect bounds;
  final double radius;
  @override
  Path getClip(Size size) =>
      Path()
        ..addRRect(RRect.fromRectAndRadius(bounds, Radius.circular(radius)));
  @override
  bool shouldReclip(AlbumRevealClipper oldClipper) =>
      bounds != oldClipper.bounds || radius != oldClipper.radius;
}

class _AlbumRectTween extends RectTween {
  _AlbumRectTween({super.begin, super.end});
  @override
  Rect? lerp(double t) => super.lerp(Curves.easeInOutCubic.transform(t));
}

class AlbumCoverHero extends StatelessWidget {
  const AlbumCoverHero({
    super.key,
    required this.albumKey,
    required this.child,
    this.flightArtwork,
    this.base,
  });
  final String albumKey;
  final Widget child;
  final ImageProvider? flightArtwork;
  final Color? base;
  @override
  Widget build(BuildContext context) => Hero(
    tag: 'album-cover:$albumKey',
    curve: Curves.linear,
    reverseCurve: Curves.linear,
    createRectTween: (begin, end) => _AlbumRectTween(begin: begin, end: end),
    flightShuttleBuilder: flightArtwork == null
        ? null
        : (_, animation, _, _, _) => AnimatedBuilder(
            animation: animation,
            builder: (context, _) => ClipRRect(
              borderRadius: BorderRadius.circular(24 * (1 - animation.value)),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _AlbumEdgeField(provider: flightArtwork!, base: base!),
                  _AlbumWholeCover(
                    child: Image(
                      key: const Key('album-cover-flight'),
                      image: flightArtwork!,
                      fit: BoxFit.contain,
                      alignment: Alignment.topCenter,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Color(0xff3d4542)),
                    ),
                  ),
                  Opacity(
                    opacity: animation.value,
                    child: _AlbumCoverFade(base: base!),
                  ),
                ],
              ),
            ),
          ),
    child: child,
  );
}

const _albumUpperGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Colors.black26, Colors.transparent, Colors.transparent],
  stops: [0, .36, 1],
);

class _AlbumCoverFade extends StatelessWidget {
  const _AlbumCoverFade({required this.base});
  final Color base;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const DecoratedBox(
        decoration: BoxDecoration(gradient: _albumUpperGradient),
      ),
      DecoratedBox(
        decoration: BoxDecoration(gradient: albumArtworkBlend(base)),
      ),
    ],
  );
}

/// One unbroken shader covers both header and list; its endpoint clamps below.
class _AlbumGradientPainter extends CustomPainter {
  _AlbumGradientPainter(Color base, {required this.extent, this.scroll})
    : gradient = albumArtworkBlend(base),
      super(repaint: scroll);
  final LinearGradient gradient;
  final double extent;
  final ScrollController? scroll;
  @override
  void paint(Canvas canvas, Size size) {
    final offset = scroll?.hasClients == true ? scroll!.offset : 0.0;
    final upperShader = _albumUpperGradient.createShader(
      Rect.fromLTWH(0, -offset, size.width, extent),
    );
    canvas.drawRect(Offset.zero & size, Paint()..shader = upperShader);
    upperShader.dispose();
    final start = math.min(size.width, 600.0) * .62;
    final shader = gradient.createShader(
      Rect.fromLTWH(
        0,
        start - offset,
        size.width,
        math.min(size.width, 600.0) - start,
      ),
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..isAntiAlias = false
        ..shader = shader,
    );
    shader.dispose();
  }

  @override
  bool shouldRepaint(_AlbumGradientPainter old) =>
      old.gradient != gradient || old.extent != extent || old.scroll != scroll;
}

double _albumHeaderHeight(
  BuildContext context,
  String title,
  String summary,
  List<AudioInfo> qualities,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: title,
      style: const TextStyle(
        fontSize: 26,
        height: 1.15,
        fontWeight: FontWeight.w700,
      ),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 3,
  )..layout(maxWidth: math.max(1, width - 48));
  final height =
      math.min(width, 600.0) * .90 +
      painter.height +
      134 +
      AlbumQualitySummary.extraHeight(context, summary, qualities, width - 48);
  painter.dispose();
  return height;
}

// Fade the lower artwork into exactly the same solid color as the list.
// The original image dimensions, alignment and scroll positions are unchanged.
class _AlbumWholeCover extends StatelessWidget {
  const _AlbumWholeCover({required this.child, this.base, this.extent});
  final Widget child;
  final Color? base;
  final double? extent;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final side = math.min(bounds.maxWidth, 600.0);
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: side,
          height: side,
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (base != null)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _AlbumGradientPainter(
                      base!,
                      extent: extent ?? side,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

// Below the cover, retain one album-specific tone even after scrolling.
class _AlbumEdgeField extends StatelessWidget {
  const _AlbumEdgeField({
    required this.provider,
    required this.base,
    this.scroll,
  });
  final ImageProvider provider;
  final Color base;
  final ScrollController? scroll;
  @override
  Widget build(BuildContext context) =>
      ColoredBox(key: const Key('album-reference-solid-backdrop'), color: base);
}

class AlbumDetailScreen extends StatefulWidget {
  const AlbumDetailScreen({
    super.key,
    required this.title,
    this.albumKey,
    this.flightPixels = 512,
    required this.tracks,
    required this.root,
    required this.player,
    required this.onBack,
    required this.onAddAlbum,
    required this.onAddTrack,
    required this.onTrackInfo,
    required this.miniPlayer,
    required this.navigation,
  });
  final String title, root;
  final String? albumKey;
  final int flightPixels;
  final List<Track> tracks;
  final SonoraPlayer player;
  final VoidCallback onBack, onAddAlbum;
  final ValueChanged<Track> onAddTrack, onTrackInfo;
  final Widget miniPlayer, navigation;
  @override
  State<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<AlbumDetailScreen> {
  String? artPath;
  Future<Color>? tone;
  final scroll = ScrollController();

  void resolveArtwork() {
    artPath = widget.tracks
        .where((t) => t.art != null)
        .firstOrNull
        ?.artPath(widget.root);
    tone = artPath == null ? null : albumArtworkTone(artPath!);
  }

  @override
  void initState() {
    super.initState();
    resolveArtwork();
  }

  @override
  void didUpdateWidget(AlbumDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final path = widget.tracks
        .where((t) => t.art != null)
        .firstOrNull
        ?.artPath(widget.root);
    if (path != artPath) resolveArtwork();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> play({
    bool shuffle = false,
    int index = 0,
    bool playAll = false,
  }) async {
    final tracks = AlbumDetails(widget.tracks).orderedTracks;
    if (tracks.isEmpty) return;
    await widget.player.startTracks(
      tracks,
      widget.root,
      index: shuffle ? math.Random().nextInt(tracks.length) : index,
      shuffle: shuffle,
      playAll: playAll,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Color>(
    future: tone,
    builder: (context, snapshot) {
      final sample = snapshot.data ?? const Color(0xff3d4542);
      final base = albumArtworkBase(sample);
      final details = AlbumDetails(widget.tracks);
      final artist = details.artistLabel;
      final summary = details.summary;
      final release = details.releaseLabel;
      final rights = details.copyrights;
      final numberStyle = Theme.of(context).textTheme.bodyLarge!.copyWith(
        inherit: false,
        color: Colors.white70,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        decoration: TextDecoration.none,
        letterSpacing: 0,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      );
      final largestNumber = widget.tracks.indexed.fold<int>(
        0,
        (largest, entry) => math.max(
          largest,
          entry.$2.number > 0 ? entry.$2.number : entry.$1 + 1,
        ),
      );
      final numberPainter = TextPainter(
        text: TextSpan(text: '$largestNumber', style: numberStyle),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final numberWidth = math.max(
        20.0,
        numberPainter.width.ceilToDouble() + 2,
      );
      numberPainter.dispose();
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: LayoutBuilder(
          builder: (context, viewport) => Scaffold(
            key: const Key('album-detail-screen'),
            backgroundColor: Colors.transparent,
            body: FloatingMiniPlayer(
              navigation: KeyedSubtree(
                key: const Key('album-fixed-navigation'),
                child: widget.navigation,
              ),
              backgroundColor: base,
              miniPlayer: KeyedSubtree(
                key: const Key('album-fixed-mini-player'),
                child: widget.miniPlayer,
              ),
              bodyBuilder: (context, miniInset) => LayoutBuilder(
                builder: (context, bodyBounds) => AlbumWindowTransition(
                  animation:
                      AlbumRouteMotion.maybeOf(context)?.animation ??
                      const AlwaysStoppedAnimation<double>(1),
                  sourceRect: AlbumRouteMotion.maybeOf(context)?.sourceRect,
                  viewportSize: viewport.biggest,
                  child: ColoredBox(
                    key: const Key('album-full-background'),
                    color: base,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Stack(
                          fit: StackFit.expand,
                          children: [
                            if (artPath != null)
                              _AlbumEdgeField(
                                provider: boundedArtwork(
                                  artPath!,
                                  pixels: widget.flightPixels,
                                ),
                                base: base,
                                scroll: scroll,
                              ),
                            IgnorePointer(
                              child: CustomPaint(
                                key: const Key('album-detail-cover-fade'),
                                painter: _AlbumGradientPainter(
                                  base,
                                  extent:
                                      _albumHeaderHeight(
                                        context,
                                        widget.title,
                                        summary,
                                        details.qualities,
                                        viewport.maxWidth,
                                      ) +
                                      MediaQuery.paddingOf(context).top,
                                  scroll: scroll,
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ],
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: bodyBounds.maxHeight,
                          child: ClipRect(
                            child: Material(
                              key: const Key('album-window-content'),
                              color: Colors.transparent,
                              child: LayoutBuilder(
                                builder: (context, bounds) {
                                  final backgroundExtent =
                                      _albumHeaderHeight(
                                        context,
                                        widget.title,
                                        summary,
                                        details.qualities,
                                        bounds.maxWidth,
                                      ) +
                                      MediaQuery.paddingOf(context).top;
                                  return Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Column(
                                        children: [
                                          Expanded(
                                            child: LayoutBuilder(
                                              builder: (context, constraints) {
                                                final width =
                                                    constraints.maxWidth;
                                                final artExtent = math.min(
                                                  width,
                                                  600.0,
                                                );
                                                final headerHeight =
                                                    _albumHeaderHeight(
                                                      context,
                                                      widget.title,
                                                      summary,
                                                      details.qualities,
                                                      width,
                                                    );
                                                return CustomScrollView(
                                                  key: const Key(
                                                    'album-detail-scroll',
                                                  ),
                                                  controller: scroll,
                                                  slivers: [
                                                    SliverAppBar(
                                                      pinned: true,
                                                      elevation: 0,
                                                      scrolledUnderElevation: 0,
                                                      shadowColor:
                                                          Colors.transparent,
                                                      forceMaterialTransparency:
                                                          true,
                                                      backgroundColor:
                                                          Colors.transparent,
                                                      surfaceTintColor:
                                                          Colors.transparent,
                                                      foregroundColor:
                                                          Colors.white,
                                                      expandedHeight:
                                                          headerHeight,
                                                      leading: IconButton(
                                                        key: const Key(
                                                          'library-detail-back',
                                                        ),
                                                        tooltip: '뒤로가기',
                                                        onPressed:
                                                            widget.onBack,
                                                        icon: const Icon(
                                                          Icons
                                                              .arrow_back_rounded,
                                                        ),
                                                      ),
                                                      actions: [
                                                        PopupMenuButton<String>(
                                                          tooltip: '앨범 메뉴',
                                                          icon: const Icon(
                                                            Icons.more_horiz,
                                                          ),
                                                          onSelected: (_) =>
                                                              widget
                                                                  .onAddAlbum(),
                                                          itemBuilder: (_) =>
                                                              const [
                                                                PopupMenuItem(
                                                                  value: 'playlist',
                                                                  child: Text(
                                                                    '앨범을 재생목록에 추가',
                                                                  ),
                                                                ),
                                                              ],
                                                        ),
                                                      ],
                                                      flexibleSpace: FlexibleSpaceBar(
                                                        collapseMode:
                                                            CollapseMode.pin,
                                                        background: Stack(
                                                          fit: StackFit.expand,
                                                          children: [
                                                            Positioned.fill(
                                                              child: AlbumCoverHero(
                                                                albumKey:
                                                                    widget
                                                                        .albumKey ??
                                                                    widget
                                                                        .title,
                                                                flightArtwork:
                                                                    artPath ==
                                                                        null
                                                                    ? null
                                                                    : boundedArtwork(
                                                                        artPath!,
                                                                        pixels:
                                                                            widget.flightPixels,
                                                                      ),
                                                                base: base,
                                                                child: Stack(
                                                                  fit: StackFit
                                                                      .expand,
                                                                  children: [
                                                                    if (artPath !=
                                                                        null)
                                                                      _AlbumWholeCover(
                                                                        base:
                                                                            base,
                                                                        extent:
                                                                            backgroundExtent,
                                                                        child: Image(
                                                                          key:
                                                                              const Key(
                                                                                'album-detail-cover',
                                                                              ),
                                                                          image: boundedArtwork(
                                                                            artPath!,
                                                                            pixels: (artExtent * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(
                                                                              1,
                                                                              2048,
                                                                            ),
                                                                          ),
                                                                          fit: BoxFit
                                                                              .contain,
                                                                          alignment:
                                                                              Alignment.topCenter,
                                                                          frameBuilder:
                                                                              (
                                                                                _,
                                                                                child,
                                                                                frame,
                                                                                synchronous,
                                                                              ) => synchronous || frame != null
                                                                              ? child
                                                                              : Image(
                                                                                  image: boundedArtwork(artPath!, pixels: widget.flightPixels),
                                                                                  fit: BoxFit.contain,
                                                                                  alignment: Alignment.topCenter,
                                                                                ),
                                                                          errorBuilder: (_, _, _) => const Center(
                                                                            child: Icon(
                                                                              Icons.album_outlined,
                                                                              color: Colors.white38,
                                                                              size: 96,
                                                                            ),
                                                                          ),
                                                                        ),
                                                                      )
                                                                    else
                                                                      const Center(
                                                                        child: Icon(
                                                                          Icons
                                                                              .album_outlined,
                                                                          color:
                                                                              Colors.white38,
                                                                          size:
                                                                              96,
                                                                        ),
                                                                      ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                            Align(
                                                              alignment: Alignment
                                                                  .bottomCenter,
                                                              child: Padding(
                                                                padding:
                                                                    const EdgeInsets.fromLTRB(
                                                                      24,
                                                                      0,
                                                                      24,
                                                                      24,
                                                                    ),
                                                                child: Column(
                                                                  mainAxisSize:
                                                                      MainAxisSize
                                                                          .min,
                                                                  children: [
                                                                    Text(
                                                                      widget
                                                                          .title,
                                                                      key:
                                                                          const Key(
                                                                            'library-heading',
                                                                          ),
                                                                      textAlign:
                                                                          TextAlign
                                                                              .center,
                                                                      maxLines:
                                                                          3,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: const TextStyle(
                                                                        color: Colors
                                                                            .white,
                                                                        fontSize:
                                                                            26,
                                                                        height:
                                                                            1.15,
                                                                        fontWeight:
                                                                            FontWeight.w700,
                                                                        letterSpacing:
                                                                            -.6,
                                                                      ),
                                                                    ),
                                                                    Text(
                                                                      artist,
                                                                      key:
                                                                          const Key(
                                                                            'album-detail-artist',
                                                                          ),
                                                                      textAlign:
                                                                          TextAlign
                                                                              .center,
                                                                      maxLines:
                                                                          2,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: const TextStyle(
                                                                        color: Colors
                                                                            .white70,
                                                                        fontSize:
                                                                            15,
                                                                      ),
                                                                    ),
                                                                    AlbumQualitySummary(
                                                                      summary:
                                                                          summary,
                                                                      qualities:
                                                                          details
                                                                              .qualities,
                                                                    ),
                                                                    const SizedBox(
                                                                      height:
                                                                          16,
                                                                    ),
                                                                    Row(
                                                                      mainAxisAlignment:
                                                                          MainAxisAlignment
                                                                              .center,
                                                                      children: [
                                                                        IconButton.filledTonal(
                                                                          key:
                                                                              const Key(
                                                                                'album-shuffle',
                                                                              ),
                                                                          tooltip: '앨범 셔플',
                                                                          onPressed:
                                                                              widget.tracks.isEmpty
                                                                              ? null
                                                                              : () => play(shuffle: true),
                                                                          style: IconButton.styleFrom(
                                                                            backgroundColor: const Color(
                                                                              0x55000000,
                                                                            ),
                                                                            foregroundColor:
                                                                                Colors.white,
                                                                            fixedSize: const Size(
                                                                              56,
                                                                              56,
                                                                            ),
                                                                          ),
                                                                          icon: const Icon(
                                                                            Icons.shuffle_rounded,
                                                                          ),
                                                                        ),
                                                                        const SizedBox(
                                                                          width:
                                                                              16,
                                                                        ),
                                                                        Flexible(
                                                                          child: SizedBox(
                                                                            width:
                                                                                164,
                                                                            height:
                                                                                56,
                                                                            child: FilledButton.icon(
                                                                              key: const Key(
                                                                                'album-play',
                                                                              ),
                                                                              onPressed: widget.tracks.isEmpty ? null : () => play(playAll: true),
                                                                              style: FilledButton.styleFrom(
                                                                                backgroundColor: const Color(0x99000000),
                                                                                foregroundColor: Colors.white,
                                                                              ),
                                                                              icon: const Icon(
                                                                                Icons.play_arrow_rounded,
                                                                              ),
                                                                              label: const Text(
                                                                                '재생',
                                                                                maxLines: 1,
                                                                                overflow: TextOverflow.ellipsis,
                                                                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                                                                              ),
                                                                            ),
                                                                          ),
                                                                        ),
                                                                        const SizedBox(
                                                                          width:
                                                                              16,
                                                                        ),
                                                                        IconButton.filledTonal(
                                                                          key:
                                                                              const Key(
                                                                                'album-add-playlist',
                                                                              ),
                                                                          tooltip: '앨범을 재생목록에 추가',
                                                                          onPressed:
                                                                              widget.tracks.isEmpty
                                                                              ? null
                                                                              : widget.onAddAlbum,
                                                                          style: IconButton.styleFrom(
                                                                            backgroundColor: const Color(
                                                                              0x55000000,
                                                                            ),
                                                                            foregroundColor:
                                                                                Colors.white,
                                                                            fixedSize: const Size(
                                                                              56,
                                                                              56,
                                                                            ),
                                                                          ),
                                                                          icon: const Icon(
                                                                            Icons.playlist_add_rounded,
                                                                          ),
                                                                        ),
                                                                      ],
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    for (final disc
                                                        in details.discs) ...[
                                                      if (details.isMultiDisc)
                                                        SliverToBoxAdapter(
                                                          child: Column(
                                                            children: [
                                                              Padding(
                                                                padding:
                                                                    const EdgeInsets.fromLTRB(
                                                                      20,
                                                                      20,
                                                                      20,
                                                                      16,
                                                                    ),
                                                                child: Align(
                                                                  alignment:
                                                                      Alignment
                                                                          .centerLeft,
                                                                  child: Text(
                                                                    '디스크 ${disc.number}',
                                                                    key: ValueKey(
                                                                      'album-disc-${disc.number}',
                                                                    ),
                                                                    style: const TextStyle(
                                                                      color: Colors
                                                                          .white,
                                                                      fontSize:
                                                                          17,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w600,
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      SliverList.builder(
                                                        itemCount:
                                                            disc.tracks.length,
                                                        itemBuilder: (context, index) {
                                                          final track = disc
                                                              .tracks[index];
                                                          return StreamBuilder<
                                                            MediaItem?
                                                          >(
                                                            stream: widget
                                                                .player
                                                                .mediaItem,
                                                            initialData: widget
                                                                .player
                                                                .mediaItem
                                                                .value,
                                                            builder: (context, snapshot) {
                                                              final current =
                                                                  snapshot
                                                                      .data
                                                                      ?.extras?['trackId'] ==
                                                                  track.id;
                                                              return Column(
                                                                children: [
                                                                  ListTile(
                                                                    key: ValueKey(
                                                                      'album-track-${track.id}',
                                                                    ),
                                                                    contentPadding:
                                                                        const EdgeInsets.symmetric(
                                                                          horizontal:
                                                                              20,
                                                                        ),
                                                                    minTileHeight:
                                                                        50,
                                                                    minVerticalPadding:
                                                                        8,
                                                                    minLeadingWidth:
                                                                        numberWidth,
                                                                    horizontalTitleGap:
                                                                        12,
                                                                    leading: SizedBox(
                                                                      width:
                                                                          numberWidth,
                                                                      child: Center(
                                                                        child:
                                                                            current
                                                                            ? const Icon(
                                                                                Icons.graphic_eq_rounded,
                                                                                size: 20,
                                                                                color: Colors.white,
                                                                              )
                                                                            : Text(
                                                                                '${track.number > 0 ? track.number : index + 1}',
                                                                                maxLines: 1,
                                                                                softWrap: false,
                                                                                style: numberStyle,
                                                                              ),
                                                                      ),
                                                                    ),
                                                                    title: Text(
                                                                      track
                                                                          .title,
                                                                      maxLines:
                                                                          2,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: TextStyle(
                                                                        color: Colors
                                                                            .white,
                                                                        fontSize:
                                                                            17,
                                                                        fontWeight:
                                                                            current
                                                                            ? FontWeight.w700
                                                                            : FontWeight.w500,
                                                                      ),
                                                                    ),
                                                                    subtitle:
                                                                        details.showTrackArtist(
                                                                          track,
                                                                        )
                                                                        ? Text(
                                                                            track.artist,
                                                                            maxLines:
                                                                                1,
                                                                            overflow:
                                                                                TextOverflow.ellipsis,
                                                                            style: const TextStyle(
                                                                              color: Colors.white60,
                                                                              fontSize: 14,
                                                                            ),
                                                                          )
                                                                        : null,
                                                                    onTap: () => play(
                                                                      index: details
                                                                          .orderedTracks
                                                                          .indexWhere(
                                                                            (
                                                                              t,
                                                                            ) =>
                                                                                t.id ==
                                                                                track.id,
                                                                          ),
                                                                    ),
                                                                    trailing: PopupMenuButton<String>(
                                                                      tooltip: '곡 메뉴',
                                                                      icon: const Icon(
                                                                        Icons
                                                                            .more_horiz,
                                                                      ),
                                                                      onSelected:
                                                                          (
                                                                            value,
                                                                          ) => value == 'add'
                                                                          ? widget.onAddTrack(
                                                                              track,
                                                                            )
                                                                          : widget.onTrackInfo(track),
                                                                      itemBuilder: (_) => const [
                                                                        PopupMenuItem(
                                                                          value: 'add',
                                                                          child:
                                                                              Text(
                                                                                '재생목록에 추가',
                                                                              ),
                                                                        ),
                                                                        PopupMenuItem(
                                                                          value: 'info',
                                                                          child:
                                                                              Text(
                                                                                '오디오 정보',
                                                                              ),
                                                                        ),
                                                                      ],
                                                                    ),
                                                                  ),
                                                                  Padding(
                                                                    padding: EdgeInsets.only(
                                                                      left:
                                                                          disc == details.discs.last &&
                                                                              index == disc.tracks.length - 1
                                                                          ? 20
                                                                          : 20 + numberWidth + 12,
                                                                      right: 20,
                                                                    ),
                                                                    child: Divider(
                                                                      key: ValueKey(
                                                                        'album-track-divider-${track.id}',
                                                                      ),
                                                                      height: 1,
                                                                      color: Colors
                                                                          .white12,
                                                                    ),
                                                                  ),
                                                                ],
                                                              );
                                                            },
                                                          );
                                                        },
                                                      ),
                                                    ],
                                                    SliverToBoxAdapter(
                                                      child: Padding(
                                                        padding:
                                                            EdgeInsets.fromLTRB(
                                                              20,
                                                              20,
                                                              20,
                                                              30 + miniInset,
                                                            ),
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .start,
                                                          children: [
                                                            if (release !=
                                                                null) ...[
                                                              Text(
                                                                release,
                                                                key: const Key(
                                                                  'album-release-date',
                                                                ),
                                                                style: const TextStyle(
                                                                  color: Colors
                                                                      .white54,
                                                                  fontSize: 13,
                                                                  height: 1.25,
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                height: 2,
                                                              ),
                                                            ],
                                                            Text(
                                                              details
                                                                  .countAndTime,
                                                              key: const Key(
                                                                'album-count-time',
                                                              ),
                                                              style:
                                                                  const TextStyle(
                                                                    color: Colors
                                                                        .white54,
                                                                    fontSize:
                                                                        13,
                                                                    height:
                                                                        1.25,
                                                                  ),
                                                            ),
                                                            if (rights
                                                                .isNotEmpty) ...[
                                                              const SizedBox(
                                                                height: 2,
                                                              ),
                                                              Text(
                                                                rights.join(
                                                                  '\n',
                                                                ),
                                                                key: const Key(
                                                                  'album-copyright',
                                                                ),
                                                                style: const TextStyle(
                                                                  color: Colors
                                                                      .white54,
                                                                  fontSize: 13,
                                                                  height: 1.25,
                                                                ),
                                                              ),
                                                            ],
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                );
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
