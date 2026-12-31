// End-to-end headless tests for encoding-aware document/view plumbing:
//   dart run tool/encoding_doc_test.dart
//
// Covers: Document with a Big5 codec (windows, maps, caret navigation,
// encode-on-insert incl. the U+XXXX fallback), detection on a real file
// head, hex text cells, wrapWindow carrying codec maps, and the codec-switch
// newline recount of the piece-tree (line numbers after reinterpretation).

import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';
import 'package:madedit2/editor/encoding/detector.dart';
import 'package:madedit2/editor/hex_cells.dart';
import 'package:madedit2/editor/soft_wrap.dart';

var _pass = 0, _fail = 0;

// Big5 test text: 許(B35C) 功(A55C) 蓋(BB5C) 中(A4A4) 文(A4E5).
const _b5Line0 = [0xB3, 0x5C, 0xA5, 0x5C, 0xBB, 0x5C, 0xA4, 0xA4, 0xA4, 0xE5];
const _b5Line1 = [0x61, 0x62, 0x63, 0xA4, 0xA4, 0x78]; // "abc中x"

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('enc_doc_test');
  final path = '${dir.path}${Platform.pathSeparator}big5.txt';
  await File(path).writeAsBytes([..._b5Line0, 10, ..._b5Line1, 10]);

  // ── detection on the file head ──
  {
    final head = await File(path).readAsBytes();
    final g = detectEncoding(head);
    expect('detect file head -> Big5', '${g.codecName}/${g.confident}', 'Big5/true');
  }

  final doc = await Document.open(path);
  doc.codec = textCodecByName('Big5')!;

  // ── readWindow: text and byte<->char maps ──
  {
    final w = await doc.readWindow(0, 10);
    expect('Big5 window line text', w.lines.join('|'), '許功蓋中文|abc中x|');
    expect('line offsets', w.offsets.join(','), '0,11,18');
    expect('line 0 map (2 bytes per char)', w.maps[0].join(','), '0,2,4,6,8,10');
    expect('line 1 map (CJK char = 2 bytes)', w.maps[1].join(','), '0,1,2,3,5,6');
    expect('empty trailing line map', w.maps[2].join(','), '0');
  }

  // ── Caret navigation (DBCS boundaries) ──
  {
    var pos = 0;
    final stops = <int>[pos];
    while (pos < doc.length) {
      pos = await doc.charRight(pos);
      stops.add(pos);
    }
    expect('charRight walks Big5 boundaries', stops.join(','),
        '0,2,4,6,8,10,11,12,13,14,16,17,18');
    var back = doc.length;
    final backs = <int>[back];
    while (back > 0) {
      back = await doc.charLeft(back);
      backs.add(back);
    }
    expect('charLeft agrees in reverse', backs.reversed.join(','),
        '0,2,4,6,8,10,11,12,13,14,16,17,18');
  }

  // ── readRangeDecoded ──
  {
    final d = await doc.readRangeDecoded(0, 10);
    expect('readRangeDecoded text', d.text, '許功蓋中文');
    expect('byteForCodeUnit(3)', d.byteForCodeUnit(3), 6);
    expect('codeUnitForByte(7)=middle of CJK char', d.codeUnitForByte(7), 3);
  }

  // ── encode-on-insert ──
  {
    await doc.insert(11, '中');
    final b = await doc.readRangeBytes(11, 2);
    expect('inserted CJK char is Big5 bytes', _hex(b), 'a4 a4');
    final w = await doc.readWindow(0, 10);
    expect('line 1 text after insert', w.lines[1], '中abc中x');
    await doc.delete(11, 2);

    final enc = doc.codec.encode('😀');
    expect('emoji unencodable in Big5 -> U+1F600', String.fromCharCodes(enc.bytes),
        'U+1F600');
    expect('fallbackCount', enc.fallbackCount, 1);
    await doc.insertBytes(11, enc.bytes);
    final w2 = await doc.readWindow(0, 10);
    expect('U+ notation enters the file as text', w2.lines[1], 'U+1F600abc中x');
    await doc.delete(11, enc.bytes.length);
  }

  // ── CRLF Big5 ──
  {
    final p2 = '${dir.path}${Platform.pathSeparator}crlf.txt';
    await File(p2).writeAsBytes([0xA4, 0xA4, 13, 10, 0x61]);
    final d2 = await Document.open(p2);
    d2.codec = textCodecByName('Big5')!;
    final w = await d2.readWindow(0, 10);
    expect('CRLF: \\r is not content', w.lines.join('|'), '中|a');
    expect('CRLF: line 0 content byte length', w.maps[0][w.maps[0].length - 1], 2);
    expect('CRLF charRight steps over \\r\\n', await d2.charRight(2), 4);
    expect('CRLF charLeft steps back over \\r\\n', await d2.charLeft(4), 2);
    await d2.close();
  }

  // ── hex text column cells ──
  {
    final buf = Uint8List.fromList([0xB3, 0x5C, 0xA5, 0x5C, 0x0A, 0x41]);
    final cells = hexTextCells(textCodecByName('Big5')!, buf, 0, 6);
    expect('hex cells: wide char in first byte cell, trail byte empty, control char as dot',
        cells.map((c) => c.isEmpty ? '_' : c).join(''), '許_功_.A');
    // Prefix context: a char straddling the window top decodes, its
    // in-window continuation byte stays empty.
    final buf2 = Uint8List.fromList([0xA4, 0xA4, 0xA4, 0xE5]);
    final cells2 = hexTextCells(textCodecByName('Big5')!, buf2, 2, 2);
    expect('hex cells: prefix context', cells2.map((c) => c.isEmpty ? '_' : c).join(''),
        '文_');
    // UTF-16 LE window (unit-aligned): 'A' then 中.
    final buf3 = Uint8List.fromList([0x41, 0x00, 0x2D, 0x4E]);
    final cells3 = hexTextCells(utf16LeTextCodec, buf3, 0, 4);
    expect('hex cells: UTF-16LE', cells3.map((c) => c.isEmpty ? '_' : c).join(''),
        'A_中_');
  }

  // ── wrapWindow carrying maps ──
  {
    final w = await doc.readWindow(0, 10);
    final rows = wrapWindow(w.lines, w.offsets, 2, maps: w.maps);
    expect('wrapped row count (5 chars/2 + 6 chars/2 + empty line)',
        rows.map((r) => r.text).join('|'), '許功|蓋中|文|ab|c中|x|');
    expect('second row byte offset (Big5 2 bytes/char)', rows[1].offset, 4);
    expect('second row contentBytes', rows[1].contentBytes, 4);
    expect('second row charOfByte(2)', rows[1].charOfByte(2), 1);
    expect('second row byteOfChar(1)', rows[1].byteOfChar(1), 2);
    expect('ab row (into line 1) offset', rows[3].offset, 11);
  }

  // ── transcodeTo: the operation that really changes bytes ──
  String p(String name) => '${dir.path}${Platform.pathSeparator}$name';
  Future<List<int>> transcode(Document d, String target) async {
    final out = p('out.bin');
    final sink = File(out).openWrite();
    final n = await d.transcodeTo(sink, textCodecByName(target)!);
    await sink.flush();
    await sink.close();
    final bytes = await File(out).readAsBytes();
    return [n, ...bytes];
  }

  {
    // Big5 -> UTF-8: equivalent content, no fallback
    final r = await transcode(doc, 'UTF-8');
    expect('Big5->UTF-8 no fallback', r[0], 0);
    expect('Big5->UTF-8 content',
        utf8TextCodec.decode(Uint8List.fromList(r.sublist(1))).text,
        '許功蓋中文\nabc中x\n');
    // Big5 -> UTF-16 LE: round-trips back the same
    final r2 = await transcode(doc, 'UTF-16 LE');
    expect('Big5->UTF-16LE no fallback', r2[0], 0);
    expect('Big5->UTF-16LE decodes back', utf16LeTextCodec
        .decode(Uint8List.fromList(r2.sublist(1))).text,
        '許功蓋中文\nabc中x\n');
    // Big5 -> Latin-1: CJK unencodable -> U+XXXX, fallback count correct
    final r3 = await transcode(doc, 'Latin-1 (ISO-8859-1)');
    expect('Big5->Latin-1 fallback count (6 CJK chars)', r3[0], 6);
    expect('Big5->Latin-1 content in U+ notation', String.fromCharCodes(r3.sublist(1)),
        'U+8A31U+529FU+84CBU+4E2DU+6587\nabcU+4E2Dx\n');
  }

  // ── transcode: CRLF preserved ──
  {
    final p2 = p('crlf2.txt');
    await File(p2).writeAsBytes([0xA4, 0xA4, 13, 10, 0x61]); // 中\r\na (Big5)
    final d2 = await Document.open(p2);
    d2.codec = textCodecByName('Big5')!;
    final r = await transcode(d2, 'UTF-8');
    expect('transcode preserves CRLF', _hex(r.sublist(1)), 'e4 b8 ad 0d 0a 61');
    final r2 = await transcode(d2, 'UTF-16 LE');
    expect('transcode writes CRLF in target units',
        _hex(r2.sublist(1)), '2d 4e 0d 00 0a 00 61 00');
    await d2.close();
  }

  // A lone trailing CR is content, not an LF terminator.
  {
    final p7 = p('lone_cr_utf8.txt');
    await File(p7).writeAsBytes([0x61, 0x0d]);
    final d7 = await Document.open(p7);
    final r7 = await transcode(d7, 'UTF-8');
    expect('transcode preserves lone CR in UTF-8', _hex(r7.sublist(1)), '61 0d');
    await d7.close();
  }
  {
    final p8 = p('lone_cr_utf16.txt');
    await File(p8).writeAsBytes([0x61, 0x00, 0x0d, 0x00]);
    final d8 = await Document.open(p8);
    d8.codec = utf16LeTextCodec;
    final r8 = await transcode(d8, 'UTF-16 LE');
    expect('transcode preserves lone CR in UTF-16',
        _hex(r8.sublist(1)), '61 00 0d 00');
    await d8.close();
  }

  {
    final p9 = p('lone_cr_utf32.txt');
    await File(p9).writeAsBytes([0x61, 0, 0, 0, 0x0d, 0, 0, 0]);
    final d9 = await Document.open(p9);
    d9.codec = utf32LeTextCodec;
    final r9 = await transcode(d9, 'UTF-32 LE');
    expect('transcode preserves lone CR in UTF-32',
        _hex(r9.sublist(1)), '61 00 00 00 0d 00 00 00');
    await d9.close();
  }

  // ── transcode: BOM kept/dropped ──
  {
    final p3 = p('bom.txt');
    // UTF-16 LE with BOM: "hi\n中"
    await File(p3).writeAsBytes([
      0xFF, 0xFE, 0x68, 0, 0x69, 0, 0x0A, 0, 0x2D, 0x4E,
    ]);
    final d3 = await Document.open(p3);
    d3.codec = utf16LeTextCodec;
    final toUtf8 = await transcode(d3, 'UTF-8');
    expect('UTF-16->UTF-8: BOM kept (representable)',
        _hex(toUtf8.sublist(1, 4)), 'ef bb bf');
    final toBig5 = await transcode(d3, 'Big5');
    expect('UTF-16->Big5: BOM dropped, not counted as fallback',
        '${toBig5[0]}/${String.fromCharCodes(toBig5.sublist(1, 4))}', '0/hi\n');
    expect('UTF-16->Big5 CJK converted correctly', _hex(toBig5.sublist(4)), 'a4 a4');
    await d3.close();
  }

  await doc.close();
  // ── transcodeTo newline override (newline style conversion) ──
  {
    Future<List<int>> convertNl(Document d, String target, String nl) async {
      final out = p('nl.bin');
      final sink = File(out).openWrite();
      await d.transcodeTo(sink, textCodecByName(target)!, newline: nl);
      await sink.flush();
      await sink.close();
      return File(out).readAsBytes();
    }

    // LF->CRLF: a last line without terminator stays without one
    final p4 = p('lf.txt');
    await File(p4).writeAsBytes('a\nb\nc'.codeUnits);
    final d4 = await Document.open(p4);
    d4.codec = textCodecByName('UTF-8')!;
    expect('LF->CRLF (no terminator added to last line)',
        String.fromCharCodes(await convertNl(d4, 'UTF-8', '\r\n')),
        'a\r\nb\r\nc');
    await d4.close();

    // CRLF->LF + mixed styles unified
    final p5 = p('mixed.txt');
    await File(p5).writeAsBytes('a\r\nb\nc\r\n'.codeUnits);
    final d5 = await Document.open(p5);
    d5.codec = textCodecByName('UTF-8')!;
    expect('mixed->LF unified',
        String.fromCharCodes(await convertNl(d5, 'UTF-8', '\n')), 'a\nb\nc\n');
    expect('mixed->CRLF unified',
        String.fromCharCodes(await convertNl(d5, 'UTF-8', '\r\n')),
        'a\r\nb\r\nc\r\n');
    await d5.close();

    // UTF-16 LE: terminators rewritten in whole units
    final p6 = p('u16nl.txt');
    await File(p6).writeAsBytes([
      0x61, 0, 0x0D, 0, 0x0A, 0, 0x62, 0, // a\r\nb (UTF-16 LE, no BOM)
    ]);
    final d6 = await Document.open(p6);
    d6.codec = utf16LeTextCodec;
    expect('UTF-16 LE CRLF->LF (unit based)',
        _hex(await convertNl(d6, 'UTF-16 LE', '\n')), '61 00 0a 00 62 00');
    await d6.close();
  }

  // ── codec switch: piece-tree newline recount after edits ──
  // Reinterpreting with a codec whose newline rules differ resets the tree's
  // per-piece counts; the next line-number query or edit must recount them.
  {
    // UTF-8 bytes: single-byte \n; UTF-16 LE units never match them.
    final p = '${dir.path}${Platform.pathSeparator}switchlf.txt';
    await File(p).writeAsBytes('a\nb\nc\nd\n'.codeUnits);
    final d = await Document.open(p);
    final rev = await d.insertBytes(2, 'x\n'.codeUnits); // "x\n" after 'a'
    expect('edited LF count before switch', d.lineFeeds, 5);

    d.codec = utf16LeTextCodec; // reinterpret: bytes unchanged
    expect('line of EOF (triggers recount)', await d.lineAtOffset(d.length), 0);
    expect('UTF-8->UTF-16LE recount total', d.lineFeeds, 0);
    expect('absoluteLineCount after switch', d.absoluteLineCount, 1);
    expect('tree valid after recount', d.debugValidate(), null);

    d.codec = utf8TextCodec; // and back
    expect('back to UTF-8 line of EOF', await d.lineAtOffset(d.length), 5);
    expect('UTF-16LE->UTF-8 recount total', d.lineFeeds, 5);

    // Undo (piece removed from the tree, so the recount never sees it), then
    // switch rules and redo: the re-inserted piece's recorded lf MUST be
    // recounted under the current codec.
    d.codec = utf16LeTextCodec;
    await d.lineAtOffset(d.length);
    final redo = await d.apply(rev); // undo the insert
    expect('undo keeps UTF-16 count', d.lineFeeds, 0);
    d.codec = utf8TextCodec;
    expect('after undo under UTF-8', await d.lineAtOffset(d.length), 4);
    await d.apply(redo); // redo the insert
    expect('redo recounts piece lf', d.lineFeeds, 5);
    expect('tree valid after undo/redo', d.debugValidate(), null);
    await d.close();
  }

  // A single-byte LF inside a UTF-16 code unit counts under byte rules only
  // (phantom newline): 0x0A bytes at 2 and 4, but only one UTF-16 unit of 10.
  {
    final p = '${dir.path}${Platform.pathSeparator}phantom.txt';
    await File(p).writeAsBytes([0x41, 0x00, 0x0A, 0x00, 0x0A, 0x2A]);
    final d = await Document.open(p); // opened with UTF-8 rules: 2 byte LFs
    expect('byte-level count on open', d.lineFeeds, 2);
    d.codec = utf16LeTextCodec;
    expect('unit-level count after switch', await d.lineAtOffset(d.length), 1);
    await d.close();
  }

  // Arbitrary byte overwrite must not leave stale unit LF metadata.
  {
    final p = '${dir.path}${Platform.pathSeparator}overwrite.txt';
    await File(p).writeAsBytes([0x0a, 0x00, 0x41, 0x00]);
    final d = await Document.open(p);
    d.codec = utf16LeTextCodec;
    await d.overwriteBytes(0, [0x01]);
    expect('UTF-16 overwrite bytes', await d.readAllBytes(),
        [0x01, 0x00, 0x41, 0x00]);
    expect('UTF-16 overwrite line feeds', d.lineFeeds, 0);
    expect('UTF-16 overwrite line count', d.lineCount, 1);
    expect('UTF-16 overwrite tree validation', d.debugValidate(), null);
    final w = await d.readWindow(0, 4);
    expect('UTF-16 overwrite window lines', w.lines.length, 1);
    expect('UTF-16 overwrite window code units', w.lines.single.codeUnits,
        [1, 65]);
    await d.close();
  }

  await _testOddUnitEdits(dir);
  await _testCrossPieceLf(dir);
  await _testOverwriteCaret(dir);

  // Untitled document: no original bytes at all, the edited add-buffer
  // pieces must be recounted as well.
  {
    final d = await Document.openEmpty();
    d.codec = utf16LeTextCodec;
    await d.insertBytes(0, [0x0A, 0x2A]); // U+2A0A: not a unit-level newline
    expect('untitled UTF-16 count', d.lineFeeds, 0);
    d.codec = utf8TextCodec;
    expect('untitled switch recounts add piece', await d.lineAtOffset(d.length),
        1);
    await d.close();
  }

  await dir.delete(recursive: true);

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

Future<void> _testOddUnitEdits(Directory dir) async {
  final initial = <int>[0x0a, 0x00, 0x41, 0x00];
  final insertedBytes = <int>[0x0a, 0x01, 0x00, 0x41, 0x00];
  final deletedBytes = <int>[0x00, 0x41, 0x00];

  final insertPath = '${dir.path}${Platform.pathSeparator}odd_insert.txt';
  await File(insertPath).writeAsBytes(initial);
  final insertDoc = await Document.open(insertPath);
  insertDoc.codec = utf16LeTextCodec;
  final insertReverse = await insertDoc.insertBytes(1, [0x01]);
  await _expectUnitDocument(
    'UTF-16 odd insert',
    insertDoc,
    insertedBytes,
    2,
    true,
  );
  final insertRedo = await insertDoc.apply(insertReverse);
  await _expectUnitDocument(
    'UTF-16 odd insert undo',
    insertDoc,
    initial,
    2,
    true,
  );
  await insertDoc.apply(insertRedo);
  await _expectUnitDocument(
    'UTF-16 odd insert redo',
    insertDoc,
    insertedBytes,
    2,
    true,
  );
  await insertDoc.close();

  final deletePath = '${dir.path}${Platform.pathSeparator}odd_delete.txt';
  await File(deletePath).writeAsBytes(initial);
  final deleteDoc = await Document.open(deletePath);
  deleteDoc.codec = utf16LeTextCodec;
  final deleteReverse = await deleteDoc.delete(0, 1);
  await _expectUnitDocument(
    'UTF-16 odd delete',
    deleteDoc,
    deletedBytes,
    2,
    true,
  );
  final deleteRedo = await deleteDoc.apply(deleteReverse);
  await _expectUnitDocument(
    'UTF-16 odd delete undo',
    deleteDoc,
    initial,
    2,
    true,
  );
  await deleteDoc.apply(deleteRedo);
  await _expectUnitDocument(
    'UTF-16 odd delete redo',
    deleteDoc,
    deletedBytes,
    2,
    true,
  );
  await deleteDoc.close();
}

Future<void> _testCrossPieceLf(Directory dir) async {
  await _testCrossPieceLfCase(
    dir,
    'utf16',
    utf16LeTextCodec,
    2,
    <int>[0x00, 0x00, 0x41, 0x00],
  );
  await _testCrossPieceLfCase(
    dir,
    'utf32',
    utf32LeTextCodec,
    4,
    <int>[0x00, 0x00, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00],
  );
}

Future<void> _testCrossPieceLfCase(
  Directory dir,
  String name,
  TextCodec codec,
  int unit,
  List<int> initial,
) async {
  final path = '${dir.path}${Platform.pathSeparator}$name-cross.txt';
  await File(path).writeAsBytes(initial);
  final d = await Document.open(path);
  d.codec = codec;
  final overwritten = <int>[0x0a, ...initial.sublist(1)];
  final overwriteReverse = await d.overwriteBytes(0, [0x0a]);
  await _expectUnitDocument(
    '$name cross-piece overwrite',
    d,
    overwritten,
    unit,
    true,
  );
  final overwriteRedo = await d.apply(overwriteReverse);
  await _expectUnitDocument('$name cross-piece overwrite undo', d, initial, unit, true);
  await d.apply(overwriteRedo);
  await _expectUnitDocument(
    '$name cross-piece overwrite redo',
    d,
    overwritten,
    unit,
    true,
  );
  await d.close();

  await File(path).writeAsBytes(initial);
  final insertDoc = await Document.open(path);
  insertDoc.codec = codec;
  final inserted = <int>[0x0a, ...initial];
  final insertReverse = await insertDoc.insertBytes(0, [0x0a]);
  await _expectUnitDocument(
    '$name cross-piece insert',
    insertDoc,
    inserted,
    unit,
    true,
  );
  final insertRedo = await insertDoc.apply(insertReverse);
  await _expectUnitDocument(
    '$name cross-piece insert undo',
    insertDoc,
    initial,
    unit,
    true,
  );
  await insertDoc.apply(insertRedo);
  await _expectUnitDocument(
    '$name cross-piece insert redo',
    insertDoc,
    inserted,
    unit,
    true,
  );
  await insertDoc.close();
}

Future<void> _testOverwriteCaret(Directory dir) async {
  await _testOverwriteCaretCase(
    dir,
    'utf16',
    utf16LeTextCodec,
    2,
    <int>[0x00, 0x00, 0x41, 0x00],
  );
  await _testOverwriteCaretCase(
    dir,
    'utf32',
    utf32LeTextCodec,
    4,
    <int>[0x00, 0x00, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00],
  );
}

Future<void> _testOverwriteCaretCase(
  Directory dir,
  String name,
  TextCodec codec,
  int unit,
  List<int> initial,
) async {
  final path = '${dir.path}${Platform.pathSeparator}$name-caret.txt';
  await File(path).writeAsBytes(initial);
  final d = await Document.open(path);
  d.codec = codec;
  final expected = List<int>.from(initial);
  expected[1] = 0x01;
  final reverse = await d.overwriteBytes(1, [0x01]);
  expect('$name overwrite reverse caret', reverse.caretAfterApply, 1);
  await _expectUnitDocument('$name overwrite caret edit', d, expected, unit, true);
  final redo = await d.apply(reverse);
  expect('$name overwrite redo caret', redo.caretAfterApply, 1);
  await _expectUnitDocument(
    '$name overwrite caret undo',
    d,
    initial,
    unit,
    true,
  );
  final undo = await d.apply(redo);
  expect('$name overwrite undo caret', undo.caretAfterApply, 1);
  await _expectUnitDocument(
    '$name overwrite caret redo',
    d,
    expected,
    unit,
    true,
  );
  await d.close();
}

Future<void> _expectUnitDocument(
  String name,
  Document doc,
  List<int> expectedBytes,
  int unit,
  bool littleEndian,
) async {
  expect('$name bytes', await doc.readAllBytes(), expectedBytes);
  var lf = 0;
  final starts = <int>[0];
  for (var p = 0; p + unit <= expectedBytes.length; p += unit) {
    if (unitValueAt(expectedBytes, p, unit, littleEndian) == 10) {
      lf++;
      starts.add(p + unit);
    }
  }
  final expectedLineCount = expectedBytes.isEmpty ? 0 : lf + 1;
  expect('$name line feeds', doc.lineFeeds, lf);
  expect('$name line count', doc.lineCount, expectedLineCount);
  expect('$name tree validation', doc.debugValidate(), null);
  if (expectedBytes.isNotEmpty) {
    for (var i = 0; i < starts.length; i++) {
      expect(
        '$name line $i start',
        await doc.byteOffsetOfLine(i),
        starts[i],
      );
    }
    final w = await doc.readWindow(0, expectedLineCount + 1);
    expect('$name window offsets', w.offsets, starts);
    expect('$name window line count', w.lines.length, expectedLineCount);
  }
  for (var off = 0; off <= expectedBytes.length; off++) {
    var expectedLine = 0;
    for (var p = 0; p + unit <= off; p += unit) {
      if (unitValueAt(expectedBytes, p, unit, littleEndian) == 10) {
        expectedLine++;
      }
    }
    expect('$name line at $off', await doc.lineAtOffset(off), expectedLine);
  }
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}
