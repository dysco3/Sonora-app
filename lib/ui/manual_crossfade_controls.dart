import 'package:flutter/material.dart';

import '../services/app_settings.dart';

class ManualCrossfadeControls extends StatefulWidget {
  const ManualCrossfadeControls({super.key, required this.settings});
  final AppSettings settings;

  @override
  State<ManualCrossfadeControls> createState() =>
      _ManualCrossfadeControlsState();
}

class _ManualCrossfadeControlsState extends State<ManualCrossfadeControls> {
  double draft = 6;
  bool dragging = false;

  Future<void> save({bool? enabled, int? seconds}) async {
    try {
      await widget.settings.setManualCrossfade(
        enabled: enabled,
        seconds: seconds,
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('크로스페이드 설정을 저장하지 못했습니다.')));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final settings = widget.settings;
      final seconds = dragging ? draft : settings.crossfadeSeconds.toDouble();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RadioGroup<bool>(
            groupValue: settings.crossfadeEnabled,
            onChanged: (value) {
              if (value != null) save(enabled: value);
            },
            child: Column(
              children: [
                const RadioListTile<bool>(
                  key: Key('crossfade-off'),
                  value: false,
                  title: Text('끄기'),
                ),
                RadioListTile<bool>(
                  key: const Key('crossfade-manual'),
                  value: true,
                  title: const Text('수동'),
                  subtitle: settings.crossfadeEnabled
                      ? Text('${settings.crossfadeSeconds}초')
                      : null,
                ),
              ],
            ),
          ),
          if (settings.crossfadeEnabled)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  Text(
                    '${seconds.round()}초',
                    key: const Key('crossfade-seconds'),
                  ),
                  Slider(
                    key: const Key('crossfade-duration-slider'),
                    min: 1,
                    max: 12,
                    divisions: 11,
                    value: seconds,
                    label: '${seconds.round()}초',
                    onChangeStart: (value) => setState(() {
                      dragging = true;
                      draft = value;
                    }),
                    onChanged: (value) => setState(() => draft = value),
                    onChangeEnd: (value) {
                      setState(() => dragging = false);
                      save(seconds: value.round());
                    },
                  ),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [Text('1초'), Text('12초')],
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
