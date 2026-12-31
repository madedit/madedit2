// Headless test of the line-streaming transform core (script_transform.dart):
//   dart run tool/script_transform_test.dart
//
// Uses a fake (pure Dart) transform — the QuickJS side has its own test
// (tool/js_script_test.dart). Covers: whole-file transform + one-step undo,
// CRLF terminators, selection-limited range, small windows (batch re-anchor +
// offset delta), length-changing output, newline normalization, over-long
// line skip, line ordinals, multi-byte content at window edges, and an error
// mid-run keeping the already-applied batches undoable.

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/script_transform.dart';

var _pass = 0, _fail = 0;
var _n = 0;

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('script_transform_test');
  try {
    await _testBasicAndUndo(dir.path);
    await _testDeleteLines(dir.path);
    await _testCrlf(dir.path);
    await _testRange(dir.path);
    await _testSmallWindows(dir.path);
    await _testNewlineNormalization(dir.path);
    await _testLongLineSkip(dir.path);
    await _testLineNumbers(dir.path);
    await _testMultiByte(dir.path);
    await _testErrorMidRun(dir.path);
  } finally {
    dir.deleteSync(recursive: true);
  }
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

Future<Document> _open(String dir, List<int> bytes) async {
  final path = '$dir${Platform.pathSeparator}t${_n++}.txt';
  File(path).writeAsBytesSync(bytes);
  return Document.open(path);
}

// Uppercase the first word of every line (the example script, in Dart).
Future<List<String>> _upperFirst(List<String> lines, int firstLineNo) async => [
  for (final l in lines)
    l.replaceFirstMapped(
      RegExp(r'^(\s*)(\w+)'),
      (m) => '${m[1]}${m[2]!.toUpperCase()}',
    ),
];

Future<String> _all(Document doc) async =>
    utf8.decode(await doc.readAllBytes());

Future<void> _testBasicAndUndo(String dir) async {
  stdout.writeln('① whole-file transform + single-step undo');
  final src = 'hello world\n  foo bar\n\nlast line';
  final doc = await _open(dir, utf8.encode(src));
  final r = await applyLineTransform(doc, _upperFirst);
  expect('transform result', await _all(doc), 'HELLO world\n  FOO bar\n\nLAST line');
  expect('changedLines', r.changedLines, 3);
  expect('scannedLines', r.scannedLines, 4);
  expect('error is null', r.error, null);
  await doc.apply(ReverseEdit.group(r.reverses.reversed.toList()));
  expect('undo restores', await _all(doc), src);
  await doc.close();
}

Future<void> _testDeleteLines(String dir) async {
  stdout.writeln('①b delete lines (null return = delete with terminator; last line content only)');
  final src = 'keep\n# drop\nkeep2\r\n# drop2\nlast';
  final doc = await _open(dir, utf8.encode(src));
  Future<List<String?>> drop(List<String> lines, int n) async => [
    for (final l in lines) l.startsWith('#') ? null : l,
  ];
  final r = await applyLineTransform(doc, drop);
  expect('deleted lines vanish with terminator', await _all(doc), 'keep\nkeep2\r\nlast');
  expect('changedLines counts deletions', r.changedLines, 2);
  await doc.apply(ReverseEdit.group(r.reverses.reversed.toList()));
  expect('undo restores deletions', await _all(doc), src);
  // Deleting the unterminated final line leaves an empty last line.
  Future<List<String?>> dropLast(List<String> lines, int n) async => [
    for (final l in lines) l == 'last' ? null : l,
  ];
  await applyLineTransform(doc, dropLast);
  expect('deleting last line removes content only', await _all(doc), 'keep\n# drop\nkeep2\r\n# drop2\n');
  await doc.close();
}

Future<void> _testCrlf(String dir) async {
  stdout.writeln('② CRLF terminator preserved');
  final doc = await _open(dir, utf8.encode('aa bb\r\ncc dd\r\nee'));
  final r = await applyLineTransform(doc, _upperFirst, newline: '\r\n');
  expect('CRLF preserved', await _all(doc), 'AA bb\r\nCC dd\r\nEE');
  expect('changedLines', r.changedLines, 3);
  await doc.close();
}

Future<void> _testRange(String dir) async {
  stdout.writeln('③ selection range (line bounds)');
  // Lines: [0,3) [3,6) [6,9) [9,11); transform only line 1 (bytes 3..6).
  final doc = await _open(dir, utf8.encode('aa\nbb\ncc\ndd'));
  final r = await applyLineTransform(doc, _upperFirst, start: 3, end: 6);
  expect('only range changed', await _all(doc), 'aa\nBB\ncc\ndd');
  expect('scannedLines', r.scannedLines, 1);
  await doc.close();
}

Future<void> _testSmallWindows(String dir) async {
  stdout.writeln('④ small window (cross-batch + length-change shift)');
  // Many lines, chunk of 16 bytes → several batches; output lengthens and
  // shortens so continuation offsets must shift by the batch delta.
  final src = List.generate(40, (i) => 'w$i line$i').join('\n');
  final doc = await _open(dir, utf8.encode(src));
  Future<List<String>> tr(List<String> lines, int n) async => [
    for (final l in lines)
      l.startsWith('w1') ? '<<$l>>' : (l.startsWith('w2') ? 'x' : l),
  ];
  final r = await applyLineTransform(doc, tr, chunkBytes: 16);
  final want = List.generate(
    40,
    (i) => 'w$i line$i'.startsWith('w1')
        ? '<<w$i line$i>>'
        : ('w$i line$i'.startsWith('w2') ? 'x' : 'w$i line$i'),
  ).join('\n');
  expect('multi-batch result', await _all(doc), want);
  expect('scannedLines', r.scannedLines, 40);
  await doc.apply(ReverseEdit.group(r.reverses.reversed.toList()));
  expect('undo restores', await _all(doc), src);
  await doc.close();
}

Future<void> _testNewlineNormalization(String dir) async {
  stdout.writeln('⑤ output newline normalization');
  final doc = await _open(dir, utf8.encode('one\r\ntwo\r\n'));
  Future<List<String>> tr(List<String> lines, int n) async => [
    for (final l in lines) l == 'one' ? 'a\nb' : l,
  ];
  await applyLineTransform(doc, tr, newline: '\r\n');
  expect('script \\n converted to file newline style', await _all(doc), 'a\r\nb\r\ntwo\r\n');
  await doc.close();
}

Future<void> _testLongLineSkip(String dir) async {
  stdout.writeln('⑥ overlong line skipped');
  final long = 'L' * 100; // longer than the 32-byte window below
  final doc = await _open(dir, utf8.encode('aa x\n$long\nbb y'));
  final r = await applyLineTransform(doc, _upperFirst, chunkBytes: 32);
  expect('long line unchanged, others transformed', await _all(doc), 'AA x\n$long\nBB y');
  expect('skippedLong', r.skippedLong, 1);
  expect('scannedLines includes skipped line', r.scannedLines, 3);
  await doc.close();
}

Future<void> _testLineNumbers(String dir) async {
  stdout.writeln('⑦ line numbers (continuous across batches, skipped lines take a number)');
  final long = 'L' * 100;
  final doc = await _open(dir, utf8.encode('a\nb\n$long\nc\nd'));
  final seen = <int, String>{};
  Future<List<String>> tr(List<String> lines, int firstLineNo) async {
    for (var i = 0; i < lines.length; i++) {
      seen[firstLineNo + i] = lines[i];
    }
    return List.of(lines);
  }

  await applyLineTransform(doc, tr, chunkBytes: 32);
  expect('number -> content', '${seen[1]}/${seen[2]}/${seen[4]}/${seen[5]}', 'a/b/c/d');
  expect('skipped line not passed to transform', seen.containsKey(3), false);
  await doc.close();
}

Future<void> _testMultiByte(String dir) async {
  stdout.writeln('⑧ multi-byte content across windows');
  // CJK is 3 bytes each in UTF-8; a 40-byte window holds ~2.3 lines, so its
  // edge cuts characters — the re-anchor at the incomplete tail line must
  // re-read them correctly (a 16-byte window would not even fit one line and
  // everything would take the over-long-skip path instead).
  final src = List.generate(20, (i) => '中文字第$i行').join('\n');
  final doc = await _open(dir, utf8.encode(src));
  Future<List<String>> tr(List<String> lines, int n) async => [
    for (final l in lines) '→$l',
  ];
  await applyLineTransform(doc, tr, chunkBytes: 40);
  final want = List.generate(20, (i) => '→中文字第$i行').join('\n');
  expect('per-line prefix', await _all(doc), want);
  await doc.close();
}

Future<void> _testErrorMidRun(String dir) async {
  stdout.writeln('⑨ mid-way error: applied batches still undoable');
  final src = List.generate(10, (i) => 'e$i').join('\n');
  final doc = await _open(dir, utf8.encode(src));
  var batches = 0;
  Future<List<String>> tr(List<String> lines, int n) async {
    if (++batches == 2) throw StateError('boom');
    return [for (final l in lines) '#$l'];
  }

  final r = await applyLineTransform(doc, tr, chunkBytes: 12);
  expect('error set', r.error != null, true);
  expect('first batch applied', (await _all(doc)).startsWith('#e0\n'), true);
  await doc.apply(ReverseEdit.group(r.reverses.reversed.toList()));
  expect('undo restores', await _all(doc), src);
  await doc.close();
}

void expect(String name, Object? actual, Object? expected) {
  final a = actual.toString();
  final e = expected.toString();
  if (a == e) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $e\n      actual $a');
  }
}
