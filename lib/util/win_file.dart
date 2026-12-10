// Windows file handle opened with FILE_SHARE_READ | FILE_SHARE_WRITE |
// FILE_SHARE_DELETE.
//
// Why this exists: dart:io opens without FILE_SHARE_DELETE, so on Windows a
// file opened by madedit2 could not be renamed or replaced by any other
// process (editors, patch tools, git, installers all got ERROR_SHARING_
// VIOLATION) — even though madedit2 only reads it. With share-delete an
// external atomic replace (tmp + rename) succeeds while the file stays open
// here; the open handle keeps pointing at the old content until it is
// closed, which is exactly what large_file.dart's suspend()/reload want.
//
// RandomAccessFile-compatible surface (length / setPosition / read /
// position / close + sync variants). The async methods hop to a short-lived
// isolate (like dart:io's own thread pool) so a cold-disk 1 MB chunk read
// never blocks the UI isolate; Win32 handles are process-wide, so passing
// one across isolates as an int is valid.
//
// Windows only. Other platforms keep dart:io (POSIX rename never cared about
// open handles).

import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

// Win32 constants.
const int _genericRead = 0x80000000;
const int _shareRead = 0x1;
const int _shareWrite = 0x2;
const int _shareDelete = 0x4;
const int _openExisting = 3;
const int _fileFlagSequentialScan = 0x08000000;
const int _invalidHandle = -1;
const int _fileBegin = 0;
const int _fileCurrent = 1;

// Looked up lazily on first use (cheap, and keeps library load side-effect
// free on non-Windows where these exports don't matter anyway).
int _createFileW(String path) {
  final fn = _kernel32.lookupFunction<
      IntPtr Function(
          Pointer<Utf16>,
          Uint32,
          Uint32,
          Pointer<Void>,
          Uint32,
          Uint32,
          IntPtr),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>(
      'CreateFileW');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final native = path.toNativeUtf16();
  try {
    final h = fn(
      native,
      _genericRead,
      _shareRead | _shareWrite | _shareDelete,
      nullptr,
      _openExisting,
      _fileFlagSequentialScan,
      _invalidHandle, // hTemplateFile
    );
    if (h == _invalidHandle) {
      throw _winError('CreateFileW', path, lastError());
    }
    return h;
  } finally {
    calloc.free(native);
  }
}

int _getFileSize(int h) {
  final fn = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Pointer<Int64>),
      int Function(int, Pointer<Int64>)>('GetFileSizeEx');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final size = calloc<Int64>();
  try {
    if (fn(h, size) == 0) throw _winError('GetFileSizeEx', null, lastError());
    return size.value;
  } finally {
    calloc.free(size);
  }
}

void _setPosition(int h, int pos) {
  final fn = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Int64, Pointer<Int64>, Uint32),
      int Function(int, int, Pointer<Int64>, int)>('SetFilePointerEx');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  if (fn(h, pos, nullptr, _fileBegin) == 0) {
    throw _winError('SetFilePointerEx', null, lastError());
  }
}

int _getPosition(int h) {
  final fn = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Int64, Pointer<Int64>, Uint32),
      int Function(int, int, Pointer<Int64>, int)>('SetFilePointerEx');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final out = calloc<Int64>();
  try {
    if (fn(h, 0, out, _fileCurrent) == 0) {
      throw _winError('SetFilePointerEx', null, lastError());
    }
    return out.value;
  } finally {
    calloc.free(out);
  }
}

Uint8List _readBlock(int h, int count) {
  if (count <= 0) return Uint8List(0);
  final fn = _kernel32.lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>,
          Pointer<Void>),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>(
      'ReadFile');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  final buf = calloc<Uint8>(count);
  final got = calloc<Uint32>();
  try {
    if (fn(h, buf, count, got, nullptr) == 0) {
      // A read that hits EOF returns success with 0 bytes; a hard failure
      // returns 0. Mirror RandomAccessFile.read: short reads end at EOF.
      throw _winError('ReadFile', null, lastError());
    }
    // Copy out (like dart:io does); the FFI buffer is freed here.
    return Uint8List.fromList(buf.asTypedList(got.value));
  } finally {
    calloc.free(got);
    calloc.free(buf);
  }
}

void _closeHandle(int h) {
  final fn = _kernel32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'CloseHandle');
  final lastError = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');
  if (fn(h) == 0) throw _winError('CloseHandle', null, lastError());
}

FileSystemException _winError(String what, String? path, int code) =>
    FileSystemException('$what failed', path, OSError('', code));

/// A read-only random-access file handle with FILE_SHARE_DELETE. Methods
/// match [RandomAccessFile]'s so [WinFile] can stand in for it.
class WinFile {
  final int _h;
  bool _closed = false;

  WinFile._(this._h);

  /// Synchronous open (CreateFileW is fast; callers keep it off hot paths
  /// anyway). Throws [FileSystemException] with the Win32 code on failure.
  factory WinFile.openSync(String path) => WinFile._(_createFileW(path));

  static Future<WinFile> open(String path) =>
      Isolate.run(() => WinFile._(_createFileW(path)));

  // Async variants capture the handle into a local: a closure that touches
  // `this` is not sendable to another isolate.

  int lengthSync() => _getFileSize(_h);
  Future<int> length() {
    final h = _h;
    return Isolate.run(() => _getFileSize(h));
  }

  void setPositionSync(int pos) => _setPosition(_h, pos);
  Future<void> setPosition(int pos) {
    final h = _h;
    return Isolate.run(() => _setPosition(h, pos));
  }

  int positionSync() => _getPosition(_h);
  Future<int> position() {
    final h = _h;
    return Isolate.run(() => _getPosition(h));
  }

  Uint8List readSync(int count) => _readBlock(_h, count);
  Future<Uint8List> read(int count) {
    final h = _h;
    return Isolate.run(() => _readBlock(h, count));
  }

  void closeSync() {
    if (_closed) return; // RandomAccessFile.close() is not idempotent; ours is.
    _closed = true;
    _closeHandle(_h);
  }

  Future<void> close() {
    if (_closed) return Future.value();
    _closed = true;
    final h = _h;
    return Isolate.run(() => _closeHandle(h));
  }
}
