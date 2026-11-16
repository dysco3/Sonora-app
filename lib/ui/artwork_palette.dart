import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'artwork_image.dart';

const _fallbackTone = Color(0xff3d4542);
// Imported art is stored under immutable content IDs. Keep only 64 tiny color
// results, never full bitmaps; concurrent warm/queue requests share one readback.
final _tones = <String, Color>{};
final _pendingTones = <String, Future<Color>>{};

Future<Color> warmArtworkTone(String path) {
  final cached = _tones.remove(path);
  if (cached != null) {
    _tones[path] = cached;
    return Future.value(cached);
  }
  return _pendingTones.putIfAbsent(path, () async {
    try {
      final tone = await _readArtworkTone(path);
      _tones[path] = tone;
      if (_tones.length > 64) _tones.remove(_tones.keys.first);
      return tone;
    } catch (_) {
      // A missing cover may become available later; do not cache errors.
      return _fallbackTone;
    } finally {
      _pendingTones.remove(path);
    }
  });
}

Future<Color> _readArtworkTone(String path) async {
  final stream = boundedArtwork(
    path,
    pixels: 32,
  ).resolve(const ImageConfiguration());
  final ready = Completer<ImageInfo>();
  final listener = ImageStreamListener(
    (info, _) {
      if (!ready.isCompleted) {
        ready.complete(info);
      } else {
        info.dispose();
      }
    },
    onError: (Object error, StackTrace? stack) {
      if (!ready.isCompleted) ready.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  ImageInfo? info;
  try {
    info = await ready.future;
    final bytes = await info.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (bytes == null) return _fallbackTone;
    final rgba = bytes.buffer.asUint8List();
    double r = 0, g = 0, b = 0, weight = 0;
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final color = Color.fromARGB(
        rgba[i + 3],
        rgba[i],
        rgba[i + 1],
        rgba[i + 2],
      );
      final hsv = HSVColor.fromColor(color);
      final w = (rgba[i + 3] / 255) * (.15 + hsv.saturation) * hsv.value;
      r += rgba[i] * w;
      g += rgba[i + 1] * w;
      b += rgba[i + 2] * w;
      weight += w;
    }
    final average = weight < .01
        ? _fallbackTone
        : Color.fromARGB(
            255,
            (r / weight).round(),
            (g / weight).round(),
            (b / weight).round(),
          );
    final hsv = HSVColor.fromColor(average);
    final next = hsv
        .withSaturation(hsv.saturation.clamp(.18, .6))
        .withValue(hsv.value.clamp(.28, .48))
        .toColor();
    return next;
  } finally {
    stream.removeListener(listener);
    info?.dispose();
  }
}

/// A small, bounded artwork sample drives the queue's opaque color backdrop.
class ArtworkColorBackground extends StatefulWidget {
  const ArtworkColorBackground({super.key, required this.path});
  final String? path;
  @override
  State<ArtworkColorBackground> createState() => _ArtworkColorBackgroundState();
}

class _ArtworkColorBackgroundState extends State<ArtworkColorBackground> {
  Color tone = _fallbackTone;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    resolve();
  }

  @override
  void didUpdateWidget(ArtworkColorBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) resolve();
  }

  void resolve() {
    final request = ++generation;
    final path = widget.path;
    tone = path == null ? _fallbackTone : _tones[path] ?? tone;
    if (path == null) return;
    warmArtworkTone(path).then((next) {
      if (mounted && request == generation && tone != next) {
        setState(() => tone = next);
      }
    });
  }

  @override
  void dispose() {
    generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hsv = HSVColor.fromColor(tone);
    return AnimatedContainer(
      key: const Key('queue-artwork-colors'),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 350),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tone,
            hsv.withValue((hsv.value * 1.08).clamp(0, 1)).toColor(),
            hsv.withValue(hsv.value * .52).toColor(),
          ],
          stops: const [0, .42, 1],
        ),
      ),
    );
  }
}
