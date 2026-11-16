import 'package:flutter/material.dart';

/// Fade the card itself so it can move in front of the bottom tabs.
class MiniPlayerDismiss extends StatefulWidget {
  const MiniPlayerDismiss({
    super.key,
    required this.onClose,
    required this.child,
  });
  final Future<void> Function() onClose;
  final Widget child;

  @override
  State<MiniPlayerDismiss> createState() => _MiniPlayerDismissState();
}

class _MiniPlayerDismissState extends State<MiniPlayerDismiss> {
  final fade = ValueNotifier<double>(0);

  @override
  void dispose() {
    fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dismissible(
    key: const Key('mini-player-dismiss-gesture'),
    direction: DismissDirection.down,
    dismissThresholds: const {DismissDirection.down: 0.6},
    resizeDuration: null,
    onUpdate: (details) {
      // Follow the card's movement, including its return or exit animation.
      fade.value = details.progress.clamp(0.0, 1.0);
    },
    confirmDismiss: (_) async {
      await widget.onClose();
      return true;
    },
    child: ValueListenableBuilder<double>(
      key: const Key('mini-player-dismiss-fade'),
      valueListenable: fade,
      child: widget.child,
      builder: (context, strength, child) => Opacity(
        key: const Key('mini-player-dismiss-opacity'),
        opacity: 1 - strength,
        child: child,
      ),
    ),
  );
}
