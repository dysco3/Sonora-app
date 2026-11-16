import 'dart:io';

import 'package:flutter/foundation.dart';

import 'descriptor_file.dart';

import 'package:flutter/services.dart';

const documentChannel = MethodChannel('dev.sonora.folder_import');

bool isDocumentSource(String source) => source.startsWith('content://');

/// Keep the granted URI in the library. Android checks the selected local
/// source and existing audio permission; other providers retain their URI.
Future<Map<String, String>> resolvePlaybackPaths(List<String> sources) async {
  final documents = sources.where(isDocumentSource).toSet().toList();
  if (documents.isEmpty) return const {};
  try {
    final paths = await documentChannel.invokeMapMethod<String, String>(
      'resolvePlaybackPaths',
      {'sources': documents},
    );
    return paths ?? const {};
  } catch (_) {
    // A provider or older native host may offer URI access only.
    return const {};
  }
}

/// A descriptor is owned by Android until the callback completes. Nothing is
/// copied, and the descriptor path is never persisted in the library.
Future<T> withReadableAudio<T>(
  String source,
  Future<T> Function(String path) read,
) async {
  if (!isDocumentSource(source)) return read(source);
  final opened = await documentChannel.invokeMapMethod<String, dynamic>(
    'openDocument',
    {'uri': source},
  );
  final fd = opened?['fd'] as int?;
  if (fd == null || fd < 0) throw StateError('원본 음악 파일을 열지 못했습니다.');
  try {
    return await read(opened!['path'] as String);
  } finally {
    await documentChannel.invokeMethod<void>('closeDocument', {'fd': fd});
  }
}

Future<void> replaceDocumentAudio(
  String uri,
  String path, {
  String? expectedSha256,
}) async {
  await documentChannel.invokeMethod<void>('replaceDocument', <String, String>{
    'uri': uri,
    'path': path,
    'expectedSha256': ?expectedSha256,
  });
}

/// Stream from an already granted descriptor; never reopen a scoped proc path.
Future<void> copyReadableAudio(String source, String target) =>
    compute(_copyReadableAudio, [source, target]);

void _copyReadableAudio(List<String> paths) {
  final input = readableAudioFile(paths[0]).openSync();
  RandomAccessFile? output;
  try {
    output = File(paths[1]).openSync(mode: FileMode.write);
    while (true) {
      final bytes = input.readSync(256 * 1024);
      if (bytes.isEmpty) break;
      output.writeFromSync(bytes);
    }
    output.flushSync();
  } finally {
    input.closeSync();
    output?.closeSync();
  }
}
