import 'package:flutter/material.dart';

import '../services/screen_awake.dart';

/// Mounted only when actual lyrics are displayed, independent of play/pause.
class LyricsScreenAwake extends StatefulWidget {
  const LyricsScreenAwake({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<LyricsScreenAwake> createState() => _LyricsScreenAwakeState();
}

class _LyricsScreenAwakeState extends State<LyricsScreenAwake>
    with WidgetsBindingObserver {
  bool _routeCurrent = false;
  late AppLifecycleState _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  void _update() => ScreenAwake.request(
    this,
    widget.enabled && _routeCurrent && _lifecycle == AppLifecycleState.resumed,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    // Background transitions may not produce another Flutter frame.
    _update();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ScreenAwake.request(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _update();
    return widget.child;
  }
}
