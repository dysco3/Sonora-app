import 'package:flutter/material.dart';

import '../services/app_settings.dart';

class PlaybackSettings extends StatelessWidget {
  const PlaybackSettings({super.key, required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const Key('playback-settings-screen'),
    appBar: AppBar(title: const Text('재생')),
    body: ListenableBuilder(
      listenable: settings,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          SwitchListTile(
            key: const Key('keep-screen-on-with-lyrics-setting'),
            contentPadding: const EdgeInsets.fromLTRB(59, 0, 24, 0),
            minTileHeight: 72,
            title: const Text('가사 표시 중 화면 켜짐 유지'),
            value: settings.keepScreenOnWithLyrics,
            onChanged: (value) async {
              try {
                await settings.setKeepScreenOnWithLyrics(value);
              } catch (_) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('재생 설정을 저장하지 못했습니다.')),
                );
              }
            },
          ),
        ],
      ),
    ),
  );
}
