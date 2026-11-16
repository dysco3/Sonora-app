import 'dart:io';
import 'dart:typed_data';

import '../model/track.dart';

const _dolbyMainChannels = [2, 1, 2, 3, 3, 4, 4, 5];
// acmod + lfeon describe the core channel bed, not an Atmos renderer layout.
String _dolbyLayout(int mode, int lfe) => '${_dolbyMainChannels[mode]}.$lfe';

/// Bounded, structural parsing. No filename or tag-based Atmos guesses.
AudioInfo probeAudio(File file) {
  final f = file.openSync();
  try {
    final length = f.lengthSync();
    Uint8List read(int offset, int count) {
      if (offset < 0 || count < 0 || offset + count > length) {
        throw const FormatException('Truncated audio');
      }
      f.setPositionSync(offset);
      return f.readSync(count);
    }

    final head = read(0, length < 64 ? length : 64);
    String four(Uint8List b, int n) =>
        String.fromCharCodes(b.sublist(n, n + 4));
    if (head.length >= 42 && four(head, 0) == 'fLaC' && (head[4] & 127) == 0) {
      final b = ByteData.sublistView(head);
      final high = b.getUint32(18), low = b.getUint32(22);
      return AudioInfo(
        codec: 'FLAC',
        sampleRate: high >> 12,
        channels: ((high >> 9) & 7) + 1,
        bits: ((high >> 4) & 31) + 1,
        evidence: 'FLAC STREAMINFO (${((high & 15) << 32) | low} samples)',
      );
    }
    if (head.length >= 12 &&
        four(head, 0) == 'RIFF' &&
        four(head, 8) == 'WAVE') {
      var at = 12;
      while (at + 8 <= length) {
        final h = read(at, 8);
        final size = ByteData.sublistView(h).getUint32(4, Endian.little);
        if (four(h, 0) == 'fmt ' && size >= 16) {
          final d = ByteData.sublistView(read(at + 8, size > 40 ? 40 : size));
          var code = d.getUint16(0, Endian.little);
          if (code == 0xfffe && d.lengthInBytes >= 40) {
            code = d.getUint16(24, Endian.little);
          }
          return AudioInfo(
            codec: code == 1 || code == 3 ? 'PCM' : 'WAV compressed',
            sampleRate: d.getUint32(4, Endian.little),
            channels: d.getUint16(2, Endian.little),
            bits: code == 1 || code == 3
                ? d.getUint16(14, Endian.little)
                : null,
            evidence: 'RIFF fmt, format $code',
          );
        }
        at += 8 + size + (size & 1);
      }
    }
    if (head.length >= 8 && four(head, 4) == 'ftyp') {
      AudioInfo? found;
      void boxes(int start, int end, int depth) {
        if (depth > 10) return;
        var at = start;
        while (at + 8 <= end) {
          final h = read(at, 8);
          var size = ByteData.sublistView(h).getUint32(0);
          var header = 8;
          final type = four(h, 4);
          if (size == 1) {
            size = ByteData.sublistView(read(at + 8, 8)).getUint64(0);
            header = 16;
          }
          if (size == 0) size = end - at;
          if (size < header || at + size > end) return;
          final body = at + header, limit = at + size;
          if (['moov', 'trak', 'mdia', 'minf', 'stbl'].contains(type)) {
            boxes(body, limit, depth + 1);
          }
          if (type == 'stsd') boxes(body + 8, limit, depth + 1);
          if (['alac', 'mp4a', 'ac-3', 'ec-3', 'fLaC'].contains(type) &&
              size >= header + 28) {
            final d = ByteData.sublistView(read(body, 28));
            final codec = {
              'alac': 'ALAC',
              'mp4a': 'AAC',
              'ac-3': 'AC-3',
              'ec-3': 'E-AC-3',
              'fLaC': 'FLAC',
            }[type]!;
            var bits = codec == 'ALAC' ? d.getUint16(18) : null;
            var rate = d.getUint32(24) >> 16;
            var channels = d.getUint16(16);
            var atmos = false;
            String? channelLayout;
            final version = d.getUint16(8);
            var child =
                body +
                28 +
                (version == 1
                    ? 16
                    : version == 2
                    ? 36
                    : 0);
            while (child + 8 <= limit) {
              final c = read(child, 8);
              final n = ByteData.sublistView(c).getUint32(0);
              if (n < 8 || child + n > limit) break;
              final name = four(c, 4);
              if (name == 'alac' && n >= 36) {
                final a = ByteData.sublistView(read(child + 12, 24));
                bits = a.getUint8(5);
                channels = a.getUint8(9);
                rate = a.getUint32(20);
              }
              if (name == 'dec3' && n <= 1024) {
                final config = read(child + 8, n - 8);
                atmos = dec3HasAtmos(config);
                if (config.length >= 5) {
                  final fscod = config[2] >> 6;
                  if (fscod < 3) rate = [48000, 44100, 32000][fscod];
                  final dependent = (config[4] >> 1) & 15;
                  if (dependent == 0 && (config[1] & 7) == 0) {
                    final mode = (config[3] >> 1) & 7;
                    final lfe = config[3] & 1;
                    channels = _dolbyMainChannels[mode] + lfe;
                    channelLayout = _dolbyLayout(mode, lfe);
                  } else {
                    channels = 0;
                    channelLayout = null;
                  }
                }
              }
              if (name == 'dac3' && n >= 11) {
                final config = read(child + 8, 3);
                final fscod = config[0] >> 6;
                if (fscod < 3) rate = [48000, 44100, 32000][fscod];
                final mode = (config[1] >> 3) & 7;
                final lfe = (config[1] >> 2) & 1;
                channels = _dolbyMainChannels[mode] + lfe;
                channelLayout = _dolbyLayout(mode, lfe);
              }
              if (name == 'esds' && n <= 65536 && n >= 12) {
                final config = aacConfig(read(child + 12, n - 12));
                if (config != null) {
                  rate = config.$1;
                  channels = config.$2;
                }
              }
              child += n;
            }
            found ??= AudioInfo(
              codec: codec,
              sampleRate: rate > 0 ? rate : null,
              bits: bits,
              channels: channels > 0 ? channels : null,
              channelLayout: channelLayout,
              atmos: atmos,
              evidence: atmos
                  ? 'MP4 ec-3 / dec3 JOC extension'
                  : 'MP4 $type sample entry',
            );
          }
          at += size;
        }
      }

      boxes(0, length, 0);
      return found ??
          const AudioInfo(evidence: 'MP4: 지원되는 오디오 sample entry 없음');
    }
    if (head.length >= 7 && head[0] == 0x0b && head[1] == 0x77) {
      final bsid = head[5] >> 3;
      if (bsid > 10 && bsid <= 16) {
        final fscod = head[4] >> 6;
        final code = fscod == 3 ? (head[4] >> 4) & 3 : fscod;
        final rate = code < 3
            ? (fscod == 3 ? [24000, 22050, 16000] : [48000, 44100, 32000])[code]
            : null;
        final mode = (head[4] >> 1) & 7;
        return AudioInfo(
          codec: 'E-AC-3',
          sampleRate: rate,
          channels: _dolbyMainChannels[mode] + (head[4] & 1),
          channelLayout: (head[2] >> 6) == 0
              ? _dolbyLayout(mode, head[4] & 1)
              : null,
          evidence: 'E-AC-3 syncframe; raw JOC 검사 미지원',
        );
      }
      if (bsid <= 10) {
        final mode = head[6] >> 5;
        var lfeBit = 51;
        if ((mode & 1) != 0 && mode != 1) lfeBit += 2;
        if ((mode & 4) != 0) lfeBit += 2;
        if (mode == 2) lfeBit += 2;
        final count = head.length * 8 > lfeBit
            ? [2, 1, 2, 3, 3, 4, 4, 5][mode] +
                  ((head[lfeBit >> 3] >> (7 - (lfeBit & 7))) & 1)
            : null;
        return AudioInfo(
          codec: 'AC-3',
          sampleRate: (head[4] >> 6) < 3
              ? [48000, 44100, 32000][head[4] >> 6] ~/
                    (bsid > 8 ? 1 << (bsid - 8) : 1)
              : null,
          channels: count,
          channelLayout: count == null
              ? null
              : _dolbyLayout(mode, count - _dolbyMainChannels[mode]),
          evidence: 'AC-3 syncframe',
        );
      }
    }
    if (head.length >= 7 && head[0] == 255 && (head[1] & 0xf6) == 0xf0) {
      final index = (head[2] >> 2) & 15;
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
      final c = ((head[2] & 1) << 2) | (head[3] >> 6);
      return AudioInfo(
        codec: 'AAC',
        sampleRate: index < rates.length ? rates[index] : null,
        channels: c > 0 && c < 7
            ? c
            : c == 7
            ? 8
            : null,
        evidence: 'AAC ADTS',
      );
    }
    // Skip ID3 before looking for an MPEG audio frame.
    var offset = 0;
    if (head.length >= 10 &&
        String.fromCharCodes(head.sublist(0, 3)) == 'ID3') {
      offset =
          10 +
          ((head[6] & 127) << 21) +
          ((head[7] & 127) << 14) +
          ((head[8] & 127) << 7) +
          (head[9] & 127);
      if ((head[5] & 16) != 0) offset += 10;
    }
    if (offset + 4 <= length) {
      final b = read(offset, 4);
      final version = (b[1] >> 3) & 3,
          layer = (b[1] >> 1) & 3,
          index = (b[2] >> 2) & 3;
      if (b[0] == 255 &&
          (b[1] & 224) == 224 &&
          version != 1 &&
          layer == 1 &&
          index < 3 &&
          (b[2] >> 4) > 0 &&
          (b[2] >> 4) < 15) {
        return AudioInfo(
          codec: 'MP3',
          sampleRate:
              [44100, 48000, 32000][index] ~/
              (version == 3
                  ? 1
                  : version == 2
                  ? 2
                  : 4),
          channels: (b[3] >> 6) == 3 ? 1 : 2,
          evidence: 'MPEG Layer III frame',
        );
      }
    }
    return const AudioInfo();
  } on FormatException {
    return const AudioInfo(evidence: '손상되거나 잘린 헤더');
  } on RangeError {
    return const AudioInfo(evidence: '불완전한 헤더');
  } finally {
    f.closeSync();
  }
}

/// ETSI TS 102 366 Annex F: ec3 extension type A signals JOC.
/// Missing extension means unknown Atmos status, not proof of absence.
bool dec3HasAtmos(Uint8List data) {
  var bit = 0;
  int take(int n) {
    if (bit + n > data.length * 8) throw const FormatException();
    var v = 0;
    for (var i = 0; i < n; i++, bit++) {
      v = (v << 1) | ((data[bit >> 3] >> (7 - (bit & 7))) & 1);
    }
    return v;
  }

  try {
    take(13);
    final streams = take(3) + 1;
    for (var i = 0; i < streams; i++) {
      take(2);
      take(5);
      take(1);
      take(1);
      take(3);
      take(3);
      take(1);
      take(3);
      final dep = take(4);
      take(dep > 0 ? 9 : 1);
    }
    if (data.length * 8 - bit < 16) return false;
    take(7);
    final flag = take(1);
    final complexity = take(8);
    return flag == 1 && complexity > 0;
  } on FormatException {
    return false;
  }
}

/// Walk MPEG-4 descriptors rather than scanning arbitrary bytes for a tag.
(int, int)? aacConfig(Uint8List bytes) {
  (int, int)? result;
  void walk(int start, int end, int depth) {
    if (depth > 4) return;
    var at = start;
    while (at + 2 <= end) {
      final tag = bytes[at++];
      var size = 0;
      var complete = false;
      for (var i = 0; i < 4 && at < end; i++) {
        final b = bytes[at++];
        size = (size << 7) | (b & 127);
        if ((b & 128) == 0) {
          complete = true;
          break;
        }
      }
      if (!complete || at + size > end) return;
      final limit = at + size;
      if (tag == 3 && size >= 3) {
        final flags = bytes[at + 2];
        var child = at + 3;
        if ((flags & 128) != 0) child += 2;
        if ((flags & 64) != 0 && child < limit) child += 1 + bytes[child];
        if ((flags & 32) != 0) child += 2;
        if (child <= limit) walk(child, limit, depth + 1);
      } else if (tag == 4 && size >= 13) {
        if ([0x40, 0x66, 0x67, 0x68].contains(bytes[at])) {
          walk(at + 13, limit, depth + 1);
        }
      } else if (tag == 5 && size >= 2) {
        final object = bytes[at] >> 3;
        final index = ((bytes[at] & 7) << 1) | (bytes[at + 1] >> 7);
        final channel = (bytes[at + 1] >> 3) & 15;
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
        // Explicit frequencies, PCE and SBR/PS require additional parsing.
        if ([1, 2, 3, 4].contains(object) &&
            index < rates.length &&
            channel > 0 &&
            channel <= 7) {
          result = (rates[index], channel == 7 ? 8 : channel);
        }
      }
      at = limit;
    }
  }

  walk(0, bytes.length, 0);
  return result;
}
