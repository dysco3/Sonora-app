import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'source_reader.dart';
import 'descriptor_file.dart';

/// Android picks documents with a persistent read grant, without copying audio.
Future<List<PlatformFile>> chooseAndroidFiles() async {
  final result = await documentChannel.invokeListMethod<dynamic>(
    'pickDocuments',
  );
  return (result ?? [])
      .map(
        (entry) => AndroidDocumentFile.fromMap(
          Map<Object?, Object?>.from(entry as Map),
        ),
      )
      .toList();
}

Future<List<PlatformFile>> chooseAndroidFolder() async {
  if (!Platform.isAndroid) {
    throw UnsupportedError('폴더 불러오기는 Android에서만 사용할 수 있습니다.');
  }
  final selection = await documentChannel.invokeMapMethod<Object?, Object?>(
    'pickFolder',
  );
  if (selection == null) return [];
  final count = (selection['count'] as num).toInt();
  if (count == 0) throw const FileSystemException('선택한 폴더에 지원되는 음악 파일이 없습니다.');
  final files = <PlatformFile>[];
  for (var offset = 0; offset < count; offset += 100) {
    final page = await documentChannel.invokeListMethod<dynamic>(
      'listFolderPage',
      {'offset': offset, 'limit': 100},
    );
    if (page == null || page.isEmpty) {
      throw const FileSystemException('폴더의 파일 목록을 끝까지 읽지 못했습니다.');
    }
    files.addAll(
      page.map(
        (entry) => AndroidDocumentFile.fromMap(
          Map<Object?, Object?>.from(entry as Map),
        ),
      ),
    );
  }
  if (files.length != count) {
    throw const FileSystemException('폴더의 파일 목록이 변경됐습니다. 다시 선택해 주세요.');
  }
  return files;
}

final class AndroidDocumentFile extends PlatformFile {
  AndroidDocumentFile({
    required this.name,
    required this.uri,
    required this.documentKey,
    this.size,
  });
  factory AndroidDocumentFile.fromMap(Map<Object?, Object?> data) =>
      AndroidDocumentFile(
        name: data['name'] as String,
        uri: Uri.parse(data['uri'] as String),
        documentKey: data['documentKey'] as String,
        size: (data['size'] as num?)?.toInt(),
      );
  @override
  final String name;
  @override
  final Uri uri;
  // Provider authority + document ID is the same for individual/tree selection.
  final String documentKey;
  final int? size;
  @override
  Never get xFile => throw UnsupportedError('원본 문서 URI를 사용하세요.');
  @override
  int? lengthSync() => size;
  @override
  Future<int?> length() async => size;
  @override
  Future<Uint8List> readAsBytes() => withReadableAudio(
    uri.toString(),
    (path) => readableAudioFile(path).readAsBytes(),
  );
  @override
  Stream<Uint8List> readAsByteStream() async* {
    // Compatibility with PlatformFile. Library registers this URI directly.
    yield await readAsBytes();
  }
}
