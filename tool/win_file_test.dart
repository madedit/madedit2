// ignore_for_file: avoid_print

// Headless tests for WinFile (Windows FILE_SHARE_DELETE handle):
//   dart run tool/win_file_test.dart
//
// The regression this pins down: dart:io opens without FILE_SHARE_DELETE,
// so a file held open by madedit2 blocked external rename/atomic-replace.
// A WinFile handle must NOT block it.

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/util/win_file.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual == expected) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label:\n  expected <$expected>\n  got      <$actual>');
  }
}

void expectTrue(bool cond, String label) =>
    expect(cond ? true : false, true, label);

Future<void> main() async {
  if (!Platform.isWindows) {
    print('skipped: Windows only');
    return;
  }
  final dir = Directory.systemTemp.createTempSync('winfile_test');
  try {
    final f = File('${dir.path}\\sample.txt');
    final text = List.generate(300, (i) => 'line $i\n').join();
    f.writeAsBytesSync(List.of(text.codeUnits));
    final size = f.lengthSync();

    // --- sync API: open/length/setPosition/read/position/close ----------
    final w = WinFile.openSync(f.path);
    expect(w.lengthSync(), size, 'length matches');
    w.setPositionSync(0);
    expect(String.fromCharCodes(w.readSync(4)), 'line', 'read at start');
    expect(w.positionSync(), 4, 'position after read');
    w.setPositionSync(size);
    expect(w.readSync(16).length, 0, 'read at EOF is empty');
    w.setPositionSync(size - 2);
    final tail = w.readSync(100);
    expect(tail.length, 2, 'short read at EOF');
    w.closeSync();
    w.closeSync(); // idempotent (dart:io would throw)
    print('ok   double closeSync is safe');

    // --- async API -------------------------------------------------------
    final a = await WinFile.open(f.path);
    expect(await a.length(), size, 'async length');
    await a.setPosition(0);
    expect(String.fromCharCodes(await a.read(4)), 'line', 'async read');
    expect(await a.position(), 4, 'async position');
    await a.close();
    await a.close(); // idempotent
    print('ok   double async close is safe');

    // --- THE regression: an open WinFile must not block rename ----------
    final held = WinFile.openSync(f.path);
    final renamed = '${f.path}.renamed';
    try {
      f.renameSync(renamed); // dart:io handle would throw errno 32 here
      expectTrue(true, 'rename succeeds while WinFile is open');
      // The old handle keeps serving the old content through the rename.
      held.setPositionSync(0);
      expect(String.fromCharCodes(held.readSync(4)), 'line', 'handle follows renamed file');
      File(renamed).deleteSync();
    } catch (e) {
      expectTrue(false, 'rename succeeds while WinFile is open: $e');
    }
    held.closeSync();

    // And the counter-example that documents the dart:io problem:
    final g = File('${dir.path}\\dartio.txt')..writeAsStringSync('x');
    final raf = g.openSync();
    var blocked = false;
    try {
      g.renameSync('${g.path}.renamed');
    } catch (_) {
      blocked = true;
    }
    raf.closeSync();
    expectTrue(blocked, 'dart:io handle DOES block rename (the old bug)');
    if (File('${g.path}.renamed').existsSync()) {
      File('${g.path}.renamed').deleteSync();
    }

    // --- Unicode path (CreateFileW is UTF-16) ----------------------------
    final u = File('${dir.path}\\測試 日本語 café.txt')
      ..writeAsStringSync('héllo');
    final uw = WinFile.openSync(u.path);
    expect(utf8.decode(uw.readSync(6)), 'héllo', 'unicode path open+read');
    uw.closeSync();

    // --- missing file: FileSystemException with a Win32 code -------------
    var threw = false;
    int? code;
    try {
      WinFile.openSync('${dir.path}\\nope_missing.bin');
    } on FileSystemException catch (e) {
      threw = true;
      code = e.osError?.errorCode;
    }
    expectTrue(threw, 'missing file throws FileSystemException');
    expect(code, 2, 'Win32 error code is ERROR_FILE_NOT_FOUND');
  } finally {
    dir.deleteSync(recursive: true);
  }
  print(failures == 0 ? 'ALL OK' : '$failures FAILURES');
}
