import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'services/library.dart';
import 'services/player.dart';
import 'ui/app.dart';

String? _startupSupportPath;

Future<void> main([List<String> arguments = const <String>[]]) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid && arguments.isNotEmpty) {
    _startupSupportPath = arguments.first;
  }
  PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  runApp(SonoraStartup(load: initializeSonora));
}

/// Paint first, then initialize the library and platform services.
class SonoraStartup extends StatefulWidget {
  const SonoraStartup({super.key, required this.load});
  final Future<Widget> Function() load;
  @override
  State<SonoraStartup> createState() => _SonoraStartupState();
}

class _SonoraStartupState extends State<SonoraStartup> {
  late final Future<Widget> ready;
  bool reportedAppFrame = false;
  @override
  void initState() {
    super.initState();
    // Guarantee that Android receives a small, real library frame before the
    // full navigation tree and saved metadata are constructed. Calling load()
    // here used to complete in the same event turn on Android, so the shell
    // never reached the display even though it existed in this widget.
    final firstFrame = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(StartupMetrics.report('launch_shell'));
      firstFrame.complete();
    });
    ready = firstFrame.future.then((_) => widget.load());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: ready,
    builder: (context, state) {
      if (state.hasData) {
        if (!reportedAppFrame) {
          reportedAppFrame = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            StartupMetrics.report('library_screen');
          });
        }
        return state.data!;
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sonoraTheme(),
        home: Scaffold(
          backgroundColor: canvas,
          body: state.hasError
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: SelectableText(
                      'Sonora를 시작하지 못했습니다.\n저장 공간과 앱 설정을 확인한 후 다시 실행해 주세요.\n보관함 파일은 삭제하지 않았습니다.\n\n${state.error}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                )
              : const _LibraryLaunchShell(),
        ),
      );
    },
  );
}

class _LibraryLaunchShell extends StatelessWidget {
  const _LibraryLaunchShell();

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 28, 24, 4),
          child: Text(
            '보관함',
            style: TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Text('음악을 불러오는 중…', style: TextStyle(color: Colors.white54)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            height: 56,
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: const Row(
              children: [
                Icon(Icons.search, color: Colors.white54),
                SizedBox(width: 12),
                Text(
                  '노래, 아티스트, 앨범 검색',
                  style: TextStyle(color: Colors.white54),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        NavigationBar(
          selectedIndex: 0,
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.library_music),
              label: '보관함',
            ),
            NavigationDestination(icon: Icon(Icons.queue_music), label: '재생목록'),
            NavigationDestination(icon: Icon(Icons.tune), label: '설정'),
          ],
        ),
      ],
    ),
  );
}

class StartupMetrics {
  static const _channel = MethodChannel('dev.sonora.startup');

  static Future<void> report(String stage) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('report', stage);
    } catch (_) {
      // Instrumentation must never delay or break startup.
    }
  }

  static Future<void> waitForPlaybackBackend() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('awaitPlaybackBackend');
  }
}

Future<Widget> initializeSonora() async {
  final supportPath =
      _startupSupportPath ?? (await getApplicationSupportDirectory()).path;
  final library = Library(supportPath);
  // Construct the screen-facing objects immediately. Disk metadata is loaded
  // next; playback services and the decoder wait until that frame is visible.
  final playbackBackend = Completer<void>();
  final player = SonoraPlayer(
    settings: library.settings,
    backendReady: playbackBackend.future,
  );
  library.onTrackUpdated = (track) {
    if (player.queue.value.any((item) => item.extras?['trackId'] == track.id)) {
      player.refreshTrackMetadata(track, library.root);
    }
  };
  unawaited(_finishInitialization(library, player, playbackBackend));
  return SonoraApp(library: library, player: player);
}

Future<void> _finishInitialization(
  Library library,
  SonoraPlayer player,
  Completer<void> playbackBackend,
) async {
  try {
    // Disk metadata is what makes the library useful. Give it the launch path
    // by itself instead of racing it against service binding and libmpv.
    await library.load();
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    await StartupMetrics.report('library_ready');
    // Reporting library_ready starts Android's native decoder load but returns
    // immediately. Await it on a separate asynchronous call so the frame can
    // reach the display while libmpv loads on the file worker.
    await StartupMetrics.waitForPlaybackBackend();
    // Android has attached the deferred decoder plugin at this point. Release
    // any first-frame song tap exactly once; the tap is queued, never dropped.
    if (!playbackBackend.isCompleted) playbackBackend.complete();

    final service = AudioService.init<SonoraPlayer>(
      builder: () => player,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'dev.sonora.playback',
        androidNotificationChannelName: 'Sonora 음악 재생',
        androidNotificationIcon: 'drawable/sonora_notification',
        androidNotificationClickStartsActivity: true,
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    final session = AudioSession.instance.then(
      (value) => value.configure(const AudioSessionConfiguration.music()),
    );
    // Playback work begins only after the library frame is on screen. The
    // engine is warmed here so the first song tap still has a prepared backend.
    player.warmPlaybackEngine();
    await Future.wait<void>([
      service.then<void>((_) {}),
      session,
      player.reloadStoredPreferences(),
    ]);
    library.startFolderSync();
    // Cached metadata is published immediately; decoder/source preparation
    // continues without blocking the already interactive library screen.
    unawaited(
      player.restoreQueue(library.tracks, library.root).catchError((
        Object error,
        StackTrace stack,
      ) {
        player.reportStartupError(error);
      }),
    );
    unawaited(
      () async {
        await library.repairTagMetadata(
          onRepaired: (track) {
            if (player.queue.value.any(
              (item) => item.extras?['trackId'] == track.id,
            )) {
              player.refreshTrackMetadata(track, library.root);
            }
          },
        );
        await library.repairArtwork();
      }().catchError((Object _) {}),
    );
  } catch (error) {
    if (!playbackBackend.isCompleted) playbackBackend.complete();
    player.reportStartupError(error);
  }
}
