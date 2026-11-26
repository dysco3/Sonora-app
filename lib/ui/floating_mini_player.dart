import 'package:flutter/material.dart';

import 'tab_content_transition.dart';

/// Content paints behind the floating card; trailing padding keeps its end usable.
class FloatingMiniPlayer extends StatefulWidget {
  const FloatingMiniPlayer({
    super.key,
    required this.bodyBuilder,
    required this.miniPlayer,
    this.navigation,
    this.backgroundColor,
  });
  final Widget Function(BuildContext, double bottomInset) bodyBuilder;
  final Widget miniPlayer;
  final Widget? navigation;
  final Color? backgroundColor;

  static Color? backgroundOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MiniPlayerBackdrop>()?.color;

  @override
  State<FloatingMiniPlayer> createState() => _FloatingMiniPlayerState();
}

class _FloatingMiniPlayerState extends State<FloatingMiniPlayer> {
  final miniBounds = GlobalKey();
  double inset = 0;
  bool measurementScheduled = false;

  void measureAfterLayout() {
    if (measurementScheduled) return;
    measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      measurementScheduled = false;
      if (!mounted) return;
      final box = miniBounds.currentContext?.findRenderObject();
      final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
      if ((height - inset).abs() > .1) setState(() => inset = height);
    });
  }

  @override
  void initState() {
    super.initState();
    measureAfterLayout();
  }

  @override
  void didUpdateWidget(FloatingMiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    measureAfterLayout();
  }

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
    delegate: _MiniPlayerLayout(),
    children: [
      LayoutId(
        id: _Slot.body,
        child: TabContentTransition.fade(
          context,
          widget.bodyBuilder(context, inset),
          backgroundColor: widget.backgroundColor,
        ),
      ),
      if (widget.navigation != null)
        LayoutId(
          id: _Slot.navigation,
          child: Opacity(
            opacity: TabContentTransition.of(context)?.active == false ? 0 : 1,
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: widget.navigation!,
            ),
          ),
        ),
      LayoutId(
        id: _Slot.player,
        child: Opacity(
          opacity: TabContentTransition.of(context)?.active == false ? 0 : 1,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              measureAfterLayout();
              return false;
            },
            child: SizeChangedLayoutNotifier(
              child: KeyedSubtree(
                key: miniBounds,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MiniPlayerBackdrop(
                      color: widget.backgroundColor,
                      child: widget.miniPlayer,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

enum _Slot { body, navigation, player }

/// Layout reserves the same tab space, but paints the moving card last.
class _MiniPlayerLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final navigationHeight = hasChild(_Slot.navigation)
        ? layoutChild(
            _Slot.navigation,
            BoxConstraints(
              minWidth: size.width,
              maxWidth: size.width,
              maxHeight: size.height,
            ),
          ).height
        : 0.0;
    if (hasChild(_Slot.navigation)) {
      positionChild(
        _Slot.navigation,
        Offset(0, size.height - navigationHeight),
      );
    }
    final bodyHeight = size.height - navigationHeight;
    layoutChild(_Slot.body, BoxConstraints.tight(Size(size.width, bodyHeight)));
    positionChild(_Slot.body, Offset.zero);
    final playerSize = layoutChild(
      _Slot.player,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: bodyHeight,
      ),
    );
    positionChild(_Slot.player, Offset(0, bodyHeight - playerSize.height));
  }

  @override
  bool shouldRelayout(_MiniPlayerLayout oldDelegate) => false;
}

class _MiniPlayerBackdrop extends InheritedWidget {
  const _MiniPlayerBackdrop({required this.color, required super.child});
  final Color? color;

  @override
  bool updateShouldNotify(_MiniPlayerBackdrop oldWidget) =>
      color != oldWidget.color;
}
