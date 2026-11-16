import 'dart:math' as math;
import 'dart:ui';

class NowPlayingLayout {
  static const artworkTopFraction = 0.0;
  static const titleTopFraction = .585;
  static const seekCenterFraction = .671;
  static const seekSliderHeight = 24.0;
  static const seekLabelsCenterFraction = .6935;
  static const playbackControlsHeight = 76.0;
  static const actionsHeight = 48.0;
  static const actionsCenterFraction = .93;
  static const leftActionCenterFraction = .24;

  static double seekLabelsHeight(
    double screenHeight,
    double scaledFontHeight,
  ) => math.max(
    math.max(15.0, scaledFontHeight),
    screenHeight * (seekLabelsCenterFraction - seekCenterFraction) * 2 -
        seekSliderHeight,
  );

  static Rect artworkRect(Size screen) {
    final width = math.max(1.0, screen.width);
    final height = math.max(1.0, screen.height);
    final size = math.min(width, height);
    final top = (height * artworkTopFraction)
        .clamp(0.0, math.max(0.0, height - size))
        .toDouble();
    return Rect.fromLTWH((width - size) / 2, top, size, size);
  }
}
