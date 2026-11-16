import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../model/release_date.dart';

/// Read text tags only. Skip audio/pictures and preserve date precision.
Map<String, String?> readAlbumTags(File source) {
  final values = <String, String?>{};
  final file = source.openSync();
  try {
    final reader = _TagReader(file, file.lengthSync());
    if (reader.length >= 12) {
      final head = reader.bytes(0, 12);
      if (reader.four(head, 4) == 'ftyp') {
        reader.mp4(0, reader.length, values);
      } else if (reader.four(head, 0) == 'fLaC') {
        reader.flac(values);
      } else if (reader.four(head, 0) == 'RIFF') {
        reader.riff(values);
      } else if (String.fromCharCodes(head.take(3)) == 'ID3') {
        reader.id3(values);
      }
    }
  } on FormatException {
    // A malformed tag must not prevent importing playable audio.
  } on RangeError {
    // Preserve successfully read text fields, if any.
  } finally {
    file.closeSync();
  }
  // Format-specific metadata supplies copyright for APE and other containers.
  // DateTime fields lose precision, so use only their year as a fallback.
  try {
    final raw = readAllMetadata(source, getImage: false);
    switch (raw) {
      case Mp3Metadata m:
        values['discNumber'] ??= m.partOfSet ?? m.discNumber?.toString();
        values['albumArtist'] ??= m.bandOrOrchestra;
        values['artist'] ??= m.leadPerformer;
        values['copyright'] ??= m.copyrightMessage;
        values['releaseDate'] ??= normalizeReleaseDate(
          '${m.year ?? m.originalReleaseYear ?? ''}',
        );
      case VorbisMetadata m:
        values['discNumber'] ??= m.discNumber?.toString();
        values['discTotal'] ??= m.discTotal?.toString();
        values['albumArtist'] ??= m.albumArtist.firstOrNull;
        values['artist'] ??= m.artist.firstOrNull;
        values['copyright'] ??= m.copyright.isEmpty
            ? null
            : m.copyright.join('\n');
        values['releaseDate'] ??= normalizeReleaseDate(
          '${m.date.firstOrNull?.year ?? ''}',
        );
      case ApeMetadata m:
        values['discNumber'] ??= m.discNumber?.toString();
        values['discTotal'] ??= m.discTotal?.toString();
        values['albumArtist'] ??= m.albumArtist;
        values['copyright'] ??= m.copyright;
        values['releaseDate'] ??= normalizeReleaseDate('${m.date?.year ?? ''}');
      case RiffMetadata m:
        values['copyright'] ??= m.copyright;
        values['releaseDate'] ??= normalizeReleaseDate('${m.year?.year ?? ''}');
      case Mp4Metadata m:
        values['discNumber'] ??= m.discNumber?.toString();
        values['discTotal'] ??= m.totalDiscs?.toString();
        values['releaseDate'] ??= normalizeReleaseDate('${m.year?.year ?? ''}');
    }
  } catch (_) {
    // Unsupported metadata remains absent; do not guess dates or rights.
  }
  final pair = values['discNumber']?.split('/');
  String? positive(String? value) {
    final n = int.tryParse(value?.trim() ?? '');
    return n != null && n > 0 && n <= 65535 ? '$n' : null;
  }

  final number = positive(pair?.first);
  final total =
      positive(values['discTotal']) ??
      positive(pair != null && pair.length == 2 ? pair.last : null);
  if (number != null || values.containsKey('discNumber')) {
    values['discNumber'] = number;
  }
  if (total != null || values.containsKey('discTotal')) {
    values['discTotal'] = total;
  }
  values.updateAll(
    (key, text) =>
        key == 'releaseDate' ? normalizeReleaseDate(text) : _clean(text),
  );
  return values;
}

String? _clean(String? text) {
  final value = text?.replaceAll('\u0000', '').trim();
  return value == null || value.isEmpty ? null : value;
}

class _TagReader {
  _TagReader(this.file, this.length);
  final RandomAccessFile file;
  final int length;
  int visited = 0;
  static const maxText = 65536;

  Uint8List bytes(int at, int size) {
    if (at < 0 || size < 0 || at + size > length || size > 8 * 1024 * 1024) {
      throw const FormatException('Invalid tag size');
    }
    file.setPositionSync(at);
    final value = file.readSync(size);
    if (value.length != size) throw const FormatException('Short read');
    return value;
  }

  String four(Uint8List data, int at) =>
      String.fromCharCodes(data.sublist(at, at + 4));
  void guard() {
    if (++visited > 10000) throw const FormatException('Too many tag records');
  }

  void mp4(
    int start,
    int end,
    Map<String, String?> values, [
    int depth = 0,
    bool ilst = false,
  ]) {
    if (depth > 12) throw const FormatException('Nested tags');
    for (var at = start; at + 8 <= end;) {
      guard();
      final head = bytes(at, 8);
      var size = ByteData.sublistView(head).getUint32(0), header = 8;
      final type = four(head, 4);
      if (size == 1) {
        size = ByteData.sublistView(bytes(at + 8, 8)).getUint64(0);
        header = 16;
      }
      if (size == 0) size = end - at;
      if (size < header || at + size > end) {
        throw const FormatException('Invalid box');
      }
      final body = at + header, limit = at + size;
      if (['moov', 'udta', 'meta', 'ilst'].contains(type)) {
        mp4(
          body + (type == 'meta' ? 4 : 0),
          limit,
          values,
          depth + 1,
          type == 'ilst',
        );
      } else if (ilst) {
        final field = {
          'disk': 'discNumber',
          'aART': 'albumArtist',
          '©ART': 'artist',
          '©day': 'releaseDate',
          'cprt': 'copyright',
          '©cpy': 'copyright',
        }[type];
        if (field != null) {
          for (var child = body; child + 16 <= limit;) {
            final data = bytes(child, 16);
            final n = ByteData.sublistView(data).getUint32(0);
            if (n < 16 || child + n > limit) break;
            final encoding = ByteData.sublistView(data).getUint32(8) & 0xffffff;
            if (field == 'discNumber' &&
                four(data, 4) == 'data' &&
                encoding == 0 &&
                n >= 22) {
              final pair = ByteData.sublistView(bytes(child + 16, 6));
              values['discNumber'] = '${pair.getUint16(2)}';
              values['discTotal'] = '${pair.getUint16(4)}';
            } else if (four(data, 4) == 'data' &&
                n - 16 <= maxText &&
                (encoding == 1 || encoding == 2)) {
              final text = bytes(child + 16, n - 16);
              values[field] = encoding == 2
                  ? utf16(text, Endian.big)
                  : utf8.decode(text, allowMalformed: true);
            }
            child += n;
          }
        }
      }
      at += size;
    }
  }

  void flac(Map<String, String?> values) {
    for (var at = 4; at + 4 <= length;) {
      guard();
      final header = bytes(at, 4);
      final size = header[1] << 16 | header[2] << 8 | header[3];
      if (at + 4 + size > length) {
        throw const FormatException('Invalid FLAC tag');
      }
      if ((header[0] & 127) == 4) {
        final data = bytes(at + 4, size), b = ByteData.sublistView(data);
        var p = 0;
        int number() {
          if (p + 4 > size) throw const FormatException('Invalid comments');
          final n = b.getUint32(p, Endian.little);
          p += 4;
          return n;
        }

        final vendor = number();
        p += vendor;
        final count = number();
        for (var i = 0; i < count; i++) {
          guard();
          final n = number();
          if (p + n > size) throw const FormatException('Invalid comment');
          if (n <= maxText) {
            final text = utf8.decode(
                  data.sublist(p, p + n),
                  allowMalformed: true,
                ),
                split = text.indexOf('=');
            if (split > 0) {
              final key = text.substring(0, split).toUpperCase();
              final field = {
                'ALBUMARTIST': 'albumArtist',
                'ALBUM_ARTIST': 'albumArtist',
                'ALBUM ARTIST': 'albumArtist',
                'ARTIST': 'artist',
                'DATE': 'releaseDate',
                'COPYRIGHT': 'copyright',
                'DISCNUMBER': 'discNumber',
                'DISCTOTAL': 'discTotal',
                'TOTALDISCS': 'discTotal',
              }[key];
              if (field != null) values[field] ??= text.substring(split + 1);
            }
          }
          p += n;
        }
      }
      at += 4 + size;
      if ((header[0] & 128) != 0) break;
    }
  }

  void riff(Map<String, String?> values) {
    for (var at = 12; at + 8 <= length;) {
      guard();
      final h = bytes(at, 8),
          size = ByteData.sublistView(h).getUint32(4, Endian.little);
      if (at + 8 + size > length) {
        throw const FormatException('Invalid RIFF chunk');
      }
      if (four(h, 0) == 'LIST' &&
          size >= 4 &&
          four(bytes(at + 8, 4), 0) == 'INFO') {
        final end = at + 8 + size;
        for (var p = at + 12; p + 8 <= end;) {
          guard();
          final data = bytes(p, 8),
              n = ByteData.sublistView(data).getUint32(4, Endian.little);
          if (p + 8 + n > end) break;
          final field = {
            'ICRD': 'releaseDate',
            'ICOP': 'copyright',
            'IART': 'artist',
          }[four(data, 0)];
          if (field != null && n <= maxText) {
            values[field] = utf8.decode(bytes(p + 8, n), allowMalformed: true);
          }
          p += 8 + n + (n & 1);
        }
      }
      at += 8 + size + (size & 1);
    }
  }

  int sync(Uint8List data, int p) =>
      (data[p] & 127) << 21 |
      (data[p + 1] & 127) << 14 |
      (data[p + 2] & 127) << 7 |
      data[p + 3] & 127;

  void id3(Map<String, String?> values) {
    final h = bytes(0, 10), version = h[3];
    if (version < 2 || version > 4) return;
    final n = sync(h, 6);
    if (n > 8 * 1024 * 1024) return;
    var data = bytes(10, n);
    if ((h[5] & 128) != 0) data = unSync(data);
    var at = 0;
    if ((h[5] & 64) != 0) {
      if (version == 2) return; // compressed ID3v2.2
      at = version == 4
          ? sync(data, 0)
          : ByteData.sublistView(data).getUint32(0) + 4;
    }
    final text = <String, String>{};
    final header = version == 2 ? 6 : 10;
    while (at + header <= data.length) {
      guard();
      final id = String.fromCharCodes(
        data.sublist(at, at + (version == 2 ? 3 : 4)),
      );
      if (data[at] == 0) break;
      final size = version == 2
          ? (data[at + 3] << 16 | data[at + 4] << 8 | data[at + 5])
          : version == 4
          ? sync(data, at + 4)
          : ByteData.sublistView(data).getUint32(at + 4);
      if (size <= 0 || at + header + size > data.length) break;
      final flag = version == 2 ? 0 : data[at + 9];
      final unsupported = version == 3 ? (flag & 224) != 0 : (flag & 77) != 0;
      if (!unsupported &&
          size <= maxText &&
          {
            'TPOS',
            'TPA',
            'TPE1',
            'TP1',
            'TPE2',
            'TP2',
            'TCOP',
            'TCR',
            'TDRL',
            'TDRC',
            'TYER',
            'TYE',
            'TDAT',
            'TDA',
          }.contains(id)) {
        var payload = Uint8List.sublistView(
          data,
          at + header,
          at + header + size,
        );
        if (version == 4 && (flag & 2) != 0 && (h[5] & 128) == 0) {
          payload = unSync(payload);
        }
        text[id] = decodeText(payload);
      }
      at += header + size;
    }
    values['discNumber'] = text['TPOS'] ?? text['TPA'];
    values['albumArtist'] = text['TPE2'] ?? text['TP2'];
    values['artist'] = text['TPE1'] ?? text['TP1'];
    values['copyright'] = text['TCOP'] ?? text['TCR'];
    values['releaseDate'] =
        text['TDRL'] ?? text['TDRC'] ?? text['TYER'] ?? text['TYE'];
    final date = text['TDAT'] ?? text['TDA'],
        year = text['TYER'] ?? text['TYE'];
    if (text['TDRL'] == null &&
        text['TDRC'] == null &&
        date != null &&
        year != null &&
        RegExp(r'^\d{4}$').hasMatch(date)) {
      values['releaseDate'] =
          '$year-${date.substring(2)}-${date.substring(0, 2)}';
    }
  }

  Uint8List unSync(Uint8List data) => Uint8List.fromList([
    for (var i = 0; i < data.length; i++)
      if (!(i > 0 && data[i] == 0 && data[i - 1] == 255)) data[i],
  ]);
  String decodeText(Uint8List data) {
    if (data.isEmpty) return '';
    final text = Uint8List.sublistView(data, 1);
    if (data[0] == 0) return latin1.decode(text);
    if (data[0] == 3) return utf8.decode(text, allowMalformed: true);
    if (data[0] == 2) return utf16(text, Endian.big);
    if (data[0] == 1 && text.length >= 2) {
      final little = text[0] == 255 && text[1] == 254;
      final bom = little || (text[0] == 254 && text[1] == 255);
      return utf16(
        Uint8List.sublistView(text, bom ? 2 : 0),
        little ? Endian.little : Endian.big,
      );
    }
    return '';
  }

  String utf16(Uint8List data, Endian endian) {
    final b = ByteData.sublistView(data);
    return String.fromCharCodes([
      for (var p = 0; p + 1 < data.length; p += 2) b.getUint16(p, endian),
    ]);
  }
}
