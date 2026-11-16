import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/track.dart';
import 'quality_icons.dart';

const _summaryStyle = TextStyle(
  color: Colors.white70,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: .4,
);
const _qualityStyle = TextStyle(
  color: Colors.white70,
  fontSize: 12,
  fontWeight: FontWeight.w500,
);

const _separator = ' · ';

/// Each source quality has its own badge; none implies an output-device mode.
class AlbumQualitySummary extends StatelessWidget {
  const AlbumQualitySummary({
    super.key,
    required this.summary,
    required this.qualities,
  });
  final String summary;
  final List<AudioInfo> qualities;

  static ({List<Size> sizes, double height, double summaryHeight}) layout(
    BuildContext context,
    String summary,
    List<AudioInfo> qualities,
    double width,
  ) {
    width = math.max(1, width);
    Size textSize(String text, TextStyle style, {int maxLines = 1}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
        ellipsis: '…',
      )..layout(maxWidth: width);
      final size = Size(painter.width.clamp(1, width), painter.height);
      painter.dispose();
      return size;
    }

    final summarySize = textSize(summary, _summaryStyle, maxLines: 2);
    final separatorSize = textSize(_separator, _summaryStyle);
    final sizes = [
      summarySize,
      for (final info in qualities)
        () {
          final badge = info.atmos
              ? Size(math.min(83, width), 15)
              : () {
                  final text = textSize(info.label, _qualityStyle);
                  return Size(
                    math.min(width, text.width + (info.lossless ? 18 : 0)),
                    math.max(info.lossless ? 9 : 0, text.height),
                  );
                }();
          return Size(
            math.min(width, badge.width + separatorSize.width),
            math.max(badge.height, separatorSize.height),
          );
        }(),
    ];
    double x = 0, runHeight = 0, height = 0;
    for (final size in sizes) {
      if (x > 0 && x + size.width > width) {
        height += runHeight + 6;
        x = 0;
        runHeight = 0;
      }
      x += size.width;
      runHeight = math.max(runHeight, size.height);
    }
    return (
      sizes: sizes,
      height: height + runHeight,
      summaryHeight: summarySize.height,
    );
  }

  static double extraHeight(
    BuildContext context,
    String summary,
    List<AudioInfo> qualities,
    double width,
  ) {
    final measured = layout(context, summary, qualities, width);
    return math.max(0, measured.height - measured.summaryHeight);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final measured = layout(context, summary, qualities, bounds.maxWidth);
      return Wrap(
        key: const Key('album-quality-summary'),
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 0,
        runSpacing: 6,
        children: [
          SizedBox(
            width: measured.sizes.first.width,
            height: measured.sizes.first.height,
            child: Text(
              summary,
              key: const Key('album-detail-summary'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _summaryStyle,
            ),
          ),
          for (var i = 0; i < qualities.length; i++)
            Semantics(
              label: qualities[i].label,
              child: SizedBox(
                key: ValueKey('album-quality-${qualities[i].label}'),
                width: measured.sizes[i + 1].width,
                height: measured.sizes[i + 1].height,
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _separator,
                          key: ValueKey(
                            'album-quality-separator-${qualities[i].label}',
                          ),
                          style: _summaryStyle,
                        ),
                        qualities[i].atmos
                            ? const CustomPaint(
                                size: Size(83, 15),
                                painter: QualityVectorPainter(
                                  NowPlayingQualityIcon.dolbyAtmos,
                                  Colors.white70,
                                ),
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (qualities[i].lossless) ...[
                                    const CustomPaint(
                                      size: Size(14, 9),
                                      painter: QualityVectorPainter(
                                        NowPlayingQualityIcon.lossless,
                                        Colors.white70,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Text(
                                    qualities[i].label,
                                    style: _qualityStyle,
                                  ),
                                ],
                              ),
                      ],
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
