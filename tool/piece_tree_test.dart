// Piece-tree / Document headless verification (pure Dart):
//   dart run tool/piece_tree_test.dart
//
// Checks:
//   1. Unedited, Document.readWindow == the existing LargeFile.readWindow (line text + offsets).
//   2. Random insert/delete sequence: after every step the whole byte content matches an
//      in-memory reference, lineCount / lineAtOffset match, and the AVL invariants hold.
//   3. undo/redo: step back through every historical state, then redo to the final state.
//   4. Boundaries: insert at head/tail, delete to empty, insert into an empty file.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/large_file.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('pt_test');
  final path = '${dir.path}${Platform.pathSeparator}sample.txt';
  final original = _genSample();
  File(path).writeAsBytesSync(original);

  try {
    await _testReadParity(path);
    await _testRandomEdits(path, original);
    await _testUndoRedo(path, original);
    await _testBoundaries(path);
  } finally {
    dir.deleteSync(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

// ── 1. Read parity (unedited == LargeFile) ──────────────────────
Future<void> _testReadParity(String path) async {
  stdout.writeln('(1) read parity (Document vs LargeFile)');
  final doc = await Document.open(path);
  final lf = await LargeFile.open(path);

  // Read 20 lines from several byte anchors; compare line text and offsets.
  var ok = true;
  for (final start in [0, 100, 1234, 5000]) {
    if (start >= doc.length) continue;
    final dw = await doc.readWindow(start, 20);
    final lw = await lf.readWindow(start, 20);
    if (dw.lines.length != lw.lines.length) {
      ok = false;
    } else {
      for (var i = 0; i < dw.lines.length; i++) {
        if (dw.lines[i] != lw.lines[i] || dw.offsets[i] != lw.offsets[i]) {
          ok = false;
        }
      }
    }
  }
  expect('window line text + offsets match', ok, true);
  expect(
    'lineCount matches',
    doc.lineCount,
    _lineCountByScan(File(path).readAsBytesSync()),
  );

  await doc.close();
  await lf.close();
}

// ── 2. Random edits against an in-memory reference ──────────────────────────
Future<void> _testRandomEdits(String path, List<int> original) async {
  stdout.writeln('(2) random insert/delete (against in-memory reference)');
  final doc = await Document.open(path);
  final ref = List<int>.from(original);
  final rnd = Random(7);
  var allOk = true, lcOk = true, laOk = true, invOk = true;

  for (var step = 0; step < 200; step++) {
    if (doc.length == 0 || rnd.nextInt(3) == 0) {
      // Insert
      final off = rnd.nextInt(doc.length + 1);
      final text = _randText(rnd);
      final bytes = _utf8(text);
      await doc.insert(off, text);
      ref.insertAll(off, bytes);
    } else {
      // Delete
      final off = rnd.nextInt(doc.length);
      final len = 1 + rnd.nextInt(min(50, doc.length - off));
      await doc.delete(off, len);
      ref.removeRange(off, off + len);
    }

    // Compare whole byte content
    final got = await doc.readAllBytes();
    if (!_bytesEq(got, ref)) allOk = false;
    // Compare line count
    final expectLc = ref.isEmpty ? 0 : _countNl(ref) + 1;
    if (doc.lineCount != expectLc) lcOk = false;
    // Compare line number at a random offset
    if (ref.isNotEmpty) {
      final qo = rnd.nextInt(ref.length + 1);
      final la = await doc.lineAtOffset(qo);
      if (la != _countNl(ref.sublist(0, qo))) laOk = false;
    }
    // Tree invariants
    if (doc.debugValidate() != null) {
      invOk = false;
      stdout.writeln('    ⚠ step $step invariant: ${doc.debugValidate()}');
    }
    if (!allOk || !lcOk || !laOk || !invOk) {
      stdout.writeln(
        '    ⚠ first failure at step $step (len=${doc.length}, pieces=${doc.debugPieceCount})',
      );
      break;
    }
  }

  expect('200 steps: bytes all match', allOk, true);
  expect('200 steps: lineCount all match', lcOk, true);
  expect('200 steps: lineAtOffset all match', laOk, true);
  expect('200 steps: AVL invariants hold', invOk, true);
  stdout.writeln('    final piece count=${doc.debugPieceCount} (len=${doc.length})');
  await doc.close();
}

// ── 3. undo / redo ─────────────────────────────────────────
Future<void> _testUndoRedo(String path, List<int> original) async {
  stdout.writeln('(3) undo / redo (reverse-command symmetry)');
  final doc = await Document.open(path);
  final stack = UndoStack();
  final rnd = Random(99);
  final history = <List<int>>[List<int>.from(original)]; // reference snapshot after each edit

  for (var step = 0; step < 40; step++) {
    if (doc.length == 0 || rnd.nextInt(2) == 0) {
      final off = rnd.nextInt(doc.length + 1);
      final text = _randText(rnd);
      stack.push(await doc.insert(off, text));
    } else {
      final off = rnd.nextInt(doc.length);
      final len = 1 + rnd.nextInt(min(30, doc.length - off));
      stack.push(await doc.delete(off, len));
    }
    history.add(await doc.readAllBytes());
  }

  // Undo everything -> must step through history[-2], [-3], ... down to the original.
  var undoOk = true;
  for (var k = history.length - 1; k > 0; k--) {
    await stack.undo(doc);
    if (!_bytesEq(await doc.readAllBytes(), history[k - 1])) {
      undoOk = false;
      stdout.writeln('    ⚠ undo to history state ${k - 1} mismatch');
      break;
    }
    if (doc.debugValidate() != null) undoOk = false;
  }
  expect(
    'undo all returns to original (step by step)',
    undoOk && _bytesEq(await doc.readAllBytes(), original),
    true,
  );

  // Redo everything -> must step through each history state up to the last one.
  var redoOk = true;
  for (var k = 1; k < history.length; k++) {
    await stack.redo(doc);
    if (!_bytesEq(await doc.readAllBytes(), history[k])) {
      redoOk = false;
      stdout.writeln('    ⚠ redo to history state $k mismatch');
      break;
    }
  }
  expect('redo all returns to final state (step by step)', redoOk, true);
  await doc.close();
}

// ── 4. Boundaries ────────────────────────────────────────────────
Future<void> _testBoundaries(String path) async {
  stdout.writeln('(4) boundary cases');
  final doc = await Document.open(path);
  final ref = List<int>.from(File(path).readAsBytesSync());

  // Insert at head
  await doc.insert(0, 'HEAD\n');
  ref.insertAll(0, _utf8('HEAD\n'));
  expect('insert at head', _bytesEq(await doc.readAllBytes(), ref), true);

  // Insert at tail
  await doc.insert(doc.length, '\nTAIL');
  ref.insertAll(ref.length, _utf8('\nTAIL'));
  expect('insert at tail', _bytesEq(await doc.readAllBytes(), ref), true);

  // Delete to empty
  await doc.delete(0, doc.length);
  expect('delete to empty: length=0', doc.length, 0);
  expect('delete to empty: lineCount=0', doc.lineCount, 0);
  expect('delete to empty: invariants', doc.debugValidate(), null);

  // Insert into empty file
  await doc.insert(0, '第一行\n第二行');
  expect(
    'bytes after insert into empty file',
    _bytesEq(await doc.readAllBytes(), _utf8('第一行\n第二行')),
    true,
  );
  expect('lineCount after insert into empty file', doc.lineCount, 2);
  await doc.close();
}

// ── Generate the sample file (variable-length lines + CJK + no trailing newline) ──────
List<int> _genSample() {
  final b = <int>[];
  for (var i = 0; i < 300; i++) {
    final line =
        'L${i.toString().padLeft(4, '0')} | ${'word ' * (i % 13 + 1)}'
        '${i % 5 == 0 ? '中文測試內容' : ''}';
    b.addAll(_utf8(line));
    if (i != 299) b.add(10); // no \n on the last line: tests a missing trailing newline
  }
  return b;
}

String _randText(Random rnd) {
  final n = 1 + rnd.nextInt(12);
  final sb = StringBuffer();
  for (var i = 0; i < n; i++) {
    final r = rnd.nextInt(10);
    if (r == 0) {
      sb.write('\n');
    } else if (r == 1) {
      sb.write('中'); // multi-byte
    } else {
      sb.writeCharCode(97 + rnd.nextInt(26));
    }
  }
  return sb.toString();
}

// ── Helpers ────────────────────────────────────────────────────
List<int> _utf8(String s) => utf8.encode(s);

int _countNl(List<int> b) {
  var n = 0;
  for (final x in b) {
    if (x == 10) n++;
  }
  return n;
}

int _lineCountByScan(List<int> b) => b.isEmpty ? 0 : _countNl(b) + 1;

bool _bytesEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void expect(String name, Object? actual, Object? expected) {
  final ok = actual.toString() == expected.toString();
  if (ok) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}
