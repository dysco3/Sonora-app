import 'dart:io';

import 'descriptor_file.dart';

import 'dart:typed_data';

/// Source audio bitrate in bits/s. MP4/FLAC cover art is excluded; unknown
/// layouts return null rather than the decoded PCM rate or whole-file rate.
int? probeBitrate(String path) {
  RandomAccessFile? file;
  try {
    file = readableAudioFile(path).openSync();
    final reader = _BitrateReader(file, file.lengthSync());
    final value = reader.read();
    if (value != null && value > 0) return value;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  } finally {
    file?.closeSync();
  }
  return null;
}

class _Box {
  const _Box(this.type, this.body, this.end);
  final String type;
  final int body, end;
}

class _BitrateReader {
  _BitrateReader(this.file, this.length);
  final RandomAccessFile file;
  final int length;
  int visitedBoxes = 0;

  Uint8List bytes(int at, int size) {
    if (at < 0 || size < 0 || at + size > length) {
      throw const FormatException('Truncated bitrate metadata');
    }
    file.setPositionSync(at);
    final data = file.readSync(size);
    if (data.length != size) throw const FormatException('Short read');
    return data;
  }

  String four(Uint8List data, int at) =>
      String.fromCharCodes(data.sublist(at, at + 4));

  Iterable<_Box> boxes(int start, int end) sync* {
    for (var at = start; at + 8 <= end;) {
      if (++visitedBoxes > 10000) throw const FormatException('Too many boxes');
      final header = bytes(at, 8);
      var size = ByteData.sublistView(header).getUint32(0);
      var headerSize = 8;
      if (size == 1) {
        if (at + 16 > end) throw const FormatException('Short extended box');
        size = ByteData.sublistView(bytes(at + 8, 8)).getUint64(0);
        headerSize = 16;
      }
      if (size == 0) size = end - at;
      if (size < headerSize || size > end - at) {
        throw const FormatException('Invalid bitrate box');
      }
      yield _Box(four(header, 4), at + headerSize, at + size);
      at += size;
    }
  }

  _Box? child(_Box parent, String type) {
    for (final box in boxes(parent.body, parent.end)) {
      if (box.type == type) return box;
    }
    return null;
  }

  int? read() {
    if (length < 12) return null;
    final head = bytes(0, length < 64 ? length : 64);
    if (four(head, 4) == 'ftyp') return mp4();
    if (four(head, 0) == 'fLaC') return flac();
    if (four(head, 0) == 'RIFF' && four(head, 8) == 'WAVE') {
      for (var at = 12; at + 8 <= length;) {
        final header = bytes(at, 8);
        final size = ByteData.sublistView(header).getUint32(4, Endian.little);
        if (size > length - at - 8) return null;
        if (four(header, 0) == 'fmt ' && size >= 16) {
          return ByteData.sublistView(bytes(at + 8, 16))
                  .getUint32(8, Endian.little) *
              8;
        }
        at += 8 + size + (size & 1);
      }
    }
    var start = 0;
    if (String.fromCharCodes(head.sublist(0, 3)) == 'ID3') {
      start =
          10 +
          ((head[6] & 127) << 21) +
          ((head[7] & 127) << 14) +
          ((head[8] & 127) << 7) +
          (head[9] & 127);
      if (head[3] == 4 && (head[5] & 16) != 0) start += 10;
    }
    return rawFrames(start);
  }

  int? mp4() {
    for (final moov in boxes(0, length)) {
      if (moov.type != 'moov') continue;
      for (final track in boxes(moov.body, moov.end)) {
        if (track.type != 'trak') continue;
        final media = child(track, 'mdia');
        if (media == null) continue;
        final handler = child(media, 'hdlr');
        if (handler == null ||
            handler.end - handler.body < 12 ||
            four(bytes(handler.body, 12), 8) != 'soun') {
          continue;
        }
        final header = child(media, 'mdhd');
        final info = child(media, 'minf');
        if (header == null || info == null) continue;
        final table = child(info, 'stbl');
        if (table == null) continue;
        final sizes = child(table, 'stsz') ?? child(table, 'stz2');
        if (sizes == null || header.end - header.body < 20) continue;
        final version = bytes(header.body, 1)[0];
        if (version > 1) continue;
        final required = version == 1 ? 32 : 20;
        if (header.end - header.body < required) continue;
        final data = ByteData.sublistView(bytes(header.body, required));
        final scale = data.getUint32(version == 1 ? 20 : 12);
        final duration = version == 1 ? data.getUint64(24) : data.getUint32(16);
        if (scale == 0 ||
            duration <= 0 ||
            duration == (version == 1 ? -1 : 0xffffffff)) {
          continue;
        }
        final total = sampleBytes(sizes);
        if (total != null && total > 0 && total <= length) {
          return (total * 8 * scale / duration).round();
        }
      }
    }
    return null;
  }

  int? sampleBytes(_Box box) {
    if (box.end - box.body < 12) return null;
    final data = ByteData.sublistView(bytes(box.body, 12));
    final count = data.getUint32(8);
    if (count == 0 || count > 10000000) return null;
    final fixed = box.type == 'stsz' ? data.getUint32(4) : 0;
    if (fixed > 0) return fixed * count;
    final width = box.type == 'stsz' ? 32 : data.getUint8(7);
    if (![4, 8, 16, 32].contains(width)) return null;
    final size = (count * width + 7) ~/ 8;
    if (size > box.end - box.body - 12) return null;
    var total = 0;
    var samples = 0;
    for (var offset = 0; offset < size;) {
      final remaining = size - offset;
      final chunk = bytes(
        box.body + 12 + offset,
        remaining > 32768 ? 32768 : remaining,
      );
      final values = ByteData.sublistView(chunk);
      for (var i = 0; i < chunk.length && samples < count;) {
        if (width == 4) {
          total += chunk[i] >> 4;
          if (++samples < count) {
            total += chunk[i] & 15;
            samples++;
          }
          i++;
        } else {
          total += width == 8
              ? chunk[i]
              : width == 16
              ? values.getUint16(i)
              : values.getUint32(i);
          samples++;
          i += width ~/ 8;
        }
      }
      offset += chunk.length;
    }
    return total;
  }

  int? flac() {
    int? rate, samples;
    var at = 4;
    while (at + 4 <= length) {
      final header = bytes(at, 4);
      final size = (header[1] << 16) | (header[2] << 8) | header[3];
      if (size > length - at - 4) return null;
      if ((header[0] & 127) == 0 && size >= 34) {
        final data = ByteData.sublistView(bytes(at + 4, 34));
        final high = data.getUint32(10);
        rate = high >> 12;
        samples = ((high & 15) << 32) | data.getUint32(14);
      }
      at += 4 + size;
      if ((header[0] & 128) != 0) {
        return rate != null &&
                rate > 0 &&
                samples != null &&
                samples > 0 &&
                at < length
            ? ((length - at) * 8 * rate / samples).round()
            : null;
      }
    }
    return null;
  }

  int? rawFrames(int start) {
    var at = start, totalBytes = 0, samples = 0;
    int? rate;
    var end = length;
    if (end >= 128 && String.fromCharCodes(bytes(end - 128, 3)) == 'TAG') {
      end -= 128;
    }
    if (end >= 32 && String.fromCharCodes(bytes(end - 32, 8)) == 'APETAGEX') {
      final footer = ByteData.sublistView(bytes(end - 32, 32));
      final tagSize = footer.getUint32(12, Endian.little);
      if (tagSize >= 32 && tagSize <= end - start) {
        end -= tagSize;
        if (end >= 32 &&
            String.fromCharCodes(bytes(end - 32, 8)) == 'APETAGEX') {
          end -= 32;
        }
      }
    }
    for (var count = 0; at + 7 <= end && count < 250000; count++) {
      final h = bytes(at, 7);
      int size, frameSamples, sampleRate;
      if (h[0] == 255 && (h[1] & 224) == 224 && ((h[1] >> 1) & 3) == 1) {
        final version = (h[1] >> 3) & 3;
        final index = h[2] >> 4, rateIndex = (h[2] >> 2) & 3;
        if (version == 1 || index == 0 || index == 15 || rateIndex == 3) {
          return null;
        }
        const mpeg1 = [
          0,
          32,
          40,
          48,
          56,
          64,
          80,
          96,
          112,
          128,
          160,
          192,
          224,
          256,
          320,
        ];
        const mpeg2 = [
          0,
          8,
          16,
          24,
          32,
          40,
          48,
          56,
          64,
          80,
          96,
          112,
          128,
          144,
          160,
        ];
        final kbps = (version == 3 ? mpeg1 : mpeg2)[index];
        sampleRate =
            [44100, 48000, 32000][rateIndex] ~/
            (version == 3
                ? 1
                : version == 2
                ? 2
                : 4);
        frameSamples = version == 3 ? 1152 : 576;
        size =
            (version == 3 ? 144000 : 72000) * kbps ~/ sampleRate +
            ((h[2] >> 1) & 1);
        // Xing/Info/VBRI is a metadata frame, not audible samples.
        if (at == start && size <= end - at) {
          final mono = h[3] >> 6 == 3;
          final side = version == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17);
          final offset = 4 + side;
          final frame = bytes(at, size);
          final xing = offset + 4 <= size ? four(frame, offset) : '';
          final vbri = size >= 40 ? four(frame, 36) : '';
          if (xing == 'Xing' || xing == 'Info' || vbri == 'VBRI') {
            at += size;
            continue;
          }
        }
      } else if (h[0] == 255 && (h[1] & 0xf6) == 0xf0) {
        const rates = [
          96000,
          88200,
          64000,
          48000,
          44100,
          32000,
          24000,
          22050,
          16000,
          12000,
          11025,
          8000,
          7350,
        ];
        final index = (h[2] >> 2) & 15;
        if (index >= rates.length) return null;
        sampleRate = rates[index];
        size = ((h[3] & 3) << 11) | (h[4] << 3) | (h[5] >> 5);
        frameSamples = 1024 * ((h[6] & 3) + 1);
        if (size < ((h[1] & 1) != 0 ? 7 : 9)) return null;
      } else if (h[0] == 0x0b && h[1] == 0x77) {
        final bsid = h[5] >> 3, code = h[4] >> 6;
        if (bsid > 10 && bsid <= 16) {
          // Dependent/multiple-substream layouts need a proper timeline.
          if ((h[2] & 0xf8) != 0) return null;
          final index = code == 3 ? (h[4] >> 4) & 3 : code;
          if (index > 2) return null;
          sampleRate = (code == 3
              ? [24000, 22050, 16000]
              : [48000, 44100, 32000])[index];
          size = ((((h[2] & 7) << 8) | h[3]) + 1) * 2;
          frameSamples = 256 * (code == 3 ? 6 : [1, 2, 3, 6][(h[4] >> 4) & 3]);
        } else if (bsid <= 10 && code < 3) {
          const rates = [
            32,
            40,
            48,
            56,
            64,
            80,
            96,
            112,
            128,
            160,
            192,
            224,
            256,
            320,
            384,
            448,
            512,
            576,
            640,
          ];
          final index = (h[4] & 63) >> 1;
          if (index >= rates.length) return null;
          final kbps = rates[index];
          size = code == 0
              ? kbps * 4
              : code == 2
              ? kbps * 6
              : (kbps * 320 ~/ 147 + (h[4] & 1)) * 2;
          sampleRate =
              [48000, 44100, 32000][code] ~/ (bsid > 8 ? 1 << (bsid - 8) : 1);
          frameSamples = 1536;
        } else {
          return null;
        }
      } else {
        return null;
      }
      if (size < 7 || size > end - at || (rate != null && sampleRate != rate)) {
        return null;
      }
      rate = sampleRate;
      totalBytes += size;
      samples += frameSamples;
      at += size;
      if (at == end) return (totalBytes * 8 * rate / samples).round();
    }
    return null;
  }
}
