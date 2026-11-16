import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../model/track.dart';
import 'app_settings.dart';

const maxBackupBytes = 32 * 1024 * 1024;
const _maxPlainBytes = 64 * 1024 * 1024;
const _headerLength = 38;
const _magic = [83, 79, 78, 79, 82, 65, 66, 75]; // SONORABK

// Stable application key ID 1: keep this material to restore prior backups.
// This is application-managed encryption, not a user-held secret.
const _backupMasterKey = <int>[
  0xff,
  0xfc,
  0xf6,
  0x76,
  0x44,
  0x3e,
  0x7b,
  0x59,
  0xcb,
  0x3e,
  0x5b,
  0x12,
  0x60,
  0x34,
  0x95,
  0x43,
  0x59,
  0x13,
  0x39,
  0xb8,
  0xf6,
  0x1d,
  0x4c,
  0x7c,
  0x30,
  0x31,
  0x7f,
  0xfc,
  0xd7,
  0xc8,
  0xe0,
  0x54,
];

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class BackupData {
  BackupData._(this.createdAt, this.playlists, this.settings);
  final DateTime createdAt;
  final List<Playlist> playlists;
  final Map<String, dynamic> settings;
  int get playlistCount => playlists.length;

  factory BackupData.fromJson(Map<String, dynamic> data) {
    try {
      if (data['schema'] != 1 ||
          data['scope'] != 'playlists-settings' ||
          data.containsKey('library')) {
        throw const FormatException();
      }
      final date = DateTime.parse(data['createdAt'] as String);
      final settings = Map<String, dynamic>.from(data['settings'] as Map);
      final lists = data['playlists'] as List;
      if (lists.length > 10000) {
        throw const FormatException();
      }
      final playlists = <Playlist>[];
      final playlistIds = <String>{};
      var references = 0;
      for (final row in lists) {
        final list = Playlist.fromJson(Map<String, dynamic>.from(row as Map));
        references += list.tracks.length;
        if (list.id.isEmpty ||
            !playlistIds.add(list.id) ||
            list.name.trim().isEmpty ||
            references > 500000 ||
            list.tracks.any((id) => id.isEmpty || id.length > 1024)) {
          throw const FormatException();
        }
        playlists.add(list);
      }
      AppSettings.validateBackupValues(settings);
      return BackupData._(date, playlists, settings);
    } catch (_) {
      throw const BackupException('지원하지 않거나 손상된 Sonora 백업 파일입니다.');
    }
  }

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'scope': 'playlists-settings',
    'createdAt': createdAt.toUtc().toIso8601String(),
    'playlists': playlists.map((p) => p.toJson()).toList(),
    'settings': settings,
  };
}

Future<Uint8List> encryptBackup(BackupData data) =>
    compute(_encrypt, data.toJson());

Future<BackupData> decryptBackup(Uint8List bytes) => compute(_decrypt, bytes);

Future<SecretKey> _key(List<int> salt) async {
  final master = SecretKey(List<int>.of(_backupMasterKey));
  try {
    return await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: master,
      nonce: salt,
      info: utf8.encode('Sonora playlists/settings backup v2'),
    );
  } finally {
    master.destroy();
  }
}

Future<Uint8List> _encrypt(Map<String, dynamic> data) async {
  BackupData.fromJson(data);
  final plain = utf8.encode(jsonEncode(data));
  if (plain.length > _maxPlainBytes) {
    throw const BackupException('백업 데이터가 최대 크기를 초과했습니다.');
  }
  final random = Random.secure();
  final header = Uint8List(_headerLength)
    ..setRange(0, 8, _magic)
    ..[8] = 2
    ..[9] = 1;
  for (var i = 10; i < header.length; i++) {
    header[i] = random.nextInt(256);
  }
  final key = await _key(header.sublist(10, 26));
  try {
    final box = await AesGcm.with256bits().encrypt(
      gzip.encode(plain),
      secretKey: key,
      nonce: header.sublist(26, 38),
      aad: header,
    );
    final result = Uint8List.fromList([
      ...header,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
    if (result.length > maxBackupBytes) {
      throw const BackupException('백업 파일이 최대 크기 32MB를 초과했습니다.');
    }
    return result;
  } finally {
    key.destroy();
  }
}

Future<BackupData> _decrypt(Uint8List bytes) async {
  if (bytes.length < _headerLength + 16 || bytes.length > maxBackupBytes) {
    throw const BackupException('백업 파일의 크기가 올바르지 않습니다.');
  }
  final header = Uint8List.sublistView(bytes, 0, _headerLength);
  if (!listEquals(header.sublist(0, 8), _magic) ||
      header[8] != 2 ||
      header[9] != 1) {
    throw const BackupException('지원하지 않는 Sonora 백업 형식입니다.');
  }
  final key = await _key(header.sublist(10, 26));
  late final List<int> compressed;
  try {
    compressed = await AesGcm.with256bits().decrypt(
      SecretBox(
        Uint8List.sublistView(bytes, _headerLength, bytes.length - 16),
        nonce: header.sublist(26, 38),
        mac: Mac(bytes.sublist(bytes.length - 16)),
      ),
      secretKey: key,
      aad: header,
    );
  } on SecretBoxAuthenticationError {
    throw const BackupException('백업 파일이 손상되었거나 변조되었습니다.');
  } finally {
    key.destroy();
  }
  try {
    final sink = _LimitedBytes();
    final decoder = gzip.decoder.startChunkedConversion(sink);
    decoder.add(compressed);
    decoder.close();
    return BackupData.fromJson(
      Map<String, dynamic>.from(
        jsonDecode(utf8.decode(sink.bytes.takeBytes())) as Map,
      ),
    );
  } on BackupException {
    rethrow;
  } catch (_) {
    throw const BackupException('손상된 Sonora 백업 파일입니다.');
  }
}

class _LimitedBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > _maxPlainBytes) {
      throw const BackupException('백업 데이터의 최대 크기를 초과했습니다.');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
