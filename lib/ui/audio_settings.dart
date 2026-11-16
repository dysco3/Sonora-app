import 'dart:io';

import 'package:flutter/material.dart';

import '../services/app_settings.dart';
import '../services/player.dart';
import 'manual_crossfade_controls.dart';

class AudioSettings extends StatefulWidget {
  const AudioSettings({
    super.key,
    required this.settings,
    required this.player,
  });

  final AppSettings settings;
  final SonoraPlayer player;

  @override
  State<AudioSettings> createState() => _AudioSettingsState();
}

class _AudioSettingsState extends State<AudioSettings> {
  bool crossfadeExpanded = false;

  Future<void> save(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('오디오 설정을 저장하지 못했습니다.')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const Key('audio-settings-screen'),
    appBar: AppBar(title: const Text('오디오')),
    body: ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => ListTileTheme(
        data: const ListTileThemeData(
          contentPadding: EdgeInsets.symmetric(horizontal: 24),
          minTileHeight: 72,
          titleAlignment: ListTileTitleAlignment.center,
        ),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            if (Platform.isAndroid)
              SwitchListTile(
                key: const Key('sound-check-setting'),
                contentPadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
                title: const Text('사운드 자동 조절'),
                subtitle: const Text('노래 재생 음량을 동일하게 자동으로 조정합니다.'),
                value: widget.settings.soundCheckEnabled,
                onChanged: (value) => save(
                  context,
                  () => widget.player.setSoundCheckEnabled(value),
                ),
              ),
            SwitchListTile(
              key: const Key('pause-on-disconnect-setting'),
              contentPadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
              title: const Text('연결이 끊어지면 일시정지'),
              value: widget.settings.pauseOnDisconnect,
              onChanged: (value) => save(
                context,
                () => widget.settings.setPauseOnDisconnect(value),
              ),
            ),
            if (Platform.isAndroid)
              SwitchListTile(
                key: const Key('restrict-muted-playback-setting'),
                contentPadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
                title: const Text('음소거 시 재생 제한'),
                subtitle: const Text('오디오 음량이 0이면 재생을 멈춥니다.'),
                value: widget.settings.restrictMutedPlayback,
                onChanged: (value) => save(
                  context,
                  () => widget.settings.setRestrictMutedPlayback(value),
                ),
              ),
            if (Platform.isAndroid)
              SwitchListTile(
                key: const Key('resume-on-unmute-setting'),
                contentPadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
                title: const Text('음소거 해제 시 재개'),
                value: widget.settings.resumeOnUnmute,
                onChanged: widget.settings.restrictMutedPlayback
                    ? (value) => save(
                        context,
                        () => widget.settings.setResumeOnUnmute(value),
                      )
                    : null,
              ),
            ExpansionTile(
              key: const Key('crossfade-setting'),
              tilePadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
              minTileHeight: 72,
              shape: const Border(),
              collapsedShape: const Border(),
              title: const Text('크로스페이드'),
              subtitle: Text(
                widget.settings.crossfadeEnabled
                    ? '${widget.settings.crossfadeSeconds}초'
                    : '끄기',
              ),
              trailing: SizedBox(
                width: 60,
                child: Center(
                  child: AnimatedRotation(
                    turns: crossfadeExpanded ? .5 : 0,
                    duration: kThemeAnimationDuration,
                    child: const Icon(Icons.expand_more),
                  ),
                ),
              ),
              onExpansionChanged: (expanded) =>
                  setState(() => crossfadeExpanded = expanded),
              children: [ManualCrossfadeControls(settings: widget.settings)],
            ),
          ],
        ),
      ),
    ),
  );
}
