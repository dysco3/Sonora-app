import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'encrypted_backup.dart';

class BackupFiles {
  const BackupFiles();

  Future<Uri?> save(Uint8List bytes) {
    final now = DateTime.now();
    String two(int value) => '$value'.padLeft(2, '0');
    final stamp =
        '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}-${two(now.minute)}-${two(now.second)}';
    return FilePicker.saveFile(
      fileName: 'Sonora-$stamp.sonorabackup',
      bytes: bytes,
      dialogTitle: '백업 저장',
    );
  }

  Future<Uint8List?> open() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Sonora 백업 파일 선택',
      type: FileType.any,
    );
    if (files.isEmpty) return null;
    if (files.length != 1) {
      throw const BackupException('백업 파일을 하나만 선택해 주세요.');
    }
    final file = files.single;
    final size = await file.length();
    if (size != null && size > maxBackupBytes) {
      throw const BackupException('백업 파일의 최대 크기 32MB를 초과했습니다.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.readAsByteStream()) {
      if (bytes.length + chunk.length > maxBackupBytes) {
        throw const BackupException('백업 파일의 최대 크기 32MB를 초과했습니다.');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }
}
