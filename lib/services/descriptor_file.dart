import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Reopening /proc/self/fd can be denied by Android scoped storage even when
/// the descriptor is valid. Duplicate the granted handle and read it with pread.
File readableAudioFile(String path) =>
    Platform.isAndroid && path.startsWith('/proc/self/fd/')
    ? _DescriptorFile(path, int.parse(path.split('/').last))
    : File(path);

class _DescriptorFile implements File {
  _DescriptorFile(this.path, this.fd);
  @override
  final String path;
  final int fd;
  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) {
    if (mode != FileMode.read) throw UnsupportedError('원본 파일은 읽기 전용입니다.');
    return _DescriptorReader(path, fd);
  }

  @override
  int lengthSync() {
    final reader = openSync();
    try {
      return reader.lengthSync();
    } finally {
      reader.closeSync();
    }
  }

  @override
  Future<int> length() async => lengthSync();
  @override
  bool existsSync() {
    try {
      lengthSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<Uint8List> readAsBytes() async {
    final reader = openSync();
    try {
      return reader.readSync(reader.lengthSync());
    } finally {
      reader.closeSync();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('읽기 전용 음악 분석: ${invocation.memberName}');
}

class _DescriptorReader implements RandomAccessFile {
  _DescriptorReader(this.path, int grantedFd) : fd = _dup(grantedFd) {
    if (fd < 0) throw FileSystemException('원본 읽기 핸들을 열지 못했습니다.', path);
  }
  static final _lib = DynamicLibrary.open('libc.so');
  static final _dup = _lib
      .lookupFunction<Int32 Function(Int32), int Function(int)>('dup');
  static final _close = _lib
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _seek = _lib
      .lookupFunction<
        Int64 Function(Int32, Int64, Int32),
        int Function(int, int, int)
      >('lseek64');
  static final _pread = _lib
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr, Int64),
        int Function(int, Pointer<Uint8>, int, int)
      >('pread64');
  @override
  final String path;
  final int fd;
  int _position = 0;
  bool _closed = false;
  void _checkOpen() {
    if (_closed) throw FileSystemException('닫힌 원본 읽기 핸들입니다.', path);
  }

  @override
  int lengthSync() {
    _checkOpen();
    final length = _seek(fd, 0, 2);
    if (length < 0) throw FileSystemException('원본 파일 탐색에 실패했습니다.', path);
    return length;
  }

  @override
  int positionSync() {
    _checkOpen();
    return _position;
  }

  @override
  void setPositionSync(int position) {
    _checkOpen();
    if (position < 0) throw RangeError.value(position);
    _position = position;
  }

  @override
  Uint8List readSync(int bytes) {
    _checkOpen();
    if (bytes < 0) throw RangeError.value(bytes);
    if (bytes == 0) return Uint8List(0);
    final buffer = calloc<Uint8>(bytes);
    try {
      var total = 0;
      while (total < bytes) {
        final count = _pread(
          fd,
          buffer + total,
          bytes - total,
          _position + total,
        );
        if (count < 0) throw FileSystemException('원본 파일 읽기에 실패했습니다.', path);
        if (count == 0) break;
        total += count;
      }
      _position += total;
      return Uint8List.fromList(buffer.asTypedList(total));
    } finally {
      calloc.free(buffer);
    }
  }

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) {
    final limit = end ?? buffer.length;
    RangeError.checkValidRange(start, limit, buffer.length);
    final data = readSync(limit - start);
    buffer.setRange(start, start + data.length, data);
    return data.length;
  }

  @override
  int readByteSync() {
    final bytes = readSync(1);
    return bytes.isEmpty ? -1 : bytes.first;
  }

  @override
  void closeSync() {
    if (!_closed) {
      _closed = true;
      _close(fd);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('읽기 전용 음악 분석: ${invocation.memberName}');
}
