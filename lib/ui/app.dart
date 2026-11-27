import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/services.dart';

import '../model/track.dart';
import '../model/playlist_sort.dart';
import '../model/music_name_order.dart';
import '../model/album_groups.dart';
import '../model/artist_groups.dart';
import '../model/album_details.dart';
import 'now_playing_layout.dart';
import '../services/library.dart';
import '../services/app_settings.dart';
import '../services/quality_details.dart';
import '../services/player.dart';
import 'quality_icons.dart';
import 'lyrics_button.dart';
import 'lyrics_content.dart';
import 'mini_player_dismiss.dart';
import 'floating_mini_player.dart';
import 'artwork_image.dart';
import 'artwork_palette.dart';
import 'album_artwork_background.dart';
import 'album_detail.dart';
import 'playlist_song_picker.dart';
import 'playlist_editor.dart';
import 'compact_song_row.dart';
import 'song_playing_artwork.dart';
import 'track_tag_editor.dart';
import 'audio_settings.dart';
import 'playback_settings.dart';
import 'tab_content_transition.dart';
import 'backup_settings.dart';

const accent = Color(0xffbded9a);
const navigationAccent = Color(0xffff375f);
const canvas = Color(0xff101612);
const panel = Color(0xff1b241e);

ThemeData sonoraTheme() => ThemeData(
  useMaterial3: true,
  brightness: Brightness.dark,
  scaffoldBackgroundColor: canvas,
  colorScheme: ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.dark,
    primary: accent,
    surface: canvas,
  ),
  appBarTheme: const AppBarTheme(backgroundColor: canvas, centerTitle: false),
  navigationBarTheme: NavigationBarThemeData(
    height: 76,
    backgroundColor: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    indicatorColor: Colors.transparent,
    iconTheme: WidgetStateProperty.resolveWith(
      (states) => IconThemeData(
        size: 28,
        color: states.contains(WidgetState.selected)
            ? navigationAccent
            : const Color(0xff9c9c9c),
      ),
    ),
    labelTextStyle: WidgetStateProperty.resolveWith(
      (states) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: states.contains(WidgetState.selected)
            ? navigationAccent
            : const Color(0xff9c9c9c),
      ),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: panel,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
  ),
  snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
);

class SonoraApp extends StatelessWidget {
  const SonoraApp({
    super.key,
    required this.library,
    required this.player,
    this.notificationClicks,
  });
  final Library library;
  final SonoraPlayer player;
  final Stream<bool>? notificationClicks;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Sonora',
    debugShowCheckedModeBanner: false,
    theme: sonoraTheme(),
    home: LibraryScreen(
      library: library,
      player: player,
      notificationClicks: notificationClicks,
    ),
  );
}

class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.track,
    required this.root,
    this.size = 52,
    this.cornerRadius,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.decodePixels,
    this.imageKey,
    this.semanticLabel,
    this.errorArtwork,
  });
  final Track? track;
  final String root;
  final double size;
  final double? cornerRadius;
  final BoxFit fit;
  final Alignment alignment;
  final int? decodePixels;
  final Key? imageKey;
  final String? semanticLabel;
  final Widget? errorArtwork;
  double get radius => cornerRadius ?? (size > 100 ? 24 : 10);
  @override
  Widget build(BuildContext context) {
    final seed = track?.album.codeUnits.fold<int>(0, (a, b) => a + b) ?? 5;
    final color = HSVColor.fromAHSV(
      1,
      (seed * 31 % 360).toDouble(),
      .3,
      .40,
    ).toColor();
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, const Color(0xff17231d)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          size: size * .4,
          color: accent.withValues(alpha: .8),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: track?.art == null
          ? fallback
          : Image(
              key: imageKey,
              image: boundedArtwork(
                track!.artPath(root)!,
                pixels:
                    decodePixels ??
                    (size * MediaQuery.devicePixelRatioOf(context))
                        .ceil()
                        .clamp(1, 512),
              ),
              width: size,
              height: size,
              fit: fit,
              alignment: alignment,
              semanticLabel: semanticLabel,
              errorBuilder: (_, e, s) => errorArtwork ?? fallback,
            ),
    );
  }
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.player,
    this.notificationClicks,
  });
  final Library library;
  final SonoraPlayer player;
  final Stream<bool>? notificationClicks;
  @override
  State<LibraryScreen> createState() => _LibraryShellState();
}

/// Each tab owns its navigator and retained root view, sharing one audio player.
class _LibraryShellState extends State<LibraryScreen>
    with TickerProviderStateMixin {
  int tab = 0;
  final miniArtworkHidden = ValueNotifier<bool>(false);
  final movingArtworkOwners = <Object>{};
  bool disposed = false;

  void setMiniArtworkMoving(Object owner, bool moving) {
    if (disposed) return;
    if (moving) {
      movingArtworkOwners.add(owner);
    } else {
      movingArtworkOwners.remove(owner);
    }
    miniArtworkHidden.value = movingArtworkOwners.isNotEmpty;
  }

  int? outgoingTab;
  final visited = <int>{0};
  final navigators = List.generate(3, (_) => GlobalKey<NavigatorState>());
  final contents = List.generate(3, (_) => GlobalKey<_LibraryScreenState>());
  final heroes = List.generate(
    3,
    (_) => MaterialApp.createMaterialHeroController(),
  );
  late final fades = List.generate(
    3,
    (_) => AnimationController(
      vsync: this,
      value: 1,
      duration: const Duration(milliseconds: 150),
    ),
  );

  @override
  void initState() {
    super.initState();
    for (var index = 0; index < fades.length; index++) {
      fades[index].addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            tab == index &&
            outgoingTab != null &&
            mounted) {
          setState(() => outgoingTab = null);
        }
      });
    }
  }

  @override
  void dispose() {
    disposed = true;
    movingArtworkOwners.clear();
    miniArtworkHidden.dispose();
    for (final fade in fades) {
      fade.dispose();
    }
    for (final hero in heroes) {
      hero.dispose();
    }
    super.dispose();
  }

  void selectTab(int value) {
    contents[tab].currentState?.dismissSearch();
    if (value == tab) {
      final navigator = navigators[value].currentState;
      final content = contents[value].currentState;
      if (navigator != null && navigator.canPop()) {
        navigator.popUntil((route) => route.isFirst);
        content?.closeDetail();
      } else if (content?.showingDetail == true) {
        content!.closeDetail();
      } else {
        content?.scrollToTop();
      }
      return;
    }
    for (final fade in fades) {
      fade.stop();
    }
    final previous = tab;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      visited.add(value);
      outgoingTab = reduceMotion ? null : previous;
      tab = value;
    });
    if (reduceMotion) {
      fades[previous].value = 0;
      fades[value].value = 1;
    } else {
      fades[previous].reverse(from: 1);
      fades[value].forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: canvas,
    child: Stack(
      fit: StackFit.expand,
      children: [...List.generate(3, (i) => i).where((i) => i != tab), tab].map(
        (index) {
          if (!visited.contains(index)) return const SizedBox.shrink();
          return Offstage(
            key: ValueKey('retained-tab-$index'),
            offstage: index != tab && index != outgoingTab,
            child: TickerMode(
              enabled: tab == index || outgoingTab == index,
              child: HeroMode(
                enabled: tab == index,
                child: ExcludeFocus(
                  excluding: tab != index,
                  child: IgnorePointer(
                    ignoring: tab != index,
                    child: NavigatorPopHandler<Object?>(
                      enabled: tab == index,
                      onPopWithResult: (_) =>
                          navigators[index].currentState?.maybePop(),
                      child: TabContentTransition(
                        animation: fades[index],
                        active: tab == index,
                        child: HeroControllerScope(
                          controller: heroes[index],
                          child: Navigator(
                            key: navigators[index],
                            onGenerateRoute: (_) => MaterialPageRoute<void>(
                              builder: (_) => _LibraryBranch(
                                key: contents[index],
                                library: widget.library,
                                player: widget.player,
                                notificationClicks: widget.notificationClicks,
                                tabIndex: index,
                                onTabSelected: selectTab,
                                isActive: () => tab == index,
                                miniArtworkHidden: miniArtworkHidden,
                                onArtworkMoving: setMiniArtworkMoving,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ).toList(),
    ),
  );
}

class _LibraryBranch extends LibraryScreen {
  const _LibraryBranch({
    super.key,
    required super.library,
    required super.player,
    super.notificationClicks,
    required this.tabIndex,
    required this.onTabSelected,
    required this.isActive,
    required this.miniArtworkHidden,
    required this.onArtworkMoving,
  });

  final int tabIndex;
  final ValueChanged<int> onTabSelected;
  final bool Function() isActive;
  final ValueListenable<bool> miniArtworkHidden;
  final void Function(Object, bool) onArtworkMoving;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final PlayingArtworkState playingArtwork;
  _LibraryBranch get branch => widget as _LibraryBranch;
  int get tab => branch.tabIndex;
  final pageScrolls = <String, ScrollController>{};
  final settingsScroll = ScrollController();
  final searchFocus = FocusNode(debugLabel: 'library-search');
  String category = '노래', query = '';
  SongSort get songSort => lib.settings.songSort;
  String? group;
  Playlist? selectedPlaylist;
  late AlbumGroups albums;
  late ArtistGroups artists;
  late List<Track> indexedTracks;
  (int, String, String, String?, Playlist?, SongSort, bool)? visibleKey;
  List<Track>? visibleRows;
  (String, int)? warmedArtwork;
  late final StreamSubscription<String> errorSubscription;
  late final StreamSubscription<bool> notificationSubscription;
  late final StreamSubscription<MediaItem?> notificationMediaSubscription;
  NowPlayingRoute? nowPlayingRoute;
  final List<BuildContext> miniArtworkContexts = [];
  Timer? notificationWait;
  bool notificationPending = false;
  bool notificationOpenScheduled = false;
  Library get lib => widget.library;
  SonoraPlayer get player => widget.player;
  static const categories = ['노래', '앨범', '아티스트', '장르'];
  @override
  void initState() {
    super.initState();
    playingArtwork = PlayingArtworkState(player);
    indexedTracks = List.of(lib.tracks);
    albums = AlbumGroups(indexedTracks);
    artists = ArtistGroups(indexedTracks);
    lib.addListener(refresh);
    lib.settings.addListener(refresh);
    errorSubscription = player.errors.stream.listen(message);
    final preparationError = player.playbackState.value.errorMessage;
    if (preparationError != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => message(preparationError),
      );
    }
    notificationSubscription =
        (widget.notificationClicks ?? AudioService.notificationClicked).listen((
          clicked,
        ) {
          if (!clicked || !branch.isActive()) return;
          notificationPending = true;
          notificationWait?.cancel();
          // An activity may attach before the current media item arrives.
          notificationWait = Timer(
            const Duration(seconds: 5),
            () => notificationPending = false,
          );
          scheduleNotificationOpen();
        });
    notificationMediaSubscription = player.mediaItem.listen((_) {
      if (notificationPending) scheduleNotificationOpen();
    });
    if (lib.recoveryMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => message(lib.recoveryMessage!),
      );
    }
  }

  @override
  void dispose() {
    for (final controller in pageScrolls.values) {
      controller.dispose();
    }
    settingsScroll.dispose();
    playingArtwork.dispose();
    searchFocus.dispose();
    lib.removeListener(refresh);
    lib.settings.removeListener(refresh);
    errorSubscription.cancel();
    notificationSubscription.cancel();
    notificationMediaSubscription.cancel();
    notificationWait?.cancel();
    super.dispose();
  }

  void scheduleNotificationOpen() {
    if (!mounted || !branch.isActive() || notificationOpenScheduled) return;
    notificationOpenScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      notificationOpenScheduled = false;
      if (!mounted || !notificationPending || player.mediaItem.value == null) {
        return;
      }
      notificationPending = false;
      notificationWait?.cancel();
      openNowPlaying();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Rect? artworkRect(BuildContext? coverContext) {
    if (coverContext?.mounted != true) return null;
    final box = coverContext!.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Rect? latestArtworkRect() {
    miniArtworkContexts.removeWhere((context) => !context.mounted);
    for (final context in miniArtworkContexts.reversed) {
      final rect = artworkRect(context);
      if (rect != null) return rect;
    }
    return null;
  }

  void openNowPlaying({Rect? sourceRect}) {
    if (!mounted || !branch.isActive() || player.mediaItem.value == null) {
      return;
    }
    dismissSearch();
    final nav = Navigator.of(context, rootNavigator: true);
    final existing = nowPlayingRoute;
    if (existing != null && existing.isActive && !existing.isDismissing) {
      nav.popUntil((route) => identical(route, existing));
      return;
    }
    final route = NowPlayingRoute(
      library: lib,
      player: player,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      sourceRect: sourceRect ?? latestArtworkRect(),
      onArtworkMoving: branch.onArtworkMoving,
    );
    nowPlayingRoute = route;
    nav.push<void>(route).whenComplete(() {
      if (identical(nowPlayingRoute, route)) nowPlayingRoute = null;
    });
  }

  void refresh() {
    if (mounted) {
      setState(() {
        // Import progress and playlist changes do not change album identities.
        if (!listEquals(indexedTracks, lib.tracks)) {
          indexedTracks = List.of(lib.tracks);
          albums = AlbumGroups(indexedTracks);
          artists = ArtistGroups(indexedTracks);
        }
        if (selectedPlaylist != null &&
            !lib.playlists.contains(selectedPlaylist)) {
          selectedPlaylist = null;
        }
        visibleRows = null;
      });
    }
  }

  void message(String text) {
    if (mounted && branch.isActive()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 7)),
      );
    }
  }

  Future<void> action(Future<void> Function() callback) async {
    try {
      await callback();
    } catch (e) {
      message('작업을 완료하지 못했습니다: $e');
    }
  }

  Future<void> import() async {
    try {
      final result = await lib.pickAndImport();
      if (result.added + result.duplicates + result.failures.length > 0) {
        message(result.summary);
      }
    } catch (e) {
      message('${Platform.isAndroid ? '파일 불러오기' : '파일 가져오기'} 실패: $e');
    }
  }

  Future<void> importFolder() async {
    try {
      final result = await lib.pickFolderAndImport();
      if (result.added + result.duplicates + result.failures.length > 0) {
        message(result.summary);
      }
    } catch (e) {
      message('폴더 불러오기 실패: $e');
    }
  }

  Future<void> createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('새 플레이리스트'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: '플레이리스트 이름'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('만들기'),
          ),
        ],
      ),
    );
    // The dialog route owns the field until its closing animation finishes.
    if (name != null && name.trim().isNotEmpty) {
      await action(() => lib.createPlaylist(name));
    }
  }

  Future<void> addToPlaylist(Track track) => addTracksToPlaylist([track]);

  Future<void> addFromLibrary() async {
    final list = selectedPlaylist;
    if (list == null) return;
    dismissSearch();
    final picked = await showPlaylistSongPicker(
      context: context,
      name: list.name,
      tracks: lib.tracks,
      existingIds: list.tracks.toSet(),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    await action(() => lib.addTracksToPlaylist(list, picked));
  }

  void editPlaylist() {
    final list = selectedPlaylist;
    if (list == null) return;
    dismissSearch();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PlaylistEditor(
          library: lib,
          playlist: list,
          artworkBuilder: (track) => songArtwork(track, size: 48),
        ),
      ),
    );
  }

  Future<void> sortPlaylist() async {
    final list = selectedPlaylist;
    if (list == null) return;
    dismissSearch();
    final sort = await showModalBottomSheet<PlaylistSort>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('정렬')),
            for (final value in PlaylistSort.values)
              ListTile(
                key: ValueKey('playlist-sort-${value.name}'),
                title: Text(value.label),
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (!mounted || sort == null) return;
    await action(
      () => lib.updatePlaylistTracks(
        list,
        sortedPlaylistTracks(
          lib.playlistTracks(list),
          sort,
        ).map((track) => track.id),
      ),
    );
  }

  Widget playlistMenu(Playlist list) => PopupMenuButton<String>(
    key: const Key('playlist-more'),
    tooltip: '재생목록 메뉴',
    style: IconButton.styleFrom(
      fixedSize: const Size(48, 48),
      backgroundColor: Colors.white.withValues(alpha: .12),
      shape: CircleBorder(
        side: BorderSide(color: Colors.white.withValues(alpha: .16)),
      ),
    ),
    icon: const Icon(Icons.more_horiz, color: Colors.white, size: 26),
    onSelected: (value) {
      if (value == 'add') addFromLibrary();
      if (value == 'edit') editPlaylist();
      if (value == 'sort') sortPlaylist();
      if (value == 'delete') deleteList(list);
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'add', child: Text('보관함에서 추가')),
      PopupMenuItem(value: 'edit', child: Text('편집')),
      PopupMenuItem(value: 'sort', child: Text('정렬')),
      PopupMenuItem(value: 'delete', child: Text('이 플레이리스트 삭제')),
    ],
  );

  Future<void> addTracksToPlaylist(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    if (lib.playlists.isEmpty) {
      await createPlaylist();
      if (!mounted || lib.playlists.isEmpty) return;
    }
    if (!mounted) return;
    final list = await showModalBottomSheet<Playlist>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('재생목록에 추가')),
            ...lib.playlists.map(
              (p) => ListTile(
                leading: const Icon(Icons.playlist_play),
                title: Text(p.name),
                onTap: () => Navigator.pop(context, p),
              ),
            ),
          ],
        ),
      ),
    );
    if (list != null) await action(() => lib.addTracksToPlaylist(list, tracks));
  }

  void openAlbum(String key, Rect sourceRect) {
    dismissSearch();
    final title = albums.label(key);
    unawaited(
      action(
        () => lib.ensureAlbumDetails(
          lib.tracks.where((t) => albums.key(t) == key),
        ),
      ),
    );
    final nav = Navigator.of(context);
    nav.push<void>(
      AlbumDetailRoute(
        sourceRect: sourceRect,
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        builder: (albumContext) => ListenableBuilder(
          listenable: lib,
          builder: (context, _) {
            // Search narrows the grid, but an opened album contains all its songs.
            final tracks = AlbumDetails(
              lib.tracks.where((t) => albums.key(t) == key).toList(),
            ).orderedTracks;
            return AlbumDetailScreen(
              title: title,
              albumKey: key,
              flightPixels:
                  (sourceRect.width * MediaQuery.devicePixelRatioOf(context))
                      .ceil()
                      .clamp(1, 512),
              tracks: tracks,
              root: lib.root,
              player: player,
              onBack: () => nav.pop(),
              onAddAlbum: () => addTracksToPlaylist(tracks),
              onAddTrack: addToPlaylist,
              onTrackInfo: (track) =>
                  showQuality(albumContext, track, root: lib.root),
              miniPlayer: miniPlayer(),
              navigation: NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: changeTab,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.library_music_outlined),
                    selectedIcon: Icon(Icons.library_music),
                    label: '보관함',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.queue_music),
                    label: '재생목록',
                  ),
                  NavigationDestination(icon: Icon(Icons.tune), label: '설정'),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<Track> get visible {
    final offlineMode = lib.settings.libraryOfflineMode;
    final key = (
      tab,
      category,
      query,
      group,
      selectedPlaylist,
      songSort,
      offlineMode,
    );
    if (visibleRows != null && visibleKey == key) return visibleRows!;
    final search = query.toLowerCase();
    var result = selectedPlaylist == null
        ? List<Track>.from(lib.tracks)
        : lib.playlistTracks(selectedPlaylist!);
    if (tab == 0) {
      result = result
          .where((track) => track.isLocalSource == offlineMode)
          .toList();
    }
    if (query.isNotEmpty) {
      result = result
          .where(
            (t) =>
                '${t.title} ${t.artist} ${artists.label(artists.key(t))} ${t.album}'
                    .toLowerCase()
                    .contains(search),
          )
          .toList();
    }
    if (group != null) {
      result = result.where((t) => groupKey(t) == group).toList();
    }
    if (selectedPlaylist == null) {
      if (category == '노래' && songSort == SongSort.recentlyAdded) {
        result.sort((a, b) => b.added.compareTo(a.added));
      } else if (category == '앨범' && group != null) {
        result = AlbumDetails(result).orderedTracks;
      } else {
        result = sortedByMusicName(result, (track) => track.title);
      }
    }
    visibleKey = key;
    return visibleRows = result;
  }

  String groupKey(Track t) => switch (category) {
    '앨범' => albums.key(t),
    '아티스트' => artists.key(t),
    '장르' => t.genre,
    _ => '',
  };
  String groupLabel(String key) => switch (category) {
    '앨범' => albums.label(key),
    '아티스트' => artists.label(key),
    _ => key,
  };
  void dismissSearch() {
    // Clear this route's remembered input focus before leaving its content.
    // Otherwise a popped playback route can reopen the search keyboard.
    searchFocus.unfocus();
  }

  void changeTab(int value) {
    branch.onTabSelected(value);
  }

  bool get showingDetail => group != null || selectedPlaylist != null;

  String get pageScrollKey =>
      '$category/${group ?? ''}/${selectedPlaylist?.id ?? ''}';

  ScrollController get pageScroll =>
      pageScrolls.putIfAbsent(pageScrollKey, () => ScrollController());

  void scrollToTop() {
    final controller = tab == 2 ? settingsScroll : pageScroll;
    if (!controller.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(0);
    } else {
      unawaited(
        controller.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  Widget playlistPlaybackMenu(List<Track> rows) => Material(
    color: canvas,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () =>
                      player.startTracks(rows, lib.root, playAll: true),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('모두 재생'),
                ),
                OutlinedButton.icon(
                  onPressed: () => action(() async {
                    await player.startTracks(
                      rows,
                      lib.root,
                      index: math.Random().nextInt(rows.length),
                      shuffle: true,
                    );
                  }),
                  icon: const Icon(Icons.shuffle),
                  label: const Text('셔플'),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          playlistMenu(selectedPlaylist!),
        ],
      ),
    ),
  );

  void closeDetail() {
    if (!showingDetail) return;
    dismissSearch();
    setState(() {
      group = null;
      selectedPlaylist = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final active = TabContentTransition.of(context)?.active != false;
    final navigation = wide
        ? null
        : NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: changeTab,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.library_music_outlined),
                selectedIcon: Icon(Icons.library_music),
                label: '보관함',
              ),
              NavigationDestination(
                icon: Icon(Icons.queue_music),
                label: '재생목록',
              ),
              NavigationDestination(icon: Icon(Icons.tune), label: '설정'),
            ],
          );
    final content = FloatingMiniPlayer(
      navigation: navigation,
      backgroundColor: canvas,
      bodyBuilder: (context, bottomInset) => switch (tab) {
        2 => settings(bottomInset: bottomInset),
        _ => libraryBody(bottomInset: bottomInset),
      },
      miniPlayer: miniPlayer(),
    );
    return PopScope<void>(
      canPop: !showingDetail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) closeDetail();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: wide
              ? Row(
                  children: [
                    Opacity(
                      opacity: active ? 1 : 0,
                      child: SizedBox(
                        width: 218,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.fromLTRB(24, 32, 20, 36),
                              child: Text(
                                'sonora',
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.5,
                                ),
                              ),
                            ),
                            ...[
                              (Icons.library_music_outlined, '보관함'),
                              (Icons.queue_music, '재생목록'),
                              (Icons.tune, '설정'),
                            ].indexed.map(
                              (e) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                child: ListTile(
                                  selected: tab == e.$1,
                                  selectedTileColor: panel,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  leading: Icon(e.$2.$1),
                                  title: Text(e.$2.$2),
                                  onTap: () => changeTab(e.$1),
                                ),
                              ),
                            ),
                            const Spacer(),
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'YOUR MUSIC.\nYOUR SPACE.',
                                style: TextStyle(
                                  color: Colors.white38,
                                  height: 1.8,
                                  letterSpacing: 2,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Opacity(
                      opacity: active ? 1 : 0,
                      child: const VerticalDivider(
                        width: 1,
                        color: Colors.white10,
                      ),
                    ),
                    Expanded(child: content),
                  ],
                )
              : content,
        ),
      ),
    );
  }

  Widget libraryBody({double bottomInset = 0}) {
    final rows = visible;
    final hideLocalMusic = tab == 0 && !lib.settings.libraryOfflineMode;
    final libraryCount = lib.tracks
        .where(
          (track) => track.isLocalSource == lib.settings.libraryOfflineMode,
        )
        .length;
    final artistAlbums = tab == 0 && category == '아티스트' && group != null;
    final albumTiles = category == '앨범' || artistAlbums;
    final grouped =
        artistAlbums ||
        (tab == 0 && group == null && ['앨범', '아티스트', '장르'].contains(category));
    // Sliver builders run while scrolling. Index the groups once here, rather
    // than scanning every song again for each album/artist/genre tile.
    final groups = <String, List<Track>>{};
    if (grouped) {
      for (final track in rows) {
        (groups[artistAlbums ? albums.key(track) : groupKey(track)] ??= []).add(
          track,
        );
      }
    }
    String tileLabel(String key) =>
        albumTiles ? albums.label(key) : groupLabel(key);
    final keys = artistAlbums
        ? (groups.keys.toList()..sort(albums.newestFirst))
        : sortedByMusicName(groups.keys, tileLabel);
    return LayoutBuilder(
      builder: (context, viewport) => CustomScrollView(
        key: ValueKey('tab-$tab/$pageScrollKey'),
        controller: pageScroll,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (showingDetail)
                        IconButton(
                          key: const Key('library-detail-back'),
                          tooltip: '뒤로가기',
                          onPressed: closeDetail,
                          icon: const Icon(Icons.arrow_back),
                        ),
                      Expanded(
                        child: Text(
                          (group == null ? null : groupLabel(group!)) ??
                              selectedPlaylist?.name ??
                              (tab == 1 ? '재생목록' : '보관함'),
                          key: const Key('library-heading'),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1,
                          ),
                        ),
                      ),
                      if (tab == 0 && !showingDetail)
                        Padding(
                          padding: EdgeInsets.only(
                            right: lib.settings.libraryOfflineMode ? 4 : 0,
                          ),
                          child: Semantics(
                            toggled: lib.settings.libraryOfflineMode,
                            child: TextButton(
                              key: const Key('library-offline-mode'),
                              style: TextButton.styleFrom(
                                foregroundColor: lib.settings.libraryOfflineMode
                                    ? accent
                                    : Colors.white70,
                                backgroundColor: lib.settings.libraryOfflineMode
                                    ? accent.withValues(alpha: .12)
                                    : panel,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                textStyle: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(fontSize: 16),
                              ),
                              onPressed: () {
                                dismissSearch();
                                unawaited(
                                  action(
                                    () => lib.settings.setLibraryOfflineMode(
                                      !lib.settings.libraryOfflineMode,
                                    ),
                                  ),
                                );
                              },
                              child: const Text('오프라인 모드'),
                            ),
                          ),
                        ),
                      if (selectedPlaylist != null) ...[
                        if (lib.playlistTracks(selectedPlaylist!).isEmpty)
                          IconButton(
                            key: const Key('playlist-add-from-library'),
                            tooltip: '보관함에서 추가하기',
                            onPressed: addFromLibrary,
                            icon: const Icon(
                              Icons.add_circle_outline,
                              color: accent,
                              size: 30,
                            ),
                          ),
                      ] else if (tab == 1)
                        IconButton(
                          key: const Key('playlist-create'),
                          tooltip: '새 플레이리스트',
                          onPressed: createPlaylist,
                          icon: const Icon(
                            Icons.add_circle_outline,
                            color: accent,
                            size: 30,
                          ),
                        )
                      else if (showingDetail ||
                          lib.settings.libraryOfflineMode) ...[
                        if (Platform.isAndroid)
                          PopupMenuButton<String>(
                            key: const Key('library-import'),
                            tooltip: '음악 불러오기',
                            enabled: !lib.importing,
                            icon: const Icon(
                              Icons.add_circle_outline,
                              color: accent,
                              size: 30,
                            ),
                            onSelected: (value) {
                              if (value == 'folder') {
                                importFolder();
                              } else {
                                import();
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'files',
                                child: ListTile(
                                  leading: Icon(Icons.audio_file_outlined),
                                  title: Text('음악 파일 불러오기'),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'folder',
                                child: ListTile(
                                  leading: Icon(Icons.folder_open),
                                  title: Text('폴더 전체 불러오기'),
                                  subtitle: Text('하위 폴더도 포함'),
                                ),
                              ),
                            ],
                          )
                        else
                          IconButton(
                            key: const Key('library-import'),
                            tooltip: '음악 가져오기',
                            onPressed: lib.importing ? null : import,
                            icon: const Icon(
                              Icons.add_circle_outline,
                              color: accent,
                              size: 30,
                            ),
                          ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tab == 1 ? '마음에 드는 순서로, 나만의 흐름으로.' : '$libraryCount곡의 음악',
                    style: const TextStyle(color: Colors.white54),
                  ),
                  if (lib.importing) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(
                      '가져오는 중 · ${lib.progress}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (tab == 0) ...[
                    const SizedBox(height: 24),
                    TextField(
                      focusNode: searchFocus,
                      onChanged: (v) => setState(() => query = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '노래, 아티스트, 앨범 검색',
                      ),
                    ),
                    const SizedBox(height: 18),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: categories
                            .map(
                              (c) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(c),
                                  selected: category == c,
                                  onSelected: (_) {
                                    setState(() {
                                      category = c;
                                      group = null;
                                    });
                                    if (c == '아티스트') {
                                      unawaited(
                                        action(
                                          () => lib.ensureAlbumDetails(
                                            lib.tracks,
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ],
                  if (tab == 0 &&
                      (group != null || category == '노래') &&
                      rows.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final showSort = tab == 0 && category == '노래';
                        final compact = showSort && constraints.maxWidth < 300;
                        final controls = <Widget>[
                          FilledButton.icon(
                            style: compact
                                ? FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  )
                                : null,
                            onPressed: () => player.startTracks(
                              rows,
                              lib.root,
                              playAll: true,
                            ),
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('모두 재생'),
                          ),
                          OutlinedButton.icon(
                            style: compact
                                ? OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  )
                                : null,
                            onPressed: () => action(() async {
                              await player.startTracks(
                                rows,
                                lib.root,
                                index: math.Random().nextInt(rows.length),
                                shuffle: true,
                              );
                            }),
                            icon: const Icon(Icons.shuffle),
                            label: const Text('셔플'),
                          ),
                        ];
                        if (!showSort) {
                          return Wrap(spacing: 12, children: controls);
                        }
                        return Row(
                          children: [
                            controls[0],
                            const SizedBox(width: 12),
                            controls[1],
                            const Spacer(),
                            PopupMenuButton<SongSort>(
                              key: const Key('library-song-sort'),
                              tooltip: '노래 정렬',
                              icon: const Icon(Icons.sort),
                              onSelected: (value) {
                                dismissSearch();
                                unawaited(
                                  action(() => lib.settings.setSongSort(value)),
                                );
                              },
                              itemBuilder: (_) => [
                                CheckedPopupMenuItem(
                                  value: SongSort.title,
                                  checked: songSort == SongSort.title,
                                  child: const Text('제목순'),
                                ),
                                CheckedPopupMenuItem(
                                  value: SongSort.recentlyAdded,
                                  checked: songSort == SongSort.recentlyAdded,
                                  child: const Text('최근 추가순'),
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (tab == 1 && selectedPlaylist != null && rows.isNotEmpty)
            PinnedHeaderSliver(
              key: const Key('playlist-pinned-menu'),
              child: playlistPlaybackMenu(rows),
            ),
          if (tab == 1 && selectedPlaylist == null)
            SliverList.builder(
              itemCount: lib.playlists.length,
              itemBuilder: (context, i) {
                final list = lib.playlists[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  leading: const CircleAvatar(
                    backgroundColor: panel,
                    child: Icon(Icons.queue_music, color: accent),
                  ),
                  title: Text(list.name),
                  subtitle: Text('${list.tracks.length}곡'),
                  onTap: () => setState(() => selectedPlaylist = list),
                  trailing: IconButton(
                    tooltip: '재생목록 삭제',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => deleteList(list),
                  ),
                );
              },
            )
          else if (grouped)
            SliverPadding(
              padding: const EdgeInsets.all(24),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: math.max(
                    2,
                    ((viewport.maxWidth - 48) / 190).floor(),
                  ),
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 18,
                  childAspectRatio: .77,
                ),
                itemCount: keys.length,
                itemBuilder: (context, i) {
                  final tracks = groups[keys[i]]!;
                  BuildContext? coverContext;
                  return InkWell(
                    key: ValueKey(keys[i]),
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      dismissSearch();
                      if (albumTiles) {
                        final box =
                            coverContext?.findRenderObject() as RenderBox?;
                        if (box != null && box.hasSize) {
                          openAlbum(
                            keys[i],
                            box.localToGlobal(Offset.zero) & box.size,
                          );
                        }
                      } else {
                        setState(() => group = keys[i]);
                        if (category == '아티스트') {
                          unawaited(
                            action(() => lib.ensureAlbumDetails(tracks)),
                          );
                        }
                      }
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, c) {
                              coverContext = context;
                              final art = Artwork(
                                track: tracks.first,
                                root: lib.root,
                                size: c.maxWidth,
                              );
                              return albumTiles
                                  ? AlbumCoverHero(
                                      albumKey: keys[i],
                                      child: art,
                                    )
                                  : art;
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          tileLabel(keys[i]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${tracks.length}곡',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            )
          else
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) => trackRow(rows[i], rows, i),
            ),
          if ((tab == 1 && selectedPlaylist == null && lib.playlists.isEmpty) ||
              ((tab == 0 || selectedPlaylist != null) && rows.isEmpty))
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.graphic_eq, size: 66, color: accent),
                    const SizedBox(height: 20),
                    Text(
                      query.isNotEmpty
                          ? '검색 결과가 없습니다'
                          : selectedPlaylist != null
                          ? '보관함에서 곡을 추가하세요'
                          : tab == 1
                          ? '첫 번째 재생목록을 만들어 보세요'
                          : hideLocalMusic
                          ? '표시할 음악이 없습니다'
                          : '당신의 음악을 위한 공간',
                      style: const TextStyle(fontSize: 20),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      selectedPlaylist != null
                          ? '보관함에 저장된 곡을 선택해 추가할 수 있습니다.'
                          : tab == 1
                          ? '오른쪽 위 + 버튼으로 새 플레이리스트를 만드세요.'
                          : hideLocalMusic
                          ? '기기에 저장된 음악은 오프라인 모드를 켜면 표시됩니다.'
                          : Platform.isAndroid
                          ? 'FLAC, WAV, ALAC, AAC, MP3와 Dolby 오디오\n원래 위치의 음악 파일을 직접 재생합니다.'
                          : 'FLAC, WAV, ALAC, AAC, MP3와 Dolby 오디오\n파일을 선택하면 기기에 안전하게 보관합니다.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white54,
                        height: 1.7,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (selectedPlaylist != null)
                      FilledButton.icon(
                        onPressed: addFromLibrary,
                        icon: const Icon(Icons.library_music_outlined),
                        label: const Text('보관함에서 추가하기'),
                      )
                    else if (tab == 0 && !hideLocalMusic) ...[
                      FilledButton.icon(
                        onPressed: lib.importing ? null : import,
                        icon: const Icon(Icons.audio_file_outlined),
                        label: Text(
                          Platform.isAndroid ? '음악 파일 불러오기' : '음악 파일 가져오기',
                        ),
                      ),
                      if (Platform.isAndroid) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: lib.importing ? null : importFolder,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('폴더 전체 불러오기'),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '선택한 폴더와 하위 폴더의 음악을 함께 불러옵니다.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: 24 + bottomInset)),
        ],
      ),
    );
  }

  Future<void> deleteList(Playlist list) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${list.name} 삭제'),
        content: const Text('재생목록만 삭제합니다. 음악 파일은 보관함에 남습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await action(() async {
        await lib.deletePlaylist(list);
        if (mounted && identical(selectedPlaylist, list)) {
          setState(() {
            selectedPlaylist = null;
            query = '';
          });
        }
      });
    }
  }

  Widget songArtwork(Track track, {double size = 52}) => PlayingSongArtwork(
    playback: playingArtwork,
    trackId: track.id,
    child: Artwork(track: track, root: lib.root, size: size),
  );

  Widget trackRow(Track track, List<Track> rows, int index) {
    final menu = PopupMenuButton<String>(
      tooltip: '곡 메뉴',
      icon: const Icon(Icons.more_horiz),
      onSelected: (v) {
        if (v == 'add') addToPlaylist(track);
        if (v == 'info') showQuality(context, track, root: lib.root);
        if (v == 'remove') {
          action(() => lib.removeFromPlaylist(selectedPlaylist!, track));
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'add', child: Text('재생목록에 추가')),
        const PopupMenuItem(value: 'info', child: Text('오디오 정보')),
        if (selectedPlaylist != null)
          const PopupMenuItem(value: 'remove', child: Text('이 재생목록에서 제거')),
      ],
    );
    if (selectedPlaylist != null || (tab == 0 && category == '노래')) {
      return CompactSongRow(
        key: ValueKey('song-row-${track.id}'),
        track: track,
        artwork: songArtwork(track, size: 48),
        onTap: () => player.startTracks(rows, lib.root, index: index),
        trailing: menu,
      );
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 5),
      leading: songArtwork(track),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${track.artist}\n${track.info.label}',
        maxLines: 2,
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
      isThreeLine: true,
      onTap: () => player.startTracks(rows, lib.root, index: index),
      trailing: menu,
    );
  }

  Widget settings({double bottomInset = 0}) => ListView(
    key: const PageStorageKey('settings-page'),
    controller: settingsScroll,
    padding: EdgeInsets.fromLTRB(28, 28, 28, 28 + bottomInset),
    children: [
      const Text(
        '설정',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 28),
      ListTile(
        key: const Key('settings-playback'),
        contentPadding: EdgeInsets.zero,
        minTileHeight: 56,
        title: const Text(
          '재생',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => PlaybackSettings(settings: lib.settings),
          ),
        ),
      ),
      const SizedBox(height: 11),
      ListTile(
        key: const Key('settings-audio'),
        contentPadding: EdgeInsets.zero,
        minTileHeight: 56,
        title: const Text(
          '오디오',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) =>
                AudioSettings(settings: lib.settings, player: player),
          ),
        ),
      ),
      const SizedBox(height: 12),
      const ListTile(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 56,
        title: Text(
          '가사 동기화',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
      ListenableBuilder(
        listenable: lib.settings,
        builder: (context, _) => SwitchListTile(
          key: const Key('lyrics-line-breaks-setting'),
          title: const Text('줄바꿈 활성화'),
          subtitle: const Text('동기 가사에 저장된 빈 줄과 줄바꿈을 유지합니다.'),
          value: lib.settings.lyricsLineBreaks,
          onChanged: (value) =>
              action(() => lib.settings.setLyricsLineBreaks(value)),
        ),
      ),
      const SizedBox(height: 17),
      ListTile(
        key: const Key('settings-backup'),
        contentPadding: EdgeInsets.zero,
        minTileHeight: 56,
        title: const Text(
          '백업/복원',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => BackupSettings(
              library: lib,
              onSettingsRestored: player.reloadStoredPreferences,
            ),
          ),
        ),
      ),
      const SizedBox(height: 9),
      ListTile(
        key: const Key('settings-information'),
        leading: const Icon(Icons.info_outline, color: accent),
        title: const Text('정보'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context)
            .push<void>(MaterialPageRoute<void>(builder: (_) => information())),
      ),
    ],
  );

  Widget information() => Scaffold(
    appBar: AppBar(title: const Text('정보')),
    body: ListView(
      key: const PageStorageKey('information-page'),
      padding: const EdgeInsets.all(28),
      children: [
        ListTile(
          leading: const Icon(Icons.offline_pin_outlined, color: accent),
          title: const Text('로컬 우선'),
          subtitle: Text(
            Platform.isAndroid
                ? '새로 불러온 음악은 원래 위치에서 직접 재생합니다. 원본을 이동·삭제하거나 접근 권한을 해제하면 다시 불러와 주세요. 기존에 가져온 복사본은 유지됩니다.'
                : '가져온 음악은 앱 전용 저장소에 복사됩니다. 원본 파일을 옮겨도 보관함은 유지됩니다. 앱 삭제 시 저장된 음악도 삭제됩니다.',
          ),
        ),
        const ListTile(
          leading: Icon(Icons.high_quality_outlined, color: accent),
          title: Text('음질 표시는 원본 파일 기준'),
          subtitle: Text(
            '무손실은 FLAC·ALAC·PCM, 고해상도 무손실은 48 kHz를 초과하는 무손실 소스입니다. 실제 출력의 샘플레이트나 무손실 전송을 보장하지 않습니다.',
          ),
        ),
        const ListTile(
          leading: Icon(Icons.surround_sound_outlined, color: accent),
          title: Text('돌비 애트모스: 감지와 출력은 별개'),
          subtitle: Text(
            'MP4의 E-AC-3 JOC 확장을 확인한 경우에만 돌비 애트모스를 표시합니다. raw E-AC-3와 기타 돌비 애트모스 방식은 미확인입니다. 출력 경로의 실제 돌비 애트모스 활성 상태는 이 앱에서 검증하지 않습니다.',
          ),
        ),
        const ListTile(
          leading: Icon(Icons.headphones, color: accent),
          title: Text('기기별 코덱 지원'),
          subtitle: Text(
            '재생은 iOS AVPlayer와 Android 소프트웨어 디코더를 사용합니다. ALAC M4A를 Android에서도 재생할 수 있으며, 손상된 파일이나 DRM 음악은 지원하지 않습니다.',
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Sonora 1.0.6\n자체 UI · Apple과 무관한 독립 프로젝트',
          style: TextStyle(color: Colors.white38),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'Sonora',
            applicationVersion: '1.0.6',
          ),
          child: const Text('오픈소스 라이선스'),
        ),
      ],
    ),
  );
  Widget miniPlayer() => StreamBuilder<MediaItem?>(
    stream: player.mediaItem,
    initialData: player.mediaItem.value,
    builder: (context, snapshot) {
      final media = snapshot.data;
      if (media == null) return const SizedBox.shrink();
      final track = lib.tracks
          .where((t) => t.id == media.extras?['trackId'])
          .firstOrNull;
      final path = track?.artPath(lib.root);
      if (path != null) {
        final pixels = playbackArtworkPixels(
          MediaQuery.sizeOf(context),
          MediaQuery.devicePixelRatioOf(context),
        );
        final request = (path, pixels);
        if (warmedArtwork != request) {
          warmedArtwork = request;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || warmedArtwork != request) return;
            // Decode before the sheet starts moving; errors remain handled by
            // the normal artwork fallback. Only the current cover is warmed.
            unawaited(
              precacheImage(
                boundedArtwork(path, pixels: pixels),
                context,
                onError: (_, _) {},
              ),
            );
            unawaited(
              precacheImage(
                boundedArtwork(path, pixels: 256),
                context,
                onError: (_, _) {},
              ),
            );
            unawaited(warmArtworkTone(path));
          });
        }
      }
      BuildContext? coverContext;
      return Transform.translate(
        // The 3px bottom padding minus this translation leaves a -2.8px gap.
        offset: Offset(0, MediaQuery.sizeOf(context).width >= 760 ? 0 : 5.8),
        child: MiniPlayerDismiss(
          key: ValueKey('mini-player-dismiss-${media.id}'),
          onClose: player.closePlayback,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 3, 14, 3),
            child: Material(
              key: const Key('mini-player'),
              // Keep the original composite shade while blocking the moving
              // list text behind the newly floating card.
              color: Color.alphaBlend(
                const Color(0xb32a2a2c),
                FloatingMiniPlayer.backgroundOf(context) ?? canvas,
              ),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: const BorderSide(color: Colors.white12),
              ),
              child: InkWell(
                onTap: () =>
                    openNowPlaying(sourceRect: artworkRect(coverContext)),
                child: SafeArea(
                  top: false,
                  bottom: MediaQuery.sizeOf(context).width >= 760,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Builder(
                              key: const Key('mini-player-artwork-origin'),
                              builder: (context) {
                                coverContext = context;
                                miniArtworkContexts.removeWhere(
                                  (old) =>
                                      !old.mounted || identical(old, context),
                                );
                                miniArtworkContexts.add(context);
                                return ValueListenableBuilder<bool>(
                                  valueListenable: branch.miniArtworkHidden,
                                  builder: (_, hidden, cover) => Opacity(
                                    key: const Key(
                                      'mini-player-artwork-visibility',
                                    ),
                                    opacity: hidden ? 0 : 1,
                                    child: cover,
                                  ),
                                  child: Artwork(
                                    track: track,
                                    root: lib.root,
                                    size: 44,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    media.title,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w400,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    media.artist ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PlayButton(player: player),
                            IconButton(
                              tooltip: '다음 곡',
                              onPressed: player.skipToNext,
                              icon: const Icon(Icons.skip_next),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: StreamBuilder<Duration>(
                          stream: player.engine.positionStream,
                          initialData: player.engine.position,
                          builder: (context, state) => LinearProgressIndicator(
                            key: const Key('mini-player-progress'),
                            minHeight: 2,
                            color: navigationAccent,
                            backgroundColor: Colors.white12,
                            value:
                                media.duration == null ||
                                    media.duration!.inMilliseconds == 0
                                ? 0
                                : ((state.data?.inMilliseconds ?? 0) /
                                          media.duration!.inMilliseconds)
                                      .clamp(0, 1),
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
      );
    },
  );
}

bool playbackModesAvailable(SonoraPlayer player, PlaybackState? state) =>
    player.queue.value.isNotEmpty &&
    state?.processingState != AudioProcessingState.loading &&
    state?.processingState != AudioProcessingState.error;

class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.player,
    this.large = false,
    this.bare = false,
    this.largeBackground = accent,
    this.largeForeground = canvas,
  });
  final SonoraPlayer player;
  final bool large;
  final bool bare;
  final Color largeBackground;
  final Color largeForeground;
  @override
  Widget build(BuildContext context) => StreamBuilder<PlaybackState>(
    stream: player.controlsState,
    initialData: player.playbackState.value,
    builder: (context, s) {
      final playing = s.data?.playing ?? false;
      final available =
          player.queue.value.isNotEmpty &&
          s.data?.processingState != AudioProcessingState.error;
      return IconButton(
        tooltip: playing ? '일시정지' : '재생',
        style: IconButton.styleFrom(
          backgroundColor: large && !bare
              ? largeBackground
              : Colors.transparent,
          foregroundColor: large && !bare ? largeForeground : Colors.white,
        ),
        iconSize: large ? (bare ? 72 : 44) : 28,
        padding: EdgeInsets.all(large ? (bare ? 2 : 14) : 8),
        onPressed: available
            ? () => playing ? player.pause() : player.play()
            : null,
        icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
      );
    },
  );
}

void showQuality(BuildContext context, Track track, {required String root}) {
  final details = resolveQualityDetails(track, root);
  showModalBottomSheet(
    context: context,
    showDragHandle: false,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      top: false,
      bottom: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: 28,
          vertical: math.max(24.0, MediaQuery.viewPaddingOf(context).bottom),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              track.info.label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: accent,
              ),
            ),
            const SizedBox(height: 16),
            FutureBuilder<AudioInfo>(
              future: details,
              initialData: track.info,
              builder: (context, snapshot) {
                final info = snapshot.data ?? track.info;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      info.detail,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, height: 1.25),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      snapshot.connectionState != ConnectionState.done &&
                              info.bitrate == null
                          ? '비트레이트 확인 중…'
                          : info.bitrateLabel,
                      key: const Key('quality-bitrate'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.25,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 2),
            Text(
              '감지: ${track.info.evidence}',
              style: const TextStyle(color: Colors.white54, height: 1.25),
            ),
            const SizedBox(height: 20),
            const Text(
              '위 정보는 원본 파일 기준입니다.\n실제 출력 형식 / 돌비 애트모스 활성 상태: 미확인\n\nBluetooth, DAC, 운영체제 및 출력 장치에 따라 변환되거나 스테레오로 출력될 수 있습니다. E-AC-3 또는 다채널이라는 이유만으로 돌비 애트모스로 표시하지 않습니다.',
              style: TextStyle(height: 1.7),
            ),
          ],
        ),
      ),
    ),
  );
}

const _nowPlayingIvory = Colors.white;
const _nowPlayingMuted = Color(0xb3ffffff);

/// The full player artwork and its background share one transition rectangle.
class _NowPlayingFullCoverArtwork extends StatelessWidget {
  const _NowPlayingFullCoverArtwork({required this.track, required this.root});
  final Track? track;
  final String root;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return SizedBox.expand(
      key: const Key('now-playing-full-cover-artwork'),
      child: _PlaybackCoverHero(
        child: _PlaybackArtworkSurface(
          backgroundFraction: 1,
          artwork: Artwork(
            track: track,
            root: root,
            size: NowPlayingLayout.artworkRect(screen).width,
            cornerRadius: 0,
            decodePixels: playbackArtworkPixels(
              screen,
              MediaQuery.devicePixelRatioOf(context),
            ),
            imageKey: const Key('now-playing-artwork-image'),
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            semanticLabel: '원본 앨범아트 전체',
            errorArtwork: const _NowPlayingFallbackArt(),
          ),
        ),
      ),
    );
  }
}

/// One clipped surface owns the image, its album-color blend and lower shade.
/// The cover stays square while the shared rectangle changes aspect ratio.
class _PlaybackArtworkSurface extends StatelessWidget {
  const _PlaybackArtworkSurface({
    super.key,
    required this.artwork,
    this.backgroundFraction = 0,
  });
  final Artwork artwork;
  final double backgroundFraction;

  @override
  Widget build(BuildContext context) => ClipRRect(
    key: const Key('playback-artwork-clip'),
    borderRadius: BorderRadius.circular(artwork.radius),
    child: backgroundFraction == 0
        ? artwork
        : LayoutBuilder(
            builder: (context, constraints) {
              final path = artwork.track?.artPath(artwork.root);
              final rect = NowPlayingLayout.artworkRect(constraints.biggest);
              return Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: backgroundFraction,
                    child: const ColoredBox(color: Color(0xff242a28)),
                  ),
                  if (path == null)
                    const _NowPlayingFallback()
                  else
                    Positioned.fromRect(
                      rect: rect,
                      child: Artwork(
                        track: artwork.track,
                        root: artwork.root,
                        size: rect.width,
                        cornerRadius: 0,
                        decodePixels: artwork.decodePixels,
                        imageKey: artwork.imageKey,
                        fit: BoxFit.contain,
                        alignment: artwork.alignment,
                        semanticLabel: artwork.semanticLabel,
                        errorArtwork: artwork.errorArtwork,
                      ),
                    ),
                  if (path != null)
                    Opacity(
                      opacity: backgroundFraction,
                      child: AlbumArtworkBlendOverlay(path: path, cover: rect),
                    ),
                  Opacity(
                    opacity: backgroundFraction,
                    child: ClipRect(
                      clipper: _NowPlayingShadeClipper(
                        path == null ? 0 : rect.bottom,
                      ),
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) {
                          if (path == null) {
                            return const LinearGradient(
                              colors: [Colors.white, Colors.white],
                            ).createShader(bounds);
                          }
                          final bottom = rect.bottom;
                          return LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [
                              0,
                              (bottom / bounds.height).clamp(0.0, 1.0),
                              ((bottom + 24) / bounds.height).clamp(0.0, 1.0),
                              1,
                            ],
                            colors: const [
                              Colors.transparent,
                              Colors.transparent,
                              Colors.white,
                              Colors.white,
                            ],
                          ).createShader(bounds);
                        },
                        child: const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0, .44, .57, .78, 1],
                                colors: [
                                  Color(0x28000000),
                                  Color(0x00000000),
                                  Color(0x38000000),
                                  Color(0x50000000),
                                  Color(0x70000000),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
  );
}

/// Clip only the black readability shade below the cover. Color blending keeps
/// its original 169 behavior, and the lower-body shade keeps its coordinates.
class _NowPlayingShadeClipper extends CustomClipper<Rect> {
  const _NowPlayingShadeClipper(this.coverBottom);
  final double coverBottom;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    coverBottom.clamp(0.0, size.height).toDouble(),
    size.width,
    size.height,
  );

  @override
  bool shouldReclip(_NowPlayingShadeClipper oldClipper) =>
      oldClipper.coverBottom != coverBottom;
}

/// Shared-element motion includes the full album background on the large page.
class _PlaybackCoverHero extends StatelessWidget {
  const _PlaybackCoverHero({required this.child});
  final _PlaybackArtworkSurface child;

  @override
  Widget build(BuildContext context) {
    if (child.artwork.track?.artPath(child.artwork.root) == null) return child;
    return Hero(
      tag: 'now-playing-queue-cover',
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      flightShuttleBuilder: (_, animation, direction, from, to) {
        final start = (from.widget as Hero).child as _PlaybackArtworkSurface;
        final finish = (to.widget as Hero).child as _PlaybackArtworkSurface;
        final pushing = direction == HeroFlightDirection.push;
        final radius = Tween<double>(
          begin: pushing ? start.artwork.radius : finish.artwork.radius,
          end: pushing ? finish.artwork.radius : start.artwork.radius,
        );
        final background = Tween<double>(
          begin: pushing ? start.backgroundFraction : finish.backgroundFraction,
          end: pushing ? finish.backgroundFraction : start.backgroundFraction,
        );
        final target = finish.artwork;
        return AnimatedBuilder(
          animation: animation,
          builder: (_, _) => _PlaybackArtworkSurface(
            key: const Key('playback-artwork-flight'),
            backgroundFraction: background.evaluate(animation),
            artwork: Artwork(
              track: target.track,
              root: target.root,
              size: target.size,
              cornerRadius: radius.evaluate(animation),
              decodePixels: target.decodePixels,
              imageKey: const Key('queue-cover-flight'),
              fit: start.artwork.fit == target.fit
                  ? target.fit
                  : BoxFit.contain,
              alignment: target.alignment,
              semanticLabel: target.semanticLabel,
              errorArtwork: target.errorArtwork,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

class _QueueDismissRegion extends StatelessWidget {
  const _QueueDismissRegion({required this.child, this.lyricsMode = false});
  final Widget child;
  final bool lyricsMode;

  @override
  Widget build(BuildContext context) {
    final presentation = context
        .findAncestorStateOfType<_NowPlayingPresentationState>();
    return GestureDetector(
      key: Key(lyricsMode ? 'lyrics-dismiss-region' : 'queue-dismiss-region'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: presentation?.start,
      onVerticalDragUpdate: presentation?.update,
      onVerticalDragEnd: presentation?.end,
      onVerticalDragCancel: presentation?.reset,
      child: child,
    );
  }
}

class _NowPlayingFallbackArt extends StatelessWidget {
  const _NowPlayingFallbackArt();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: Icon(
        Icons.graphic_eq_rounded,
        size: constraints.maxWidth * .35,
        color: _nowPlayingIvory.withValues(alpha: .68),
      ),
    ),
  );
}

class _NowPlayingFallback extends StatelessWidget {
  const _NowPlayingFallback();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff887061), Color(0xff675248), Color(0xff282728)],
      ),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return ClipRect(
          child: Stack(
            children: [
              Positioned(
                right: -width * .35,
                top: constraints.maxHeight * .11,
                child: Container(
                  width: width * 1.15,
                  height: width * 1.15,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xffe8d3c3).withValues(alpha: .25),
                      width: math.max(8, width * .045),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: -width * .17,
                top: constraints.maxHeight * .35,
                child: Transform.rotate(
                  angle: -.32,
                  child: Container(
                    width: width * 1.18,
                    height: width * .16,
                    decoration: BoxDecoration(
                      color: const Color(0xffe9d4c6).withValues(alpha: .17),
                      borderRadius: BorderRadius.circular(width * .08),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// A new opaque page can mute the closing sheet's spring before it finishes.
/// Retire the sheet once that page covers it, without disturbing the new page.
mixin _FinishDismissWhenCovered on PageRoute<void> {
  bool get isDismissing;
  void finishDragDismiss();
  Animation<double>? _coverAnimation;
  PageRoute<dynamic>? _coverRoute;

  void _clearCoverListener() {
    _coverAnimation?.removeStatusListener(_coverStatusChanged);
    _coverAnimation = null;
    _coverRoute = null;
  }

  void _coverStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !isDismissing) return;
    final cover = _coverRoute;
    // Route notifications can run while Navigator is updating its history.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isActive &&
          !isCurrent &&
          isDismissing &&
          _coverRoute == cover &&
          cover?.isActive == true &&
          _coverAnimation?.status == AnimationStatus.completed) {
        finishDragDismiss();
      }
    });
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    _clearCoverListener();
    if (!isDismissing ||
        nextRoute is! PageRoute<dynamic> ||
        !nextRoute.opaque) {
      return;
    }
    _coverRoute = nextRoute;
    _coverAnimation = nextRoute.animation;
    _coverAnimation?.addStatusListener(_coverStatusChanged);
    if (_coverAnimation?.status == AnimationStatus.completed) {
      _coverStatusChanged(AnimationStatus.completed);
    }
  }

  @override
  void dispose() {
    _clearCoverListener();
    super.dispose();
  }
}

/// Keeps the library underneath while Now Playing follows a downward drag.
class NowPlayingRoute extends PageRouteBuilder<void>
    with _FinishDismissWhenCovered {
  factory NowPlayingRoute({
    required Library library,
    required SonoraPlayer player,
    bool reduceMotion = false,
    Rect? sourceRect,
    void Function(Object, bool)? onArtworkMoving,
  }) => NowPlayingRoute._(
    library,
    player,
    ValueNotifier<double>(0),
    ValueNotifier<Rect?>(null),
    reduceMotion,
    sourceRect,
    onArtworkMoving,
  );

  NowPlayingRoute._(
    Library library,
    SonoraPlayer player,
    this.displacement,
    this.windowBounds,
    bool reduceMotion,
    this.sourceRect,
    this.onArtworkMoving,
  ) : super(
        opaque: false,
        barrierDismissible: false,
        barrierColor: Colors.transparent,
        transitionDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 550),
        reverseTransitionDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 380),
        pageBuilder: (context, _, _) => _NowPlayingPresentation(
          displacement: displacement,
          windowBounds: windowBounds,
          sourceRect: sourceRect,
          onDismissStarted: () =>
              (ModalRoute.of(context) as NowPlayingRoute).beginDragDismiss(),
          onDismiss: () =>
              (ModalRoute.of(context) as NowPlayingRoute).finishDragDismiss(),
          child: NowPlaying(library: library, player: player),
        ),
        transitionsBuilder: (context, animation, _, child) => AnimatedBuilder(
          animation: Listenable.merge([animation, displacement, windowBounds]),
          child: RepaintBoundary(child: child),
          builder: (context, child) {
            final route = ModalRoute.of(context)! as NowPlayingRoute;
            // Keep the fully entered layout for Hero measurement and committed
            // downward dismissal, including its final zero-duration route pop.
            final progress = route.offstage || route.isDismissing
                ? 1.0
                : route.movement.value;
            return IgnorePointer(
              ignoring:
                  animation.status != AnimationStatus.completed &&
                  !route.isDismissing,
              child: NowPlayingWindowTransition(
                progress: progress,
                sourceRect: sourceRect,
                displacement: displacement.value,
                boundsOverride: windowBounds.value,
                child: child!,
              ),
            );
          },
        ),
      );

  final ValueNotifier<double> displacement;
  final ValueNotifier<Rect?> windowBounds;
  final Rect? sourceRect;
  final void Function(Object, bool)? onArtworkMoving;
  bool artworkMoving = false;

  void updateArtworkMoving() {
    final moving = windowBounds.value != null;
    if (moving == artworkMoving) return;
    artworkMoving = moving;
    onArtworkMoving?.call(this, moving);
  }

  void returnMiniArtwork() {
    if (!artworkMoving) return;
    artworkMoving = false;
    onArtworkMoving?.call(this, false);
  }

  late final CurvedAnimation movement;
  @override
  bool isDismissing = false;

  void beginDragDismiss() {
    if (isDismissing) return;
    isDismissing = true;
    changedInternalState();
  }

  @override
  Widget buildModalBarrier() => IgnorePointer(
    // A committed drag exposes the library before the spring fully settles.
    // Keep blocking cancelled pulls, but let exposed content receive taps.
    ignoring: isDismissing,
    child: super.buildModalBarrier(),
  );

  @override
  void install() {
    super.install();
    displacement.addListener(updateArtworkMoving);
    windowBounds.addListener(updateArtworkMoving);
    // Preserve the active curve when a push is reversed partway through.
    // Switching solely on animation.status would jump between two positions.
    movement = CurvedAnimation(
      parent: animation!,
      curve: AlbumWindowTransition.openingCurve,
      reverseCurve: AlbumWindowTransition.openingCurve.flipped,
    );
  }

  @override
  void finishDragDismiss() {
    if (!isActive) return;
    // Reveal the destination cover in the same handoff that retires the window.
    returnMiniArtwork();
    controller?.reverseDuration = Duration.zero;
    if (isCurrent) {
      navigator!.pop();
    } else {
      // A tap on the revealed library may have opened a new page already.
      navigator!.removeRoute(this);
    }
  }

  @override
  void dispose() {
    displacement.removeListener(updateArtworkMoving);
    windowBounds.removeListener(updateArtworkMoving);
    returnMiniArtwork();
    movement.dispose();
    super.dispose();
    displacement.dispose();
    windowBounds.dispose();
  }
}

/// Grow from the mini cover, follow a live drag, then return after release.
class NowPlayingWindowTransition extends StatelessWidget {
  const NowPlayingWindowTransition({
    super.key,
    required this.progress,
    required this.child,
    this.sourceRect,
    this.displacement = 0,
    this.boundsOverride,
    this.drawDim = true,
    this.pageTranslationKey = const Key('now-playing-page-translation'),
  });
  final double progress;
  final Rect? sourceRect;
  final double displacement;
  final Rect? boundsOverride;
  final bool drawDim;
  final Key pageTranslationKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final start =
          sourceRect ??
          Rect.fromCenter(
            center: Offset(38, size.height - 140),
            width: 44,
            height: 44,
          );
      final dragProgress = (displacement / size.height).clamp(0.0, 1.0);
      final shrink = dragProgress * dragProgress * (3 - 2 * dragProgress);
      final windowProgress = (progress * (1 - shrink)).clamp(0.0, 1.0);
      var bounds = Rect.lerp(start, Offset.zero & size, progress)!;
      if (dragProgress > 0) {
        // Follow the finger before shrinking strongly. Drift toward the mini
        // cover later, then arrive with zero vertical speed at the endpoint.
        final t = dragProgress;
        final width = ui.lerpDouble(size.width, start.width, shrink)!;
        final height = ui.lerpDouble(size.height, start.height, shrink)!;
        final centerX = ui.lerpDouble(
          size.width / 2,
          start.center.dx,
          t * t * t,
        )!;
        final top =
            size.height * t +
            (3 * start.top - 2 * size.height) * t * t +
            (size.height - 2 * start.top) * t * t * t;
        final dragged = Rect.fromLTWH(centerX - width / 2, top, width, height);
        bounds = Rect.lerp(start, dragged, progress)!;
      }
      bounds = boundsOverride ?? bounds;
      final scale = bounds.width / size.width;
      var radius =
          ui.lerpDouble(12, 28, windowProgress)! *
          (1 -
              const Interval(
                .92,
                1,
                curve: Curves.easeOut,
              ).transform(windowProgress));
      if (dragProgress > 0) {
        final rounding = (dragProgress / .16).clamp(0.0, 1.0);
        final softRounding = rounding * rounding * (3 - 2 * rounding);
        final dragRadius =
            28 * softRounding * (1 - dragProgress) + 12 * dragProgress;
        radius = ui.lerpDouble(12, dragRadius, progress)!;
      }
      final opacity = boundsOverride != null || displacement > 0
          ? 1.0
          : const Interval(
              0,
              .18,
              curve: Curves.easeOut,
            ).transform(windowProgress);
      return Stack(
        fit: StackFit.expand,
        children: [
          // These decorations must not intercept the exposed library on drag.
          if (drawDim)
            IgnorePointer(
              child: ColoredBox(
                key: const Key('now-playing-window-dim'),
                color: Colors.black.withValues(alpha: .18 * windowProgress),
              ),
            ),
          Positioned.fromRect(
            rect: bounds,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: .24 * (1 - windowProgress) * opacity,
                      ),
                      blurRadius: 24,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClipPath(
            key: const Key('now-playing-window-clip'),
            clipper: AlbumRevealClipper(bounds, radius),
            child: Transform(
              key: const Key('now-playing-window-scale'),
              transform: Matrix4.identity()
                ..translateByDouble(bounds.left, bounds.top, 0, 1)
                ..scaleByDouble(scale, scale, 1, 1),
              child: Opacity(
                opacity: opacity,
                child: Transform.translate(
                  key: pageTranslationKey,
                  offset: Offset.zero,
                  child: ClipRRect(
                    borderRadius: BorderRadius.zero,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _NowPlayingPresentation extends StatefulWidget {
  const _NowPlayingPresentation({
    required this.displacement,
    required this.windowBounds,
    this.sourceRect,
    required this.child,
    this.onDismissStarted,
    this.onDismiss,
  });
  final ValueNotifier<double> displacement;
  final ValueNotifier<Rect?> windowBounds;
  final Rect? sourceRect;
  final Widget child;
  final VoidCallback? onDismissStarted;
  final VoidCallback? onDismiss;

  @override
  State<_NowPlayingPresentation> createState() =>
      _NowPlayingPresentationState();
}

class _NowPlayingPresentationState extends State<_NowPlayingPresentation>
    with SingleTickerProviderStateMixin {
  static const spring = SpringDescription(mass: 1, stiffness: 260, damping: 34);
  late final AnimationController offset = AnimationController.unbounded(
    vsync: this,
  )..addListener(syncWindow);
  bool dragging = false;
  bool closing = false;
  Offset? pointer;
  Offset? anchor;
  Rect? dragStartBounds;
  double dragStartDistance = 0;
  double? settleStart;
  double? settleEnd;
  double settleStartDistance = 0;
  double settleEndDistance = 0;
  Rect? settleStartBounds;
  Rect? settleEndBounds;

  Rect miniRect(Size size) =>
      widget.sourceRect ??
      Rect.fromCenter(
        center: Offset(38, size.height - 140),
        width: 44,
        height: 44,
      );

  double smooth(double value) {
    final t = value.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  void syncWindow() {
    final size = MediaQuery.sizeOf(context);
    if (dragging &&
        pointer != null &&
        anchor != null &&
        dragStartBounds != null) {
      final distance = offset.value.clamp(0.0, size.height);
      final delta = distance - dragStartDistance;
      final base = dragStartBounds!;
      final baseScale = base.width / size.width;
      final minScale = miniRect(size).width / size.width;
      final scale = delta >= 0
          ? ui.lerpDouble(
              baseScale,
              minScale,
              smooth(delta / math.max(1.0, size.height - dragStartDistance)),
            )!
          : ui.lerpDouble(
              baseScale,
              1,
              smooth(-delta / math.max(1.0, dragStartDistance)),
            )!;
      // The same point in the scaled page remains directly under the finger.
      widget.windowBounds.value = Rect.fromLTWH(
        pointer!.dx - anchor!.dx * scale,
        math.max(0.0, pointer!.dy - anchor!.dy * scale),
        size.width * scale,
        base.height * scale / baseScale,
      );
      widget.displacement.value = distance;
    } else if (settleStart != null && settleEnd != null) {
      final t = ((offset.value - settleStart!) / (settleEnd! - settleStart!))
          .clamp(0.0, 1.0);
      widget.windowBounds.value = Rect.lerp(
        settleStartBounds,
        settleEndBounds,
        t,
      );
      widget.displacement.value = ui.lerpDouble(
        settleStartDistance,
        settleEndDistance,
        t,
      )!;
    }
  }

  void start(DragStartDetails details) {
    if (closing ||
        ModalRoute.of(context)?.animation?.status !=
            AnimationStatus.completed) {
      return;
    }
    offset.stop();
    final size = MediaQuery.sizeOf(context);
    final base = widget.windowBounds.value ?? Offset.zero & size;
    final scale = base.width / size.width;
    dragStartBounds = base;
    dragStartDistance = widget.displacement.value;
    pointer = details.globalPosition;
    anchor = Offset(
      (pointer!.dx - base.left) / scale,
      (pointer!.dy - base.top) / scale,
    );
    settleStart = null;
    settleEnd = null;
    dragging = true;
    offset.value = dragStartDistance;
  }

  void update(DragUpdateDetails details) {
    if (!dragging) return;
    final previous = pointer ?? details.globalPosition;
    pointer = details.globalPosition;
    offset.value = (offset.value + pointer!.dy - previous.dy).clamp(
      0.0,
      MediaQuery.sizeOf(context).height,
    );
    // Horizontal motion and a held drag beyond the shrink limit still follow.
    syncWindow();
  }

  void end(DragEndDetails details) {
    if (!dragging) return;
    dragging = false;
    final height = MediaQuery.sizeOf(context).height;
    final velocity = (details.primaryVelocity ?? 0).clamp(-3000.0, 3000.0);
    final distance = widget.displacement.value;
    final shouldClose =
        velocity >= -650 &&
        (distance >= height * .18 || (distance > 20 && velocity > 650));
    if (shouldClose) {
      setState(() => closing = true);
      widget.onDismissStarted?.call();
      settle(height, velocity, after: finishDismiss);
    } else {
      settle(0, velocity);
    }
  }

  void dismiss() {
    if (closing) return;
    dragging = false;
    setState(() => closing = true);
    widget.onDismissStarted?.call();
    settle(MediaQuery.sizeOf(context).height, 0, after: finishDismiss);
  }

  void finishDismiss() {
    if (widget.onDismiss != null) {
      widget.onDismiss!();
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> settle(
    double target,
    double velocity, {
    VoidCallback? after,
  }) async {
    offset.stop();
    final size = MediaQuery.sizeOf(context);
    settleStart = offset.value;
    settleEnd = target == 0
        ? 0
        : math.max(size.height, offset.value + size.height * .25);
    if (settleEnd == settleStart) settleEnd = settleStart! + size.height * .25;
    settleStartDistance = widget.displacement.value;
    settleEndDistance = target;
    settleStartBounds = widget.windowBounds.value ?? Offset.zero & size;
    settleEndBounds = target == 0 ? Offset.zero & size : miniRect(size);
    if (MediaQuery.disableAnimationsOf(context)) {
      offset.value = settleEnd!;
    } else {
      try {
        await offset
            .animateWith(
              ScrollSpringSimulation(
                spring,
                settleStart!,
                settleEnd!,
                velocity,
                tolerance: const Tolerance(distance: .25, velocity: 5),
              ),
            )
            .orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted) return;
    offset.value = settleEnd!;
    syncWindow();
    if (target == 0) {
      settleStart = null;
      settleEnd = null;
      widget.windowBounds.value = null;
      widget.displacement.value = 0;
      offset.value = 0;
    }
    after?.call();
  }

  void reset() {
    if (closing) return;
    dragging = false;
    settle(0, 0);
  }

  @override
  void dispose() {
    offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    onDismiss: dismiss,
    child: HeroMode(enabled: !closing, child: widget.child),
  );
}

class _NowPlayingDragRegion extends StatelessWidget {
  const _NowPlayingDragRegion();

  @override
  Widget build(BuildContext context) {
    final presentation = context
        .findAncestorStateOfType<_NowPlayingPresentationState>();
    return GestureDetector(
      key: const Key('now-playing-dismiss-region'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: presentation?.start,
      onVerticalDragUpdate: presentation?.update,
      onVerticalDragEnd: presentation?.end,
      onVerticalDragCancel: presentation?.reset,
      child: const SizedBox.expand(),
    );
  }
}

/// A queue drag dismisses the entire player; its button still toggles the queue.
class _PlaybackDetailRoute extends PageRouteBuilder<void>
    with _FinishDismissWhenCovered {
  factory _PlaybackDetailRoute({
    required Library library,
    required SonoraPlayer player,
    required Duration duration,
    required NowPlayingRoute? parent,
    bool lyricsMode = false,
  }) => _PlaybackDetailRoute._(
    library,
    player,
    duration,
    parent,
    lyricsMode,
    ValueNotifier<double>(0),
    ValueNotifier<Rect?>(null),
    ValueNotifier<bool>(false),
  );

  _PlaybackDetailRoute._(
    Library library,
    SonoraPlayer player,
    Duration duration,
    this.parent,
    this.lyricsMode,
    this.displacement,
    this.windowBounds,
    ValueNotifier<bool> leavingPlayer,
  ) : leavingPlayer = leavingPlayer,
      super(
        opaque: false,
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        pageBuilder: (context, _, _) => _NowPlayingPresentation(
          displacement: displacement,
          windowBounds: windowBounds,
          sourceRect: parent?.sourceRect,
          onDismissStarted: () =>
              (ModalRoute.of(context) as _PlaybackDetailRoute)
                  .beginDragDismiss(),
          onDismiss: () => (ModalRoute.of(context) as _PlaybackDetailRoute)
              .finishDragDismiss(),
          child: lyricsMode
              ? LyricsScreen(library: library, player: player)
              : QueueScreen(library: library, player: player),
        ),
        transitionsBuilder: (context, animation, _, child) => AnimatedBuilder(
          animation: Listenable.merge([
            animation,
            displacement,
            windowBounds,
            leavingPlayer,
          ]),
          child: child,
          builder: (context, child) {
            final progress = Curves.easeInOutCubic.transform(animation.value);
            final height = MediaQuery.sizeOf(context).height;
            final slide = leavingPlayer.value
                ? height * (1 - progress) + displacement.value * progress
                : displacement.value;
            final pageKey = Key(
              lyricsMode ? 'lyrics-page-translation' : 'queue-page-translation',
            );
            final page = HeroMode(enabled: !leavingPlayer.value, child: child!);
            final sheet = parent != null
                ? NowPlayingWindowTransition(
                    progress: 1,
                    sourceRect: parent.sourceRect,
                    displacement: displacement.value,
                    boundsOverride: windowBounds.value,
                    drawDim: false,
                    pageTranslationKey: pageKey,
                    child: page,
                  )
                : Transform.translate(
                    key: pageKey,
                    offset: Offset(0, slide),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        (displacement.value / 8).clamp(0.0, 24.0),
                      ),
                      child: page,
                    ),
                  );
            if (leavingPlayer.value) return sheet;
            return FadeTransition(
              key: Key(
                lyricsMode
                    ? 'lyrics-in-place-transition'
                    : 'queue-in-place-transition',
              ),
              opacity: AlwaysStoppedAnimation(progress),
              child: sheet,
            );
          },
        ),
      ) {
    displacement.addListener(_mirrorParent);
    windowBounds.addListener(_mirrorParent);
  }

  final NowPlayingRoute? parent;
  final bool lyricsMode;
  final ValueNotifier<double> displacement;
  final ValueNotifier<Rect?> windowBounds;
  final ValueNotifier<bool> leavingPlayer;
  @override
  bool isDismissing = false;

  void beginDragDismiss() {
    if (isDismissing) return;
    isDismissing = true;
    parent?.beginDragDismiss();
    changedInternalState();
  }

  @override
  Widget buildModalBarrier() =>
      IgnorePointer(ignoring: isDismissing, child: super.buildModalBarrier());

  @override
  void finishDragDismiss() {
    if (!isActive) return;
    final nav = navigator!;
    leavingPlayer.value = true;
    final route = parent;
    if (route != null && route.isActive && !route.isFirst) {
      nav.removeRoute(route);
    }
    // The spring has already returned both pages to the mini cover.
    controller?.reverseDuration = Duration.zero;
    if (isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(this);
    }
  }

  void _mirrorParent() {
    final route = parent;
    if (route != null && route.isActive) {
      route.windowBounds.value = windowBounds.value;
      route.displacement.value = displacement.value;
    }
  }

  @override
  void dispose() {
    displacement.removeListener(_mirrorParent);
    windowBounds.removeListener(_mirrorParent);
    final route = parent;
    if (route != null && route.isActive) {
      route.windowBounds.value = null;
      route.displacement.value = 0;
    }
    super.dispose();
    displacement.dispose();
    windowBounds.dispose();
    leavingPlayer.dispose();
  }
}

void _showPlaybackDetail(
  BuildContext context, {
  required Library library,
  required SonoraPlayer player,
  required bool lyricsMode,
}) {
  final current = ModalRoute.of(context);
  final parent = current is NowPlayingRoute
      ? current
      : current is _PlaybackDetailRoute
      ? current.parent
      : null;
  final duration = MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 400);
  final route = _PlaybackDetailRoute(
    library: library,
    player: player,
    duration: duration,
    parent: parent,
    lyricsMode: lyricsMode,
  );
  if (current is _PlaybackDetailRoute) {
    Navigator.of(context).pushReplacement<void, void>(route);
  } else {
    Navigator.of(context).push<void>(route);
  }
}

class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key, required this.library, required this.player});
  final Library library;
  final SonoraPlayer player;

  void _showQueue(BuildContext context) => _showPlaybackDetail(
    context,
    library: library,
    player: player,
    lyricsMode: false,
  );

  Future<void> _editTags(BuildContext context, Track track) async {
    await showTrackTagEditor(
      context,
      library: library,
      player: player,
      track: track,
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final sidePadding = screen.width < 380 ? 24.0 : 32.0;
    final statusBarInset = MediaQuery.viewPaddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xff242a28),
        body: ListenableBuilder(
          listenable: library,
          builder: (context, _) => StreamBuilder<MediaItem?>(
            stream: player.mediaItem,
            initialData: player.mediaItem.value,
            builder: (context, snapshot) {
              final media = snapshot.data;
              final track = media == null
                  ? null
                  : library.tracks
                        .where((t) => t.id == media.extras?['trackId'])
                        .firstOrNull;
              return Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: _NowPlayingFullCoverArtwork(
                      track: track,
                      root: library.root,
                    ),
                  ),
                  SafeArea(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final detailGap = math.max(
                          0.0,
                          screen.height * NowPlayingLayout.titleTopFraction -
                              statusBarInset -
                              42,
                        );
                        final titleTop = statusBarInset + 42 + detailGap;
                        final textWidth = math.min(
                          540.0,
                          screen.width - sidePadding * 2,
                        );
                        const tagButtonWidth = 38.0;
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
                          int lines, {
                          double? width,
                        }) {
                          final painter = TextPainter(
                            text: TextSpan(
                              text: text,
                              style: DefaultTextStyle.of(context).style
                                  .merge(style),
                            ),
                            textDirection: Directionality.of(context),
                            textScaler: MediaQuery.textScalerOf(context),
                            maxLines: lines,
                            ellipsis: '…',
                          )..layout(maxWidth: width ?? textWidth);
                          final height = painter.height;
                          painter.dispose();
                          return height;
                        }

                        final headerHeight = math.max(
                          textHeight(
                                media?.title ?? '',
                                titleStyle,
                                2,
                                width: textWidth - tagButtonWidth,
                              ) +
                              3 +
                              textHeight(media?.artist ?? '', artistStyle, 1),
                          screen.height * NowPlayingLayout.seekCenterFraction -
                              titleTop -
                              NowPlayingLayout.seekSliderHeight / 2,
                        );
                        final seekLabelsHeight =
                            NowPlayingLayout.seekLabelsHeight(
                              screen.height,
                              MediaQuery.textScalerOf(context).scale(12) * 1.2,
                            );
                        final actionsGap = math.max(
                          3.0,
                          screen.height *
                                  NowPlayingLayout.actionsCenterFraction -
                              (titleTop +
                                  headerHeight +
                                  NowPlayingLayout.seekSliderHeight +
                                  math.max(48.0, seekLabelsHeight) +
                                  4 +
                                  NowPlayingLayout.playbackControlsHeight +
                                  NowPlayingLayout.actionsHeight / 2),
                        );
                        final actionsSidePadding =
                            (screen.width *
                                        NowPlayingLayout
                                            .leftActionCenterFraction -
                                    (screen.width - textWidth) / 2 -
                                    NowPlayingLayout.actionsHeight / 2)
                                .clamp(
                                  0.0,
                                  math.max(0.0, (textWidth - 144) / 2),
                                )
                                .toDouble();
                        return SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: constraints.maxHeight,
                            ),
                            child: Column(
                              children: [
                                const SizedBox(
                                  width: 96,
                                  height: 42,
                                  key: Key('now-playing-close-area'),
                                ),
                                if (media == null)
                                  const Padding(
                                    padding: EdgeInsets.all(28),
                                    child: Text('음악을 선택하세요'),
                                  )
                                else ...[
                                  SizedBox(height: detailGap),
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: sidePadding,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 540,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          SizedBox(
                                            height: headerHeight,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Stack(
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            right:
                                                                tagButtonWidth,
                                                          ),
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            media.title,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: titleStyle,
                                                          ),
                                                          const SizedBox(
                                                            height: 3,
                                                          ),
                                                          Text(
                                                            media.artist ?? '',
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: artistStyle,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    Positioned(
                                                      top: 0,
                                                      bottom: 0,
                                                      right: 0,
                                                      width: tagButtonWidth,
                                                      child: IconButton(
                                                        key: const Key(
                                                          'now-playing-tag-editor',
                                                        ),
                                                        tooltip: '태그 편집',
                                                        padding:
                                                            EdgeInsets.zero,
                                                        style: IconButton.styleFrom(
                                                          minimumSize:
                                                              Size.zero,
                                                          tapTargetSize:
                                                              MaterialTapTargetSize
                                                                  .shrinkWrap,
                                                        ),
                                                        constraints:
                                                            const BoxConstraints.tightFor(
                                                              width:
                                                                  tagButtonWidth,
                                                              height: 44,
                                                            ),
                                                        alignment: Alignment
                                                            .centerRight,
                                                        color: _nowPlayingMuted,
                                                        iconSize: 22,
                                                        onPressed: track == null
                                                            ? null
                                                            : () => _editTags(
                                                                context,
                                                                track,
                                                              ),
                                                        icon: const Icon(
                                                          Icons.info_outline,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          SeekBar(
                                            player: player,
                                            duration:
                                                media.duration ?? Duration.zero,
                                            track: track,
                                            root: library.root,
                                            showThumb: false,
                                          ),
                                          const SizedBox(height: 4),
                                          SizedBox(
                                            height: NowPlayingLayout
                                                .playbackControlsHeight,
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.spaceEvenly,
                                              children: [
                                                IconButton(
                                                  tooltip: '이전 곡',
                                                  color: _nowPlayingIvory,
                                                  iconSize: 50,
                                                  onPressed:
                                                      player.skipToPrevious,
                                                  icon: const Icon(
                                                    Icons.fast_rewind_rounded,
                                                  ),
                                                ),
                                                PlayButton(
                                                  player: player,
                                                  large: true,
                                                  bare: true,
                                                ),
                                                IconButton(
                                                  tooltip: '다음 곡',
                                                  color: _nowPlayingIvory,
                                                  iconSize: 50,
                                                  onPressed: player.skipToNext,
                                                  icon: const Icon(
                                                    Icons.fast_forward_rounded,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          SizedBox(height: actionsGap),
                                          StreamBuilder<PlaybackState>(
                                            stream: player.controlsState,
                                            builder: (context, snapshot) {
                                              final state = snapshot.data;
                                              return Padding(
                                                padding: EdgeInsets.symmetric(
                                                  horizontal:
                                                      actionsSidePadding,
                                                ),
                                                child: SizedBox(
                                                  height: NowPlayingLayout
                                                      .actionsHeight,
                                                  child: Row(
                                                    key: const Key(
                                                      'now-playing-actions',
                                                    ),
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .spaceBetween,
                                                    children: [
                                                      LyricsButton(
                                                        buttonKey: const Key(
                                                          'now-playing-lyrics',
                                                        ),
                                                        track: track,
                                                        root: library.root,
                                                        color: _nowPlayingMuted,
                                                        onOpen: () =>
                                                            _showPlaybackDetail(
                                                              context,
                                                              library: library,
                                                              player: player,
                                                              lyricsMode: true,
                                                            ),
                                                      ),
                                                      IconButton(
                                                        key: const Key(
                                                          'now-playing-queue',
                                                        ),
                                                        constraints:
                                                            const BoxConstraints.tightFor(
                                                              width: 48,
                                                              height: 48,
                                                            ),
                                                        tooltip: '재생 대기열',
                                                        color: _nowPlayingMuted,
                                                        onPressed: () =>
                                                            _showQueue(context),
                                                        icon: const Icon(
                                                          Icons
                                                              .queue_music_rounded,
                                                        ),
                                                      ),
                                                      IconButton(
                                                        key: const Key(
                                                          'now-playing-repeat',
                                                        ),
                                                        constraints:
                                                            const BoxConstraints.tightFor(
                                                              width: 48,
                                                              height: 48,
                                                            ),
                                                        tooltip:
                                                            '반복: ${state?.repeatMode.name ?? 'none'}',
                                                        color:
                                                            state?.repeatMode ==
                                                                AudioServiceRepeatMode
                                                                    .none
                                                            ? _nowPlayingMuted
                                                            : _nowPlayingIvory,
                                                        onPressed:
                                                            playbackModesAvailable(
                                                              player,
                                                              state,
                                                            )
                                                            ? () => player.setRepeatMode(
                                                                switch (state
                                                                    ?.repeatMode) {
                                                                  AudioServiceRepeatMode
                                                                      .none =>
                                                                    AudioServiceRepeatMode
                                                                        .all,
                                                                  AudioServiceRepeatMode
                                                                      .all =>
                                                                    AudioServiceRepeatMode
                                                                        .one,
                                                                  _ =>
                                                                    AudioServiceRepeatMode
                                                                        .none,
                                                                },
                                                              )
                                                            : null,
                                                        icon: Icon(
                                                          state?.repeatMode ==
                                                                  AudioServiceRepeatMode
                                                                      .one
                                                              ? Icons
                                                                    .repeat_one_rounded
                                                              : Icons
                                                                    .repeat_rounded,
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
                                              if (state?.processingState ==
                                                  AudioProcessingState.error) {
                                                return Padding(
                                                  padding: const EdgeInsets.all(
                                                    12,
                                                  ),
                                                  child: Text(
                                                    state?.errorMessage ??
                                                        '재생 오류',
                                                    style: const TextStyle(
                                                      color:
                                                          Colors.orangeAccent,
                                                    ),
                                                  ),
                                                );
                                              }
                                              return const SizedBox.shrink();
                                            },
                                          ),
                                          const SizedBox.shrink(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: screen.height * .55,
                    child: const _NowPlayingDragRegion(),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.player,
    required this.duration,
    required this.track,
    required this.root,
    this.showQuality = true,
    this.showThumb = true,
  });
  final SonoraPlayer player;
  final Duration duration;
  final Track? track;
  final String root;
  final bool showQuality;
  final bool showThumb;
  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? dragging;
  String time(int ms) =>
      '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: StreamBuilder<Duration>(
      stream: widget.player.engine.positionStream,
      builder: (context, s) {
        final max = widget.duration.inMilliseconds.toDouble();
        final pos = (dragging ?? (s.data?.inMilliseconds ?? 0).toDouble())
            .clamp(0.0, math.max(1.0, max));
        // Keep all three labels on the reference baseline, close to the track.
        // Reserve the previous row height below so the playback controls stay put.
        final labelHeight = NowPlayingLayout.seekLabelsHeight(
          MediaQuery.sizeOf(context).height,
          MediaQuery.textScalerOf(context).scale(12) * 1.2,
        );
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: widget.showThumb
                    ? const RoundSliderThumbShape(enabledThumbRadius: 6)
                    : SliderComponentShape.noThumb,
                overlayShape: widget.showThumb
                    ? null
                    : SliderComponentShape.noOverlay,
                activeTrackColor: _nowPlayingIvory,
                inactiveTrackColor: const Color(0x66ddcfc5),
                thumbColor: _nowPlayingIvory,
                overlayColor: const Color(0x33f8f0e9),
              ),
              child: SizedBox(
                height: NowPlayingLayout.seekSliderHeight,
                child: Slider(
                  key: const Key('now-playing-seek-slider'),
                  padding: EdgeInsets.zero,
                  min: 0,
                  max: math.max(1.0, max),
                  value: pos.toDouble(),
                  onChanged: max <= 0
                      ? null
                      : (v) => setState(() => dragging = v),
                  onChangeEnd: (v) {
                    widget.player.seek(Duration(milliseconds: v.round()));
                    setState(() => dragging = null);
                  },
                ),
              ),
            ),
            SizedBox(
              height: labelHeight,
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      time(pos.round()),
                      key: const Key('now-playing-elapsed-time'),
                      style: const TextStyle(
                        color: _nowPlayingMuted,
                        fontSize: 12,
                        height: 1.2,
                      ),
                    ),
                  ),
                  Expanded(
                    child: widget.track == null || !widget.showQuality
                        ? const SizedBox.shrink()
                        : Center(
                            child: TextButton(
                              key: const Key('now-playing-quality'),
                              style: TextButton.styleFrom(
                                foregroundColor: _nowPlayingIvory.withValues(
                                  alpha: .82,
                                ),
                                backgroundColor: Colors.transparent,
                                overlayColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => showQuality(
                                context,
                                widget.track!,
                                root: widget.root,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Semantics(
                                  key: const Key('now-playing-quality-label'),
                                  label: widget.track!.info.label,
                                  child: ExcludeSemantics(
                                    child: widget.track!.info.atmos
                                        ? CustomPaint(
                                            key: const Key(
                                              'quality-dolby-atmos-icon',
                                            ),
                                            size: const Size(83, 15),
                                            painter: QualityVectorPainter(
                                              NowPlayingQualityIcon.dolbyAtmos,
                                              _nowPlayingIvory.withValues(
                                                alpha: .82,
                                              ),
                                            ),
                                          )
                                        : Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (widget
                                                  .track!
                                                  .info
                                                  .lossless) ...[
                                                CustomPaint(
                                                  key: const Key(
                                                    'quality-lossless-wave',
                                                  ),
                                                  size: const Size(14, 9),
                                                  painter: QualityVectorPainter(
                                                    NowPlayingQualityIcon
                                                        .lossless,
                                                    _nowPlayingIvory.withValues(
                                                      alpha: .82,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                              ],
                                              Text(
                                                widget.track!.info.label,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  height: 1.2,
                                                  fontWeight: FontWeight.w500,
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
                  SizedBox(
                    width: 56,
                    child: Text(
                      '-${time(math.max(0, max.round() - pos.round()))}',
                      key: const Key('now-playing-remaining-time'),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: _nowPlayingMuted,
                        fontSize: 12,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: math.max(0.0, 48 - labelHeight)),
          ],
        );
      },
    ),
  );
}

/// Full-screen Up Next view, sharing the approved transport positions.
class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key, required this.library, required this.player});
  final Library library;
  final SonoraPlayer player;
  @override
  Widget build(BuildContext context) =>
      _PlaybackDetailsScreen(library: library, player: player);
}

class LyricsScreen extends StatelessWidget {
  const LyricsScreen({super.key, required this.library, required this.player});
  final Library library;
  final SonoraPlayer player;
  @override
  Widget build(BuildContext context) => _PlaybackDetailsScreen(
    library: library,
    player: player,
    lyricsMode: true,
  );
}

class _PlaybackDetailsScreen extends StatelessWidget {
  const _PlaybackDetailsScreen({
    required this.library,
    required this.player,
    this.lyricsMode = false,
  });
  final bool lyricsMode;
  final Library library;
  final SonoraPlayer player;

  Track? trackFor(MediaItem? item) => library.tracks
      .where((track) => track.id == item?.extras?['trackId'])
      .firstOrNull;

  Widget modeButton({
    required String tooltip,
    required IconData icon,
    required bool active,
    required VoidCallback? onPressed,
  }) => Expanded(
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 23),
      style: IconButton.styleFrom(
        minimumSize: const Size(0, 38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.zero,
        foregroundColor: active ? const Color(0xff28243b) : Colors.white,
        backgroundColor: active
            ? const Color(0xbfffffff)
            : const Color(0x26ffffff),
        shape: const StadiumBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) => StreamBuilder<MediaItem?>(
      stream: player.mediaItem,
      initialData: player.mediaItem.value,
      builder: (context, mediaSnapshot) => StreamBuilder<List<MediaItem>>(
        stream: player.queue,
        initialData: player.queue.value,
        builder: (context, queueSnapshot) => StreamBuilder<PlaybackState>(
          stream: player.controlsState,
          initialData: player.playbackState.value,
          builder: (context, stateSnapshot) {
            final media = mediaSnapshot.data;
            final track = trackFor(media);
            final items = queueSnapshot.data ?? const <MediaItem>[];
            final engineIndex = player.engine.currentIndex;
            final current =
                player.engine.sequence.length == items.length &&
                    engineIndex != null &&
                    engineIndex >= 0 &&
                    engineIndex < items.length
                ? engineIndex
                : items.indexWhere((item) => item.id == media?.id);
            final order = player.engine.sequence.length == items.length
                ? player.engine.effectiveIndices
                : List.generate(items.length, (i) => i);
            final currentOrder = order.indexOf(current);
            final upcomingIndices = order
                .skip(currentOrder < 0 ? 0 : currentOrder + 1)
                .toList();
            final upcoming = upcomingIndices.map((i) => items[i]).toList();
            final state = stateSnapshot.data;
            final shuffled = state?.shuffleMode == AudioServiceShuffleMode.all;
            final repeated =
                state?.repeatMode != null &&
                state?.repeatMode != AudioServiceRepeatMode.none;
            final screen = MediaQuery.sizeOf(context);
            final side = screen.width < 380 ? 24.0 : 32.0;
            final width = math.min(540.0, screen.width - side * 2);
            final left = (screen.width - width) / 2;
            final safeTop = MediaQuery.viewPaddingOf(context).top;
            final headerTop = math.max(safeTop + 24, screen.height * .10);
            final listTop = lyricsMode
                ? headerTop + 56
                : headerTop + 56 + 16 + 38 + 16 + 43 + 6;
            final seekTop =
                screen.height * NowPlayingLayout.seekCenterFraction - 12;
            final labelsHeight = NowPlayingLayout.seekLabelsHeight(
              screen.height,
              MediaQuery.textScalerOf(context).scale(12) * 1.2,
            );
            final actionsGap = math.max(
              0.0,
              screen.height * NowPlayingLayout.actionsCenterFraction -
                  (seekTop + 24 + math.max(48.0, labelsHeight) + 4 + 76 + 24),
            );
            final actionInset = (screen.width * .24 - left - 24)
                .clamp(0.0, math.max(0.0, (width - 144) / 2))
                .toDouble();
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light,
              child: Scaffold(
                backgroundColor: const Color(0xff333b39),
                body: Stack(
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: ArtworkColorBackground(
                          path: track?.artPath(library.root),
                        ),
                      ),
                    ),
                    Positioned(
                      top: safeTop,
                      left: (screen.width - 96) / 2,
                      child: SizedBox(
                        width: 96,
                        height: 42,
                        key: const Key('queue-close'),
                      ),
                    ),
                    Positioned(
                      top: headerTop,
                      left: left,
                      width: width,
                      child: Row(
                        key: Key(
                          lyricsMode
                              ? 'lyrics-current-track'
                              : 'queue-current-track',
                        ),
                        children: [
                          _PlaybackCoverHero(
                            child: _PlaybackArtworkSurface(
                              artwork: Artwork(
                                track: track,
                                root: library.root,
                                size: 56,
                                decodePixels: playbackArtworkPixels(
                                  screen,
                                  MediaQuery.devicePixelRatioOf(context),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  media?.title ?? '재생 중인 곡 없음',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  media?.artist ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _nowPlayingMuted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!lyricsMode)
                      Positioned(
                        top: headerTop + 56 + 16,
                        left: left,
                        width: width,
                        child: Row(
                          children: [
                            modeButton(
                              tooltip: '셔플',
                              icon: Icons.shuffle_rounded,
                              active:
                                  shuffled &&
                                  playbackModesAvailable(player, state),
                              onPressed: playbackModesAvailable(player, state)
                                  ? () => player.setShuffleMode(
                                      shuffled
                                          ? AudioServiceShuffleMode.none
                                          : AudioServiceShuffleMode.all,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            modeButton(
                              tooltip:
                                  '반복: ${state?.repeatMode.name ?? 'none'}',
                              icon:
                                  state?.repeatMode ==
                                      AudioServiceRepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              active:
                                  repeated &&
                                  playbackModesAvailable(player, state),
                              onPressed: playbackModesAvailable(player, state)
                                  ? () => player.setRepeatMode(
                                      switch (state?.repeatMode) {
                                        AudioServiceRepeatMode.none =>
                                          AudioServiceRepeatMode.all,
                                        AudioServiceRepeatMode.all =>
                                          AudioServiceRepeatMode.one,
                                        _ => AudioServiceRepeatMode.none,
                                      },
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    if (!lyricsMode)
                      Positioned(
                        top: headerTop + 56 + 16 + 38 + 16,
                        left: left,
                        width: width,
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '계속 재생',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                height: 1.4,
                              ),
                            ),
                            Text(
                              '보관함의 음악',
                              style: TextStyle(
                                color: _nowPlayingMuted,
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Positioned(
                      top: listTop,
                      left: left,
                      width: width,
                      height: math.max(40.0, seekTop - listTop - 6),
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (rect) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                          stops: [0, .90, 1],
                        ).createShader(rect),
                        child: lyricsMode
                            ? ListenableBuilder(
                                listenable: library.settings,
                                builder: (context, _) => LyricsContent(
                                  key: ValueKey(track?.path(library.root)),
                                  track: track,
                                  root: library.root,
                                  preserveLineBreaks:
                                      library.settings.lyricsLineBreaks,
                                  keepScreenOn:
                                      library.settings.keepScreenOnWithLyrics,
                                  positionStream: player.engine.positionStream,
                                  initialPosition: player.engine.position,
                                  onSeek: player.seek,
                                ),
                              )
                            : upcoming.isEmpty
                            ? const Center(
                                child: Text(
                                  '다음에 재생할 곡이 없습니다',
                                  key: Key('queue-empty'),
                                  style: TextStyle(color: _nowPlayingMuted),
                                ),
                              )
                            : ReorderableListView.builder(
                                key: const Key('queue-track-list'),
                                padding: EdgeInsets.zero,
                                buildDefaultDragHandles: false,
                                itemCount: upcoming.length,
                                proxyDecorator: (child, _, _) => Material(
                                  color: const Color(0xff4d5355),
                                  borderRadius: BorderRadius.circular(10),
                                  child: child,
                                ),
                                onReorderItem: (oldIndex, newIndex) =>
                                    player.reorderQueue(
                                      upcomingIndices[oldIndex],
                                      upcomingIndices[newIndex],
                                    ),
                                itemBuilder: (context, index) {
                                  final item = upcoming[index];
                                  return SizedBox(
                                    key: ValueKey(
                                      'queue-row-${item.id}-${upcomingIndices[index]}',
                                    ),
                                    height: 56,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: InkWell(
                                            onTap: () => player.skipToQueueItem(
                                              upcomingIndices[index],
                                            ),
                                            child: Row(
                                              children: [
                                                Artwork(
                                                  track: trackFor(item),
                                                  root: library.root,
                                                  size: 48,
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Column(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        item.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 16,
                                                        ),
                                                      ),
                                                      Text(
                                                        item.artist ?? '',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color:
                                                              _nowPlayingMuted,
                                                          fontSize: 13,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        ReorderableDragStartListener(
                                          index: index,
                                          child: SizedBox(
                                            width: 40,
                                            height: 48,
                                            child: Semantics(
                                              label: '순서 변경',
                                              button: true,
                                              child: const Icon(
                                                Icons.drag_handle_rounded,
                                                color: Color(0x66ffffff),
                                                size: 22,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                    Positioned(
                      top: seekTop,
                      left: left,
                      width: width,
                      child: Column(
                        children: [
                          SeekBar(
                            player: player,
                            duration: media?.duration ?? Duration.zero,
                            track: track,
                            root: library.root,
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
                                  color: Colors.white,
                                  iconSize: 50,
                                  onPressed: player.skipToPrevious,
                                  icon: const Icon(Icons.fast_rewind_rounded),
                                ),
                                PlayButton(
                                  player: player,
                                  large: true,
                                  bare: true,
                                ),
                                IconButton(
                                  tooltip: '다음 곡',
                                  color: Colors.white,
                                  iconSize: 50,
                                  onPressed: player.skipToNext,
                                  icon: const Icon(Icons.fast_forward_rounded),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: actionsGap),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: actionInset,
                            ),
                            child: SizedBox(
                              height: 48,
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  if (lyricsMode)
                                    IconButton(
                                      key: const Key('lyrics-active-button'),
                                      tooltip: '가사 닫기',
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 48,
                                            height: 48,
                                          ),
                                      style: IconButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xff28243b,
                                        ),
                                        backgroundColor: const Color(
                                          0xbfffffff,
                                        ),
                                      ),
                                      onPressed: () => Navigator.pop(context),
                                      icon: const Icon(Icons.lyrics_outlined),
                                    )
                                  else
                                    LyricsButton(
                                      buttonKey: const Key('queue-lyrics'),
                                      track: track,
                                      root: library.root,
                                      color: _nowPlayingMuted,
                                      onOpen: () => _showPlaybackDetail(
                                        context,
                                        library: library,
                                        player: player,
                                        lyricsMode: true,
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: lyricsMode
                                        ? '재생 대기열'
                                        : '재생 대기열 닫기',
                                    key: Key(
                                      lyricsMode
                                          ? 'lyrics-queue-button'
                                          : 'queue-active-button',
                                    ),
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    style: IconButton.styleFrom(
                                      foregroundColor: lyricsMode
                                          ? _nowPlayingMuted
                                          : const Color(0xff28243b),
                                      backgroundColor: lyricsMode
                                          ? Colors.transparent
                                          : const Color(0xbfffffff),
                                    ),
                                    onPressed: () => lyricsMode
                                        ? _showPlaybackDetail(
                                            context,
                                            library: library,
                                            player: player,
                                            lyricsMode: false,
                                          )
                                        : Navigator.pop(context),
                                    icon: const Icon(Icons.queue_music_rounded),
                                  ),
                                  IconButton(
                                    key: const Key('queue-repeat'),
                                    tooltip:
                                        '반복: ${state?.repeatMode.name ?? 'none'}',
                                    color: repeated
                                        ? _nowPlayingIvory
                                        : _nowPlayingMuted,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    onPressed:
                                        playbackModesAvailable(player, state)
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
                                      state?.repeatMode ==
                                              AudioServiceRepeatMode.one
                                          ? Icons.repeat_one_rounded
                                          : Icons.repeat_rounded,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: headerTop + 56,
                      child: _QueueDismissRegion(
                        lyricsMode: lyricsMode,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}
