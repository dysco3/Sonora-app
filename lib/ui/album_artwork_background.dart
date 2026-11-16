import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'artwork_image.dart';
import 'artwork_palette.dart';

// Use the full cover's combined colors for a muted, stable album backdrop.
// Cache colors only; no full-sized image or per-frame pixel reads are retained.
final _albumArtworkTones = <String, Future<Color>>{};
final _nowPlayingEdgeTones = <String, Future<Color>>{};

/// Sample the lower edge that actually joins the Now Playing body. Album detail
/// keeps its existing full-cover palette; the two caches never share results.
Future<Color> nowPlayingArtworkEdgeTone(String path) {
  final cached = _nowPlayingEdgeTones.remove(path);
  final result = cached ?? _readAlbumArtworkTone(path, lowerEdge: true);
  _nowPlayingEdgeTones[path] = result;
  if (_nowPlayingEdgeTones.length > 64) {
    _nowPlayingEdgeTones.remove(_nowPlayingEdgeTones.keys.first);
  }
  return result;
}

Future<Color> albumArtworkTone(String path) {
  final cached = _albumArtworkTones.remove(path);
  if (cached != null) {
    _albumArtworkTones[path] = cached;
    return cached;
  }
  final result = _readAlbumArtworkTone(path);
  _albumArtworkTones[path] = result;
  if (_albumArtworkTones.length > 64) {
    _albumArtworkTones.remove(_albumArtworkTones.keys.first);
  }
  return result;
}

Future<Color> _readAlbumArtworkTone(
  String path, {
  bool lowerEdge = false,
}) async {
  final stream = boundedArtwork(
    path,
    pixels: 48,
  ).resolve(const ImageConfiguration());
  final ready = Completer<ImageInfo>();
  final listener = ImageStreamListener(
    (info, _) {
      if (ready.isCompleted) {
        info.dispose();
      } else {
        ready.complete(info);
      }
    },
    onError: (Object error, StackTrace? stack) {
      if (!ready.isCompleted) ready.completeError(error, stack);
    },
  );
  ImageInfo? info;
  stream.addListener(listener);
  try {
    info = await ready.future;
    final bytes = await info.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (bytes == null) return await warmArtworkTone(path);
    final rgba = bytes.buffer.asUint8List(
      bytes.offsetInBytes,
      bytes.lengthInBytes,
    );
    final width = info.image.width;
    final height = info.image.height;
    double r = 0, g = 0, b = 0, weight = 0;
    final firstRow = lowerEdge ? (height * .8).floor() : 0;
    for (var i = firstRow * width * 4; i + 3 < width * height * 4; i += 4) {
      final alpha = rgba[i + 3] / 255;
      final hsv = HSVColor.fromColor(
        Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]),
      );
      final w = lowerEdge
          ? alpha
          : alpha * (.35 + .65 * hsv.saturation) * (.35 + .65 * hsv.value);
      r += rgba[i] * w;
      g += rgba[i + 1] * w;
      b += rgba[i + 2] * w;
      weight += w;
    }
    if (weight < .01) return await warmArtworkTone(path);
    final color = Color.fromARGB(
      255,
      (r / weight).round(),
      (g / weight).round(),
      (b / weight).round(),
    );
    return color;
  } catch (_) {
    return await warmArtworkTone(path);
  } finally {
    stream.removeListener(listener);
    info?.dispose();
  }
}

LinearGradient albumArtworkBlend(Color base) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  // Every stop retains this cover's hue; smoothstep flattens both endpoints.
  colors: [
    for (final alpha in const [
      0.0,
      .043,
      .156,
      .316,
      .5,
      .684,
      .844,
      .957,
      1.0,
    ])
      base.withValues(alpha: alpha),
  ],
  stops: const [0, .125, .25, .375, .5, .625, .75, .875, 1],
);

/// Muted full-cover tone used by album detail.
Color albumArtworkBase(Color sample) {
  final hsv = HSVColor.fromColor(sample);
  return hsv
      .withSaturation(hsv.saturation)
      .withValue((hsv.value * .48).clamp(.16, .42))
      .toColor();
}

/// Now Playing uses a gentler curve at both ends without changing album detail.
LinearGradient _nowPlayingColorBlend(Color base) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    for (var i = 0; i <= 16; i++)
      () {
        final t = i / 16;
        final alpha = t * t * t * (t * (t * 6 - 15) + 10);
        return base.withValues(alpha: alpha.clamp(0.0, 1.0));
      }(),
  ],
  stops: [for (var i = 0; i <= 16; i++) i / 16],
);

/// Blend the lower cover into its sampled color with flat curve endpoints.
class AlbumArtworkBlendPainter extends CustomPainter {
  const AlbumArtworkBlendPainter({required this.base, required this.cover});
  final Color base;
  final Rect cover;
  @override
  void paint(Canvas canvas, Size size) {
    final start = cover.top + cover.height * .70;
    final shader = _nowPlayingColorBlend(
      base,
    ).createShader(Rect.fromLTWH(0, start, size.width, cover.bottom - start));
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  bool shouldRepaint(AlbumArtworkBlendPainter old) =>
      old.base != base || old.cover != cover;
}

/// Overlay only the lower cover/body. No fixed dark tint or album-detail palette.
class AlbumArtworkBlendOverlay extends StatelessWidget {
  const AlbumArtworkBlendOverlay({
    super.key,
    required this.path,
    required this.cover,
  });
  final String path;
  final Rect cover;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: FutureBuilder<Color>(
        key: ValueKey(path),
        future: nowPlayingArtworkEdgeTone(path),
        builder: (context, snapshot) {
          // Do not show a guessed overlay before the original cover is sampled.
          if (!snapshot.hasData) return const SizedBox.expand();
          return CustomPaint(
            key: const Key('now-playing-album-color-blend'),
            painter: AlbumArtworkBlendPainter(
              base: snapshot.data!,
              cover: cover,
            ),
            child: const SizedBox.expand(),
          );
        },
      ),
    ),
  );
}
