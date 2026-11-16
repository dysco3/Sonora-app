import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Bound both dimensions while retaining aspect ratio, including very tall
/// imported images. A width-only decode can still allocate an enormous bitmap.
ImageProvider boundedArtwork(String path, {required int pixels}) => ResizeImage(
  FileImage(File(path)),
  width: pixels,
  height: pixels,
  policy: ResizeImagePolicy.fit,
);

/// The original and its Hero occupy a square of min(width, height), not the
/// full portrait screen height. Share this key for prefetch and both routes.
int playbackArtworkPixels(Size screen, double devicePixelRatio) =>
    (math.min(screen.width, screen.height) * devicePixelRatio).ceil().clamp(
      1,
      2048,
    );
