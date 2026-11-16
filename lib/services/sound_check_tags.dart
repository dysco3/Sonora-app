import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Convert the ten-word iTunNORM metadata into track loudness. This is a clean
/// implementation of the format/calculation observed in the supplied APK.
double? loudnessFromITunNorm(String text) => _iTunNormMetadata(text).loudness;

SoundCheckMetadata _iTunNormMetadata(String text) {
  final words = text.trim().split(RegExp(r'\s+'));
  if (words.length != 10 ||
      words.any((word) => !RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(word))) {
    return const SoundCheckMetadata();
  }
  final values = words.map((word) => int.parse(word, radix: 16)).toList();
  if (values.any((value) => value > 0x7fffffff)) {
    return const SoundCheckMetadata();
  }
  final power = math.max(values[0], values[1]);
  final peak = math.max(values[6], values[7]);
  if (power <= 0) return const SoundCheckMetadata();
  double gain = math.sqrt(1000 / power);
  if (peak > 0 && gain * peak >= 29200) gain = 29200 / peak;
  final loudness = -16 - 20 * math.log(gain) / math.ln10;
  // Java Math.rint uses ties-to-even. Avoid Dart's ties-away-from-zero round.
  final scaled = loudness * 10;
  final floor = scaled.floor();
  final rounded = scaled - floor == .5
      ? (floor.isEven ? floor : floor + 1)
      : scaled.round();
  return SoundCheckMetadata(
    loudness: rounded / 10,
    peakDb: peak > 0 ? 20 * math.log(peak / 32768) / math.ln10 : null,
  );
}

class SoundCheckMetadata {
  const SoundCheckMetadata({this.loudness, this.peakDb, this.gainDb});
  final double? loudness;
  final double? peakDb;

  /// ReplayGain track adjustment is already in dB; do not mistake it for LUFS.
  final double? gainDb;
}

double? readSoundCheckLoudness(File file) =>
    readSoundCheckMetadata(file).loudness;

SoundCheckMetadata readSoundCheckMetadata(
  File file, {
  bool readITunNorm = true,
}) {
  final reader = file.openSync();
  try {
    final tags = _SoundCheckTags(
      reader,
      reader.lengthSync(),
      readITunNorm: readITunNorm,
    );
    if (tags.length < 12) return const SoundCheckMetadata();
    final head = tags.bytes(0, 12);
    if (tags.four(head, 4) == 'ftyp') {
      tags.mp4(0, tags.length);
    } else if (String.fromCharCodes(head.take(3)) == 'ID3') {
      tags.id3();
    } else if (tags.four(head, 0) == 'fLaC') {
      tags.flac();
    } else if (tags.four(head, 0) == 'RIFF' && tags.four(head, 8) == 'WAVE') {
      tags.wave();
    }
    return SoundCheckMetadata(
      loudness: tags.trackLoudness ?? tags.iTunNormLoudness,
      peakDb: tags.trackLoudness != null
          ? tags.trackPeakDb
          : tags.iTunNormLoudness != null
          ? tags.iTunNormPeakDb
          : tags.replayPeakDb,
      gainDb: tags.replayGainDb,
    );
  } on FormatException {
    return const SoundCheckMetadata();
  } on RangeError {
    return const SoundCheckMetadata();
  } finally {
    reader.closeSync();
  }
}

class _SoundCheckTags {
  _SoundCheckTags(this.file, this.length, {this.readITunNorm = true});
  final bool readITunNorm;
  final RandomAccessFile file;
  final int length;
  int visited = 0;
  int bytesRead = 0;
  double? trackLoudness;
  double? trackPeakDb;
  double? iTunNormLoudness;
  double? iTunNormPeakDb;
  double? replayGainDb;
  double? replayPeakDb;

  void iTunNorm(String text) {
    if (!readITunNorm) return;
    final metadata = _iTunNormMetadata(text);
    if (iTunNormLoudness == null && metadata.loudness != null) {
      iTunNormLoudness = metadata.loudness;
      iTunNormPeakDb = metadata.peakDb;
    }
  }

  void replayGain(String name, String text) {
    final key = name.trim().toUpperCase();
    if (key == 'REPLAYGAIN_TRACK_GAIN') {
      final match = RegExp(
        r'^\s*([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*(?:dB)?\s*$',
        caseSensitive: false,
      ).firstMatch(text);
      final gain = match == null ? null : double.tryParse(match[1]!);
      if (gain != null && gain.isFinite) replayGainDb ??= gain;
    } else if (key == 'REPLAYGAIN_TRACK_PEAK') {
      final peak = double.tryParse(text.trim());
      if (peak != null && peak.isFinite && peak > 0) {
        final value = 20 * math.log(peak) / math.ln10;
        replayPeakDb = replayPeakDb == null
            ? value
            : math.max(replayPeakDb!, value);
      }
    }
  }

  void flac() {
    var at = 4;
    while (at + 4 <= length) {
      if (++visited > 10000) {
        throw const FormatException('Too many FLAC blocks');
      }
      final header = bytes(at, 4);
      final size = header[1] << 16 | header[2] << 8 | header[3];
      final end = at + 4 + size;
      if (end > length) throw const FormatException('Truncated FLAC block');
      if ((header[0] & 127) == 4) vorbisComment(at + 4, end);
      if ((header[0] & 128) != 0) return;
      at = end;
    }
  }

  void vorbisComment(int start, int end) {
    var at = start;
    int size() {
      if (at + 4 > end) throw const FormatException('Truncated Vorbis comment');
      final value = ByteData.sublistView(bytes(at, 4))
          .getUint32(0, Endian.little);
      at += 4;
      return value;
    }

    final vendorLength = size();
    at += vendorLength; // vendor, not audio or artwork
    final count = size();
    if (count > 10000) throw const FormatException('Too many Vorbis comments');
    for (var i = 0; i < count; i++) {
      final length = size();
      if (at + length > end) {
        throw const FormatException('Truncated Vorbis field');
      }
      if (length <= 65536) {
        final value = utf8.decode(bytes(at, length), allowMalformed: true);
        final separator = value.indexOf('=');
        if (separator >= 0) {
          replayGain(
            value.substring(0, separator),
            value.substring(separator + 1),
          );
        }
      }
      at += length;
    }
  }

  void wave() {
    final limit = math.min(
      length,
      ByteData.sublistView(bytes(4, 4)).getUint32(0, Endian.little) + 8,
    );
    for (var at = 12; at + 8 <= limit;) {
      if (++visited > 10000) {
        throw const FormatException('Too many WAVE chunks');
      }
      final header = bytes(at, 8);
      final size = ByteData.sublistView(header).getUint32(4, Endian.little);
      final end = at + 8 + size;
      if (end > limit) throw const FormatException('Truncated WAVE chunk');
      if (four(header, 0).toLowerCase() == 'id3 ') id3(at + 8, end);
      at = end + (size & 1);
    }
  }

  Uint8List bytes(int at, int count) {
    bytesRead += count;
    if (at < 0 ||
        count < 0 ||
        at + count > length ||
        bytesRead > 2 * 1024 * 1024) {
      throw const FormatException('Sound Check metadata exceeds read budget');
    }
    file.setPositionSync(at);
    final result = file.readSync(count);
    if (result.length != count) throw const FormatException('Short tag read');
    return result;
  }

  String four(Uint8List data, int at) =>
      String.fromCharCodes(data.sublist(at, at + 4));

  Iterable<({String type, int body, int end})> boxes(int start, int end) sync* {
    int at = start;
    while (at + 8 <= end) {
      if (++visited > 10000) {
        throw const FormatException('Too many metadata boxes');
      }
      final data = bytes(at, 8);
      int size = ByteData.sublistView(data).getUint32(0);
      int header = 8;
      if (size == 1) {
        size = ByteData.sublistView(bytes(at + 8, 8)).getUint64(0);
        header = 16;
      }
      if (size == 0) size = end - at;
      if (size < header || at + size > end) {
        throw const FormatException('Invalid box');
      }
      yield (type: four(data, 4), body: at + header, end: at + size);
      at += size;
    }
  }

  void mp4(int start, int end, [int depth = 0, bool track = false]) {
    if (depth > 12) throw const FormatException('Nested metadata');
    for (final box in boxes(start, end)) {
      if (['moov', 'trak', 'udta', 'meta', 'ilst'].contains(box.type)) {
        mp4(
          box.body + (box.type == 'meta' ? 4 : 0),
          box.end,
          depth + 1,
          track || box.type == 'trak',
        );
      } else if (box.type == '----') {
        String? domain, name, text;
        for (final item in boxes(box.body, box.end)) {
          final skip = item.type == 'data' ? 8 : 4;
          if (item.body + skip > item.end || item.end - item.body > 65536) {
            continue;
          }
          final value = utf8
              .decode(
                bytes(item.body + skip, item.end - item.body - skip),
                allowMalformed: true,
              )
              .replaceAll('\u0000', '');
          switch (item.type) {
            case 'mean':
              domain = value;
            case 'name':
              name = value;
            case 'data':
              text = value;
          }
        }
        if (domain == 'com.apple.iTunes' &&
            name == 'iTunNORM' &&
            text != null) {
          iTunNorm(text);
        } else if (text != null &&
            name != null &&
            (domain == 'com.apple.iTunes' ||
                domain == 'org.hydrogenaudio.replaygain')) {
          replayGain(name, text);
        }
      } else if (box.type == 'ludt' && track) {
        for (final item in boxes(box.body, box.end)) {
          if (item.type == 'tlou') {
            trackLoudness ??= _loudnessInfo(item.body, item.end);
          }
        }
      }
    }
  }

  double? _loudnessInfo(int start, int end) {
    if (end - start < 11 || end - start > 65536) return null;
    final data = bytes(start, end - start);
    final version = data[0];
    if (version > 1) return null;
    int at = 4;
    final count = version == 1 ? data[at++] & 63 : 1;
    double? result;
    for (int entry = 0; entry < count; entry++) {
      if (version == 1) at++;
      at += 2; // downmix/DRC identifiers
      if (at + 4 >= data.length) return null;
      final packedPeaks = data[at] << 16 | data[at + 1] << 8 | data[at + 2];
      final truePeak = packedPeaks >> 12;
      final samplePeak = packedPeaks & 4095;
      final peaks = [
        truePeak,
        samplePeak,
      ].where((value) => value != 0).map((value) => 20 - value / 32);
      final peakDb = peaks.isEmpty ? null : peaks.reduce(math.max);
      at += 4; // packed peaks and reserved byte
      if (at >= data.length) return null;
      final measurements = data[at++];
      for (int i = 0; i < measurements; i++) {
        if (at + 3 > data.length) return null;
        final method = data[at++];
        final value = data[at++];
        final reliability = data[at++] & 15;
        if (method == 1 && reliability == 3) {
          result = value / 4 - 57.75;
          trackPeakDb = peakDb;
        }
      }
    }
    return result;
  }

  int syncSafe(Uint8List data, int at) =>
      (data[at] & 127) << 21 |
      (data[at + 1] & 127) << 14 |
      (data[at + 2] & 127) << 7 |
      data[at + 3] & 127;

  void id3([int start = 0, int? limit]) {
    final maxEnd = limit ?? length;
    if (start + 10 > maxEnd) return;
    final head = bytes(start, 10);
    if (String.fromCharCodes(head.take(3)) != 'ID3') return;
    final version = head[3];
    if (version < 3 || version > 4 || (head[5] & 0xC0) != 0) return;
    final end = start + 10 + syncSafe(head, 6);
    if (end > maxEnd) return;
    for (int at = start + 10; at + 10 <= end;) {
      if (++visited > 10000) return;
      final header = bytes(at, 10);
      final id = four(header, 0);
      if (header[0] == 0) return;
      final size = version == 4
          ? syncSafe(header, 4)
          : ByteData.sublistView(header).getUint32(4);
      if (size < 1 || at + 10 + size > end) return;
      // Ignore frames with compression, encryption, grouping or unsync flags.
      if (size <= 65536 &&
          header[9] == 0 &&
          ['----', 'COMM', 'TXXX'].contains(id)) {
        final payload = bytes(at + 10, size);
        final skip = id == 'COMM' ? 4 : 1;
        if (payload.length > skip) {
          final text = _decode(
            payload[0],
            Uint8List.sublistView(payload, skip),
          );
          final parts = text.split('\u0000');
          if (id == '----' &&
              parts.length >= 3 &&
              parts[0] == 'com.apple.iTunes' &&
              parts[1] == 'iTunNORM') {
            iTunNorm(parts[2]);
          } else if (parts.length >= 2 && parts[0] == 'iTunNORM') {
            iTunNorm(parts[1]);
          } else if (id == 'TXXX' && parts.length >= 2) {
            replayGain(parts[0], parts[1]);
          }
        }
      }
      at += 10 + size;
    }
  }

  String _decode(int encoding, Uint8List data) {
    if (encoding == 0) return latin1.decode(data);
    if (encoding == 3) return utf8.decode(data, allowMalformed: true);
    if (encoding != 1 && encoding != 2) return '';
    final little =
        encoding == 1 && data.length >= 2 && data[0] == 255 && data[1] == 254;
    final bom =
        encoding == 1 &&
        data.length >= 2 &&
        (little || (data[0] == 254 && data[1] == 255));
    final view = ByteData.sublistView(data);
    return String.fromCharCodes([
      for (int at = bom ? 2 : 0; at + 1 < data.length; at += 2)
        view.getUint16(at, little ? Endian.little : Endian.big),
    ]);
  }
}
