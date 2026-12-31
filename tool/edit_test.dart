// Headless tests for post-edit coordinates + undo coalescing:
//   dart run tool/edit_test.dart
//
// Verifies: (1) after edits, byteOffsetOfLine / absoluteLineAt / absoluteLineCount /
//        lineStartForward|Back all use document coordinates (checked against an in-memory
//        reference); (2) undo coalescing (consecutive typing/deleting merges into one undo step).

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/column_block.dart';
import 'package:madedit2/editor/document.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('edit_test');
  final path = '${dir.path}${Platform.pathSeparator}s.txt';
  final original = utf8.encode('line0\nline1\nline2\nline3\nlast');
  File(path).writeAsBytesSync(original);

  try {
    await _testEditNav(path, original);
    await _testCoalesce(path, original);
    await _testSaveStream(dir.path, path, original);
    await _testTrailingNewline(dir.path);
    await _testByteEdit(path, original);
    await _testColumnBlockEdit(dir.path);
    await _testEmptyDocument(dir.path);
    await _testUndoAcrossSave(dir.path);
  } finally {
    dir.deleteSync(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

// ── Post-edit coordinates are document coordinates ────────────────────────────
Future<void> _testEditNav(String path, List<int> original) async {
  stdout.writeln('(1) post-edit coordinates (document coordinates)');
  final doc = await Document.open(path);
  final ref = List<int>.from(original);

  // Insert multi-line content at the start -> every later offset/line number shifts
  // (original-file coordinates become invalid).
  await doc.insert(0, 'AAA\nBBB\n');
  ref.insertAll(0, utf8.encode('AAA\nBBB\n'));
  // Insert a chunk in the middle.
  await doc.insert(10, 'X\nY');
  ref.insertAll(10, utf8.encode('X\nY'));

  final refLineCount = _countNl(ref) + 1;
  expect('absoluteLineCount', doc.absoluteLineCount, refLineCount);

  var navOk = true, atOk = true, fwdOk = true, backOk = true;
  for (var L = 0; L < refLineCount; L++) {
    final refStart = _lineStartRef(ref, L);
    final got = await doc.byteOffsetOfLine(L);
    if (got != refStart) {
      navOk = false;
      stdout.writeln('    ⚠ byteOffsetOfLine($L)=$got expected $refStart');
    }
    final la = await doc.absoluteLineAt(refStart);
    if (la.line != L || !la.exact) atOk = false;
    // lineStartForward(0, L) must equal byteOffsetOfLine(L).
    if (await doc.lineStartForward(0, L) != refStart) fwdOk = false;
    // Going back L lines from that line must land on line 0 (offset 0).
    if (await doc.lineStartBack(refStart, L) != 0) backOk = false;
  }
  expect('byteOffsetOfLine all correct', navOk, true);
  expect('absoluteLineAt all correct (exact)', atOk, true);
  expect('lineStartForward(0,L) == byteOffsetOfLine(L)', fwdOk, true);
  expect('lineStartBack returns to line 0', backOk, true);

  // The whole byte content still matches the reference.
  expect('whole byte content matches', _bytesEq(await doc.readAllBytes(), ref), true);
  await doc.close();
}

// ── Undo coalescing ──────────────────────────────────────────
Future<void> _testCoalesce(String path, List<int> original) async {
  stdout.writeln('(2) undo coalescing');

  // (a) consecutive typing -> merged into 1 undo step
  {
    final doc = await Document.open(path);
    final stack = UndoStack();
    var c = 0;
    for (final ch in 'hello'.split('')) {
      stack.push(await doc.insert(c, ch), coalesce: true);
      c += 1;
    }
    final applied = await stack.undo(doc); // one undo must remove all 5 chars
    expect(
      'consecutive typing: one undo restores original',
      _bytesEq(await doc.readAllBytes(), original),
      true,
    );
    expect('consecutive typing is a single undo step', stack.canUndo, false);
    expect('caret returns to edit start 0 after undo', applied?.caretAfterApply, 0);
    await doc.close();
  }

  // (b) break in between -> separate steps
  {
    final doc = await Document.open(path);
    final stack = UndoStack();
    stack.push(await doc.insert(0, 'a'), coalesce: true);
    stack.breakCoalescing(); // simulate a caret jump
    stack.push(await doc.insert(1, 'b'), coalesce: true);
    await stack.undo(doc); // removes only 'b'
    final ref = List<int>.from(original)..insertAll(0, utf8.encode('a'));
    expect('undo after break reverts one step only', _bytesEq(await doc.readAllBytes(), ref), true);
    expect('still can undo after break', stack.canUndo, true);
    await doc.close();
  }

  // (c) consecutive backspace -> merged into 1 step; one undo restores everything
  {
    final doc = await Document.open(path); // 'line0\n...'
    final stack = UndoStack();
    // Imagine the caret at offset 5 (after 'line0'), deleting 3 chars backwards: 'ne0'.
    stack.push(await doc.delete(4, 1), coalesce: true); // delete '0'(idx4)
    stack.push(await doc.delete(3, 1), coalesce: true); // delete 'e'(idx3)
    stack.push(await doc.delete(2, 1), coalesce: true); // delete 'n'(idx2)
    final applied = await stack.undo(doc); // one undo must restore 'ne0'
    expect(
      'consecutive backspace: one undo restores all',
      _bytesEq(await doc.readAllBytes(), original),
      true,
    );
    expect('consecutive backspace is a single undo step', stack.canUndo, false);
    expect('caret lands at end of restored text (5) after undo', applied?.caretAfterApply, 5);
    await doc.close();
  }
}

// ── Save stream (streamTo) writes correct bytes ─────────────────────────
Future<void> _testSaveStream(
  String dirPath,
  String path,
  List<int> original,
) async {
  stdout.writeln('(3) save stream (streamTo)');
  final doc = await Document.open(path);
  final ref = List<int>.from(original);
  // Mixed edits: insert at start, delete in the middle, insert at end.
  await doc.insert(0, '標頭\n');
  ref.insertAll(0, utf8.encode('標頭\n'));
  await doc.delete(8, 4);
  ref.removeRange(8, 12);
  await doc.insert(doc.length, '\n結尾');
  ref.insertAll(ref.length, utf8.encode('\n結尾'));

  final outPath = '$dirPath${Platform.pathSeparator}out.txt';
  final sink = File(outPath).openWrite();
  await doc.streamTo(sink);
  await sink.flush();
  await sink.close();

  final written = File(outPath).readAsBytesSync();
  expect(
    'streamTo output == document content',
    _bytesEq(written, await doc.readAllBytes()),
    true,
  );
  expect('streamTo output == in-memory reference', _bytesEq(written, ref), true);
  await doc.close();

  // Reopen the written file; content must match (simulates reopen after save).
  final reopened = await Document.open(outPath);
  expect('reopened saved file matches', _bytesEq(await reopened.readAllBytes(), ref), true);
  await reopened.close();
}

// ── Trailing newline -> one extra empty line (caret can rest there) ───────────
Future<void> _testTrailingNewline(String dirPath) async {
  stdout.writeln('(4) empty line after trailing newline');
  final p = '$dirPath${Platform.pathSeparator}tn.txt';

  // Content ends with \n -> split must be ['abc','def','']
  File(p).writeAsBytesSync(utf8.encode('abc\ndef\n'));
  final doc = await Document.open(p);
  expect('trailing newline -> extra empty line', (await doc.readWindow(0, 10)).lines, ['abc', 'def', '']);
  // Reading from EOF (length=8) -> that empty trailing line
  expect('reading at EOF yields empty trailing line', (await doc.readWindow(8, 10)).lines, ['']);
  expect('trailing newline lineCount', doc.lineCount, 3);
  await doc.close();

  // Content not ending with \n -> no extra empty line
  File(p).writeAsBytesSync(utf8.encode('abc\ndef'));
  final doc2 = await Document.open(p);
  expect('no trailing newline -> no extra line', (await doc2.readWindow(0, 10)).lines, ['abc', 'def']);
  await doc2.close();

  // Multiple trailing newlines -> multiple empty lines
  File(p).writeAsBytesSync(utf8.encode('x\n\n'));
  final doc3 = await Document.open(p);
  expect('x\\n\\n -> [x,empty,empty]', (await doc3.readWindow(0, 10)).lines, ['x', '', '']);
  await doc3.close();
}

// ── Byte-level edits (used by hex mode) ────────────────────────────────
Future<void> _testByteEdit(String path, List<int> original) async {
  stdout.writeln('(5) byte-level edits (insertBytes / overwriteBytes)');
  final doc = await Document.open(path);
  final ref = List<int>.from(original);

  // Arbitrary bytes must not go through String: 0xFF would become two bytes via UTF-8.
  final revIns = await doc.insertBytes(0, [0xFF]);
  ref.insert(0, 0xFF);
  expect('insertBytes inserts exactly one byte', (await doc.readAllBytes()).length, ref.length);
  expect('insertBytes writes that exact value', (await doc.readRangeBytes(0, 1))[0], 0xFF);
  await doc.apply(revIns);
  ref.removeAt(0);
  expect('insertBytes is reversible', _bytesEq(await doc.readAllBytes(), ref), true);

  // Overwrite: length unchanged, value replaced.
  final before = List<int>.from(await doc.readAllBytes());
  final rev = await doc.overwriteBytes(3, [0x00]);
  ref[3] = 0x00;
  expect('length unchanged after overwrite', (await doc.readAllBytes()).length, before.length);
  expect('content correct after overwrite', _bytesEq(await doc.readAllBytes(), ref), true);

  // A single undo step restores the original (never stops at "deleted but not re-inserted").
  final redo = await doc.apply(rev);
  expect('overwrite undo restores in one step', _bytesEq(await doc.readAllBytes(), before), true);
  await doc.apply(redo);
  expect('overwrite redo re-applies in one step', _bytesEq(await doc.readAllBytes(), ref), true);

  // Through UndoStack (the path the real UI uses).
  final undo = UndoStack();
  final r2 = await doc.overwriteBytes(0, [0x7A]);
  undo.push(r2);
  final afterEdit = List<int>.from(await doc.readAllBytes());
  expect('UndoStack: overwrite applied', afterEdit[0], 0x7A);
  expect('UndoStack: one undo step', undo.canUndo, true);
  await undo.undo(doc);
  expect('UndoStack: content restored after undo', _bytesEq(await doc.readAllBytes(), ref), true);
  expect('UndoStack: length unchanged after undo', (await doc.readAllBytes()).length, ref.length);
  await undo.redo(doc);
  expect('UndoStack: new value back after redo', (await doc.readRangeBytes(0, 1))[0], 0x7A);

  // Insert mode: consecutive inserted bytes coalesce into one undo (UndoStack coalesce).
  final insUndo = UndoStack();
  final lenBefore = doc.length;
  final snapshot = List<int>.from(await doc.readAllBytes());
  for (final b in [0xDE, 0xAD, 0xBE]) {
    insUndo.push(await doc.insertBytes(_insAt(doc, lenBefore), [b]), coalesce: true);
  }
  expect('3 consecutive bytes inserted', doc.length, lenBefore + 3);
  await insUndo.undo(doc);
  expect('consecutive inserts coalesce into one undo', doc.length, lenBefore);
  expect('content after undo equals pre-insert', _bytesEq(await doc.readAllBytes(), snapshot), true);
  expect('no extra undo steps', insUndo.canUndo, false);

  // Append at EOF (in insert mode the caret may rest at offset == length).
  final atEnd = await doc.insertBytes(doc.length, [0x5A]);
  expect('can append at EOF', (await doc.readRangeBytes(doc.length - 1, 1))[0], 0x5A);
  await doc.apply(atEnd);
  expect('append is reversible', doc.length, lenBefore);

  // Overwriting a newline changes the line count (line aggregates must follow).
  final lines0 = doc.absoluteLineCount;
  await doc.overwriteBytes(5, [0x41]); // the original newline -> 'A'
  expect('overwriting a newline -> one line fewer', doc.absoluteLineCount, lines0 - 1);

  // Boundary: overwrite past EOF = no-op
  final len = doc.length;
  final noop = await doc.overwriteBytes(len, [0x41]);
  expect('overwrite past EOF is a no-op', noop.isNoop, true);
  expect('overwrite past EOF keeps length', doc.length, len);

  await doc.close();
}

// ── Column-mode block edits (multi-line, one undo step) ────────────────────
//
// This checks the _doBlockEdit algorithm of editor_view itself: one edit per line, applied
// **bottom-up**, with the reverse commands **reversed** into one group. A wrong order does not
// crash; it only undoes to the wrong position, so it must be tested.
Future<void> _testColumnBlockEdit(String dirPath) async {
  stdout.writeln('(6) column-mode block edits');
  final path = '$dirPath${Platform.pathSeparator}col.txt';
  const text = 'abcdefgh\n中文字典啊\nxy\n\nlast line\n';
  File(path).writeAsBytesSync(utf8.encode(text));
  final doc = await Document.open(path);

  // Line starts (the CJK line makes byte and char counts differ: the easy place to get wrong).
  final starts = <int>[0];
  final lines = <String>[];
  for (final l in text.split('\n')) {
    lines.add(l);
    starts.add(starts.last + utf8.encode(l).length + 1);
  }
  starts.removeLast();

  // Block over columns 2-5 covering the first 4 lines.
  const blk = ColumnBlock(anchorLine: 0, anchorCol: 2, caretLine: 28, caretCol: 5);
  final covered = lines.take(4).toList();
  final coveredStarts = starts.take(4).toList();
  expect(
    'lines covered by the block (line 4 is empty)',
    covered.join('|'),
    'abcdefgh|中文字典啊|xy|',
  );
  expect('copied text is each line\'s slice', blockSliceTexts(blk, covered, coveredStarts).join('|'), 'cde|文字||');

  // Apply "replace with Z": bottom-up, reverse commands reversed into one group.
  Future<ReverseEdit> applyBlock(String insert) async {
    final edits = blockEdits(blk, covered, coveredStarts, insert: insert);
    final rev = <ReverseEdit>[];
    for (final e in edits) {
      if (e.end > e.start) rev.add(await doc.delete(e.start, e.end - e.start));
      if (e.text.isNotEmpty) rev.add(await doc.insert(e.start, e.text));
    }
    return ReverseEdit.group(rev.reversed.toList());
  }

  final undo = UndoStack();
  undo.push(await applyBlock('Z'));
  expect(
    'every line replaced (short/empty lines insert at line end)',
    await doc.readRangeString(0, doc.length),
    'abZfgh\n中Z典啊\nxyZ\nZ\nlast line\n',
  );
  expect('just one undo step', undo.canUndo, true);
  await undo.undo(doc);
  expect(
    'one undo restores everything (only with correct order)',
    await doc.readRangeString(0, doc.length),
    text,
  );
  await undo.redo(doc);
  expect(
    'one redo re-applies',
    await doc.readRangeString(0, doc.length),
    'abZfgh\n中Z典啊\nxyZ\nZ\nlast line\n',
  );
  await undo.undo(doc);

  // Pure deletion (lines with nothing to delete are skipped).
  final delUndo = UndoStack()..push(await applyBlock(''));
  expect(
    'pure block deletion',
    await doc.readRangeString(0, doc.length),
    'abfgh\n中典啊\nxy\n\nlast line\n',
  );
  await delUndo.undo(doc);
  expect('deletion also restores in one step', await doc.readRangeString(0, doc.length), text);
  expect('line count back to original', doc.absoluteLineCount, 6);

  await doc.close();
}

// Insertion point for consecutive inserts (advances one per byte, simulating typing).
int _insCount = 0;
int _insAt(Document doc, int base) => base + _insCount++;

// ── Helpers ────────────────────────────────────────────────────
int _countNl(List<int> b) {
  var n = 0;
  for (final x in b) {
    if (x == 10) n++;
  }
  return n;
}

// ── Untitled document: no backing file, all content in the add buffer ──
Future<void> _testEmptyDocument(String dirPath) async {
  stdout.writeln('(7) empty (untitled) document');
  final doc = await Document.openEmpty();
  expect('initial length 0', doc.length, 0);
  var w = await doc.readWindow(0, 10);
  expect('empty document has one empty line', w.lines.join('|'), '');

  await doc.insert(0, 'hello\n中文');
  expect('length after insert', doc.length, 12);
  w = await doc.readWindow(0, 10);
  expect('window after insert', w.lines.join('|'), 'hello|中文');
  expect('line count', doc.absoluteLineCount, 2);
  expect('charLeft across CJK', await doc.charLeft(12), 9);

  // Undo/redo via reverse commands works without a file behind it.
  final rev = await doc.insert(5, '!');
  await doc.apply(rev);
  expect('content unchanged after undo', (await doc.readWindow(0, 10)).lines.join('|'),
      'hello|中文');

  // Save-as essence: streamTo writes the whole content out.
  final out = '$dirPath${Platform.pathSeparator}untitled_saved.txt';
  final sink = File(out).openWrite();
  await doc.streamTo(sink);
  await sink.flush();
  await sink.close();
  expect('streamTo writes the content', await File(out).readAsString(), 'hello\n中文');
  await doc.close();
}

int _lineStartRef(List<int> b, int line) {
  if (line <= 0) return 0;
  var seen = 0;
  for (var i = 0; i < b.length; i++) {
    if (b[i] == 10) {
      seen++;
      if (seen == line) return i + 1;
    }
  }
  return b.length;
}

bool _bytesEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}

// ── Undo survives save (rebase materialization + markSaved dirty flag + maxSteps cap) ────────
Future<void> _testUndoAcrossSave(String dirPath) async {
  stdout.writeln('(8) undo across save');
  final sep = Platform.pathSeparator;
  final path = '$dirPath${sep}undo.txt';
  final original = utf8.encode('alpha\nbeta\ngamma\n');
  File(path).writeAsBytesSync(original);

  var doc = await Document.open(path);
  final undo = UndoStack();
  expect('freshly opened file is not dirty', undo.isDirty, false);

  // Three separate steps: insert, delete (pieces from the original buffer),
  // and a group (column-style multi-part edit).
  undo.push(await doc.insert(0, 'X\n'));
  undo.breakCoalescing();
  undo.push(await doc.delete(2, 6)); // "alpha\n"
  undo.breakCoalescing();
  undo.beginGroup();
  undo.push(await doc.insert(doc.length, 'tail'));
  undo.push(await doc.delete(2, 2)); // "be"
  undo.endGroup();
  expect('dirty after edits', undo.isDirty, true);
  final edited = List<int>.from(await doc.readAllBytes());
  expect('edit result', utf8.decode(edited), 'X\nta\ngamma\ntail');

  // Simulate _save: stream to a temp file, rebase the stack (the original
  // file must still be intact here: buffer-0 pieces read from it), close,
  // swap the temp file in, reopen.
  final tmp = '$dirPath${sep}undo.tmp~';
  final sink = File(tmp).openWrite();
  await doc.streamTo(sink);
  await sink.flush();
  await sink.close();
  await undo.rebase(doc);
  await doc.close();
  File(tmp).renameSync(path);
  doc = await Document.open(path);
  undo.markSaved();
  expect('not dirty after save', undo.isDirty, false);
  expect('three undo steps remain after save', undo.length, 3);

  await undo.undo(doc); // group
  expect('dirty after one undo', undo.isDirty, true);
  expect('undo group', utf8.decode(await doc.readAllBytes()), 'X\nbeta\ngamma\n');
  await undo.undo(doc); // delete → re-insert bytes copied out of the old doc
  expect(
    'undo delete (materialized bytes)',
    utf8.decode(await doc.readAllBytes()),
    'X\nalpha\nbeta\ngamma\n',
  );
  await undo.undo(doc);
  expect('undo all returns to original file', _bytesEq(await doc.readAllBytes(), original), true);
  expect('fully undone is still dirty (disk holds saved content)', undo.isDirty, true);
  await undo.redo(doc);
  await undo.redo(doc);
  await undo.redo(doc);
  expect('redo returns to saved state', _bytesEq(await doc.readAllBytes(), edited), true);
  expect('redo back to save point is not dirty', undo.isDirty, false);
  await undo.undo(doc);
  undo.push(await doc.insert(0, 'Z'));
  expect('edit after undo -> redo cleared', undo.canRedo, false);
  expect('dirty after branching', undo.isDirty, true);

  // maxSteps: the oldest steps are dropped as new ones are pushed.
  final capped = UndoStack()..maxSteps = 2;
  for (var i = 0; i < 5; i++) {
    capped.push(await doc.insert(0, '$i'));
    capped.breakCoalescing();
  }
  expect('maxSteps keeps only the newest 2 steps', capped.length, 2);
  await capped.undo(doc);
  await capped.undo(doc);
  expect('steps beyond the cap are dropped', capped.canUndo, false);
  expect('the remaining two steps restore', utf8.decode(await doc.readAllBytes()).startsWith('210Z'), true);

  // Byte budget on rebase: drop the oldest materialized steps.
  final budget = UndoStack();
  budget.push(await doc.delete(0, 2));
  budget.breakCoalescing();
  budget.push(await doc.delete(0, 1));
  await budget.rebase(doc, maxBytes: 1);
  expect('rebase byte budget drops the oldest', budget.length, 1);
  await doc.close();
}
