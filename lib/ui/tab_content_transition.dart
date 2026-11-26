import 'package:flutter/material.dart';

/// Tab content fades independently of the fixed playback and navigation bars.
class TabContentTransition extends InheritedWidget {
  const TabContentTransition({
    super.key,
    required this.animation,
    required this.active,
    required super.child,
  });

  final Animation<double> animation;
  final bool active;

  static TabContentTransition? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabContentTransition>();

  static Widget fade(
    BuildContext context,
    Widget child, {
    Color? backgroundColor,
  }) {
    final scope = of(context);
    if (scope == null) return child;
    return FadeTransition(
      key: const Key('tab-content-transition'),
      opacity: scope.animation,
      child: Material(
        color: backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
        child: child,
      ),
    );
  }

  @override
  bool updateShouldNotify(TabContentTransition oldWidget) =>
      animation != oldWidget.animation || active != oldWidget.active;
}
