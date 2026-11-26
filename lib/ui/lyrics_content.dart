import 'dart:async';

import 'package:flutter/material.dart';

import '../model/lyrics.dart';
import '../model/track.dart';
import '../services/lyrics.dart';
import 'lyrics_screen_awake.dart';

/// Lyrics stay inside the existing playback screen, immediately below its cover.
class LyricsContent extends StatelessWidget {
  const LyricsContent({
    super.key,
    required this.track,
    required this.root,
    this.lyrics,
    this.positionStream,
    this.initialPosition = Duration.zero,
    this.onSeek,
    this.preserveLineBreaks = false,
    this.keepScreenOn = false,
  });
  final Track? track;
  final String root;
  final Future<String?>? lyrics;
  final Stream<Duration>? positionStream;
  final Duration initialPosition;
  final Future<void> Function(Duration)? onSeek;
  final bool preserveLineBreaks;
  final bool keepScreenOn;

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    key: ValueKey(track?.path(root)),
    future:
        lyrics ??
        (track == null
            ? Future.value(null)
            : cachedEmbeddedLyrics(track!.path(root))),
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      final text = snapshot.data;
      if (text == null || text.isEmpty) {
        return const Center(
          child: Text(
            '이 음악 파일에 저장된 가사가 없습니다.',
            style: TextStyle(color: Colors.white54),
          ),
        );
      }
      return LyricsScreenAwake(
        enabled: keepScreenOn && track != null,
        child: _LyricsText(
          key: ValueKey((track?.path(root), text, preserveLineBreaks)),
          text: text,
          preserveLineBreaks: preserveLineBreaks,
          positionStream: positionStream,
          initialPosition: initialPosition,
          onSeek: onSeek,
        ),
      );
    },
  );
}

class _LyricsText extends StatefulWidget {
  const _LyricsText({
    super.key,
    required this.text,
    required this.positionStream,
    required this.initialPosition,
    required this.onSeek,
    required this.preserveLineBreaks,
  });
  final String text;
  final Stream<Duration>? positionStream;
  final Duration initialPosition;
  final Future<void> Function(Duration)? onSeek;
  final bool preserveLineBreaks;
  @override
  State<_LyricsText> createState() => _LyricsTextState();
}

class _LyricsTextState extends State<_LyricsText> {
  late final LyricsDocument document = LyricsDocument.parse(
    widget.text,
    preserveLineBreaks: widget.preserveLineBreaks,
  );
  final scroll = ScrollController();
  final topFade = ValueNotifier<double>(0);

  void _updateTopFade() {
    final value = scroll.hasClients
        ? (scroll.offset / 24).clamp(0.0, 1.0)
        : 0.0;
    if ((value - topFade.value).abs() > .01 || value == 0 || value == 1) {
      topFade.value = value;
    }
  }

  // Fade the moving lyrics themselves; the album background stays untouched.
  Widget _withTopFade(Widget child) => ValueListenableBuilder<double>(
    key: const Key('lyrics-top-edge-fade'),
    valueListenable: topFade,
    child: child,
    builder: (context, strength, child) => ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final end = bounds.height > 0
            ? (72 / bounds.height).clamp(0.0, 1.0)
            : 1.0;
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 1 - strength),
            Colors.white.withValues(alpha: 1 - strength * .75),
            Colors.white,
          ],
          stops: [0, end * .45, end],
        ).createShader(bounds);
      },
      child: child,
    ),
  );
  final viewport = GlobalKey();
  late final keys = List.generate(
    document.displayLines.length,
    (_) => GlobalKey(),
  );
  StreamSubscription<Duration>? subscription;
  Timer? resumeFollow;
  late int active;
  bool userScrolling = false;
  int followRequest = 0;

  @override
  void initState() {
    super.initState();
    scroll.addListener(_updateTopFade);
    active = document.activeIndex(widget.initialPosition);
    _subscribe();
    if (document.isTimed) _scheduleFollow(animate: false);
  }

  void _subscribe() {
    if (!document.isTimed) return;
    subscription = widget.positionStream?.listen((position) {
      final next = document.activeIndex(position);
      if (!mounted || next == active) return;
      setState(() => active = next);
      if (!userScrolling) _scheduleFollow();
    });
  }

  @override
  void didUpdateWidget(_LyricsText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionStream != widget.positionStream) {
      subscription?.cancel();
      active = document.activeIndex(widget.initialPosition);
      _subscribe();
      _scheduleFollow(animate: false);
    }
  }

  void _scheduleFollow({bool animate = true}) {
    final request = ++followRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          userScrolling ||
          request != followRequest ||
          !scroll.hasClients) {
        return;
      }
      if (active < 0) {
        scroll.jumpTo(0);
        return;
      }
      final displayIndex = document.displayIndexForCue(active);
      if (displayIndex < 0) return;
      final row = keys[displayIndex].currentContext?.findRenderObject();
      final box = viewport.currentContext?.findRenderObject();
      if (row is! RenderBox ||
          box is! RenderBox ||
          !row.hasSize ||
          !box.hasSize) {
        return;
      }
      // Keep the current lyric in the upper part of the existing viewport.
      // Measure wrapped rows rather than guessing their height from font size.
      final top = row.localToGlobal(Offset.zero, ancestor: box).dy;
      final target = (scroll.offset + top - box.size.height * .18).clamp(
        scroll.position.minScrollExtent,
        scroll.position.maxScrollExtent,
      );
      if ((target - scroll.offset).abs() < 1) return;
      if (!animate || MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(target);
      } else {
        scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        );
      }
    });
    // A resume timer runs outside a frame; request one for its follow callback.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      userScrolling = true;
      resumeFollow?.cancel();
      followRequest++;
    } else if (notification is ScrollEndNotification && userScrolling) {
      resumeFollow?.cancel();
      resumeFollow = Timer(const Duration(seconds: 4), () {
        if (!mounted) return;
        userScrolling = false;
        _scheduleFollow();
      });
    }
    return false;
  }

  Future<void> _seek(LyricCue cue) async {
    final seek = widget.onSeek;
    if (seek == null) return;
    // Engine position events, rather than the tap, determine the active lyric.
    try {
      await seek(cue.start);
      if (!mounted) return;
      resumeFollow?.cancel();
      userScrolling = false;
      _scheduleFollow();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('이 가사 위치로 이동하지 못했습니다.')));
    }
  }

  @override
  void dispose() {
    followRequest++;
    resumeFollow?.cancel();
    subscription?.cancel();
    scroll.removeListener(_updateTopFade);
    scroll.dispose();
    topFade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: 30,
      fontWeight: FontWeight.w700,
      height: 1.6,
    );
    if (!document.isTimed) {
      return _withTopFade(
        SingleChildScrollView(
          controller: scroll,
          key: const Key('embedded-lyrics-scroll'),
          padding: const EdgeInsets.only(bottom: 48),
          child: Text(
            document.plainText,
            style: style.copyWith(color: Colors.white),
          ),
        ),
      );
    }
    return _withTopFade(
      LayoutBuilder(
        builder: (context, constraints) => NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: SizedBox(
            key: viewport,
            child: SingleChildScrollView(
              key: const Key('embedded-lyrics-scroll'),
              controller: scroll,
              // Trailing room lets even the last line follow without a top gap.
              padding: EdgeInsets.only(bottom: constraints.maxHeight * .82),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < document.displayLines.length; i++)
                    Semantics(
                      key: keys[i],
                      selected: document.displayLines[i].isActive(active),
                      button:
                          widget.onSeek != null &&
                          document.displayLines[i].isTimed,
                      label:
                          document.displayLines[i].isTimed &&
                              document.displayLines[i].text.isEmpty
                          ? '간주'
                          : null,
                      child: GestureDetector(
                        key: ValueKey(
                          '${document.hasUntimedLines ? 'lyric-line' : 'lyric-cue'}-$i',
                        ),
                        behavior: HitTestBehavior.opaque,
                        onTap:
                            widget.onSeek == null ||
                                !document.displayLines[i].isTimed
                            ? null
                            : () => _seek(
                                document.cues[document
                                    .displayLines[i]
                                    .cueIndices
                                    .first],
                              ),
                        child: AnimatedDefaultTextStyle(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          style: style.copyWith(
                            color: document.displayLines[i].isActive(active)
                                ? Colors.white
                                : document.displayLines[i].isTimed
                                ? Colors.white38
                                : Colors.white70,
                          ),
                          child: Text(
                            !widget.preserveLineBreaks &&
                                    document.displayLines[i].isTimed &&
                                    document.displayLines[i].text.isEmpty
                                ? '♪'
                                : document.displayLines[i].text,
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
    );
  }
}
