// Headless tests for unit-based encodings (UTF-16/32, family C):
//   dart run tool/encoding_utf16_test.dart
//
// The key regression: U+010A encodes (LE) as bytes 0A 01 — a raw 0x0A byte
// scan would see a newline inside it. Every line-structure path (window
// split, navigation, parallel index, piece-tree lf counts) must count
// newline UNITS instead.

import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';
import 'package:madedit2/editor/encoding/detector.dart';

var _pass = 0, _fail = 0;

// UTF-16 LE file:
//   line 0: BOM + "hi"        FF FE | 68 00 69 00 | 0A 00
//   line 1: 中 Ċ 文 + CRLF     2D 4E 0A 01 87 65 | 0D 00 0A 00
//   line 2: "a"                61 00
const _utf16le = [
  0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00, 0x0A, 0x00, //
  0x2D, 0x4E, 0x0A, 0x01, 0x87, 0x65, 0x0D, 0x00, 0x0A, 0x00, //
  0x61, 0x00,
];

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('enc_u16_test');
  String p(String name) => '${dir.path}${Platform.pathSeparator}$name';

  await File(p('le.txt')).writeAsBytes(_utf16le);

  // ── detection ──
  {
    final g = detectEncoding(await File(p('le.txt')).readAsBytes());
    expect('BOM detects UTF-16 LE', '${g.codecName}/${g.bomLength}', 'UTF-16 LE/2');
  }

  final doc = await Document.open(p('le.txt'), scanOriginalLineFeeds: false);
  doc.codec = utf16LeTextCodec;

  // ── readWindow: line splitting is not fooled by the 0x0A byte of U+010A ──
  {
    final w = await doc.readWindow(0, 10);
    expect('UTF-16LE line text', w.lines.join('|'), '\u{FEFF}hi|中Ċ文|a');
    expect('line offsets', w.offsets.join(','), '0,8,18');
    expect('line 1 map (2 bytes per char)', w.maps[1].join(','), '0,2,4,6');
    expect('CRLF line content length 6 (\\r excluded)', w.maps[1][3], 6);
  }

  // ── line navigation ──
  {
    expect('lineStartOf(mid line 1)', await doc.lineStartOf(10), 8);
    expect('lineStartOf(odd offset aligns first)', await doc.lineStartOf(11), 8);
    expect('nextLineStart(8)', await doc.nextLineStart(8), 18);
    expect('lineEndOf(8) -> position of \\r', await doc.lineEndOf(8), 14);
    expect('lineStartForward(0,2)', await doc.lineStartForward(0, 2), 18);
    expect('lineStartBack(18,1)', await doc.lineStartBack(18, 1), 8);
  }

  // ── caret (unit + surrogate pair + CRLF) ──
  {
    var pos = 8;
    final stops = <int>[pos];
    while (pos < doc.length) {
      pos = await doc.charRight(pos);
      stops.add(pos);
    }
    expect('charRight: 中->Ċ->文->\\r\\n(one step)->a->EOF', stops.join(','),
        '8,10,12,14,18,20');
    var back = doc.length;
    final backs = <int>[back];
    while (back > 8) {
      back = await doc.charLeft(back);
      backs.add(back);
    }
    expect('charLeft mirrors in reverse', backs.reversed.join(','), '8,10,12,14,18,20');
  }

  // ── parallel index counts newline units ──
  {
    final done = doc.progress.firstWhere((pr) => pr.done);
    doc.startIndexing();
    await done;
    expect('line count after indexing (excludes fake newline of U+010A)', doc.indexedLineCount, 3);
    expect('byteOffsetOfLine(1)', await doc.byteOffsetOfLine(1), 8);
    expect('byteOffsetOfLine(2)', await doc.byteOffsetOfLine(2), 18);
    final la = await doc.absoluteLineAt(18);
    expect('absoluteLineAt(18)', '${la.line}/${la.exact}', '2/true');
  }

  // ── edit: encode + piece-tree lf also counted in units ──
  {
    await doc.insert(20, '哈\n'); // 哈 U+54C8 -> LE: C8 54
    final b = await doc.readRangeBytes(20, 4);
    expect('inserted UTF-16 bytes', _hex(b), 'c8 54 0a 00');
    expect('absoluteLineCount after edit (3 lines + new \\n)', doc.absoluteLineCount, 4);
    final w = await doc.readWindow(18, 10);
    expect('window after edit', w.lines.join('|'), 'a哈|');
    expect('lineAtOffset(24) after edit', await doc.lineAtOffset(24), 3);
    await doc.delete(20, 4);
    expect('length after deleting back', doc.length, 20);
  }

  // ── switching encoding -> index resets and recounts with the new rule ──
  {
    expect('indexed before switch', doc.indexDone, true);
    doc.codec = utf8TextCodec; // reinterpret as UTF-8
    expect('index reset after switch', doc.indexDone, false);
    final done = doc.progress.firstWhere((pr) => pr.done);
    doc.startIndexing();
    await done;
    // Raw byte 0x0A appears 3 times (line 0 \n, U+010A low byte, CRLF \n).
    expect('line count under UTF-8 rule (byte scan)', doc.indexedLineCount, 4);
    doc.codec = utf16LeTextCodec;
    expect('switching back to UTF-16 resets again', doc.indexDone, false);
  }
  await doc.close();

  // ── UTF-16 BE ──
  {
    await File(p('be.txt')).writeAsBytes([0, 0x41, 0, 0x0A, 0, 0x42]);
    final d = await Document.open(p('be.txt'));
    d.codec = utf16BeTextCodec;
    final w = await d.readWindow(0, 10);
    expect('UTF-16BE lines', w.lines.join('|'), 'A|B');
    expect('UTF-16BE nextLineStart(0)', await d.nextLineStart(0), 4);
    expect('UTF-16BE charRight(0)', await d.charRight(0), 2);
    await d.close();
  }

  // ── UTF-32 LE ──
  {
    await File(p('u32.txt')).writeAsBytes([
      0x41, 0, 0, 0, // A
      0x0A, 0, 0, 0, // \n
      0x2D, 0x4E, 0, 0, // 中
    ]);
    final d = await Document.open(p('u32.txt'));
    d.codec = utf32LeTextCodec;
    final w = await d.readWindow(0, 10);
    expect('UTF-32LE lines', w.lines.join('|'), 'A|中');
    expect('UTF-32LE line 1 map', w.maps[1].join(','), '0,4');
    expect('UTF-32LE lineStartOf(10)', await d.lineStartOf(10), 8);
    expect('UTF-32LE charRight(8)', await d.charRight(8), 12);
    expect('UTF-32LE charLeft(8)', await d.charLeft(8), 4);
    await d.insert(12, '文');
    expect('UTF-32LE inserted bytes', _hex(await d.readRangeBytes(12, 4)),
        '87 65 00 00');
    await d.close();
  }

  // ── Surrogate pairs: both UTF-16 code units of 😀 map to the pair's FIRST
  //    byte (DecodedText contract), so charLeft() after the emoji lands on
  //    its start and Backspace removes the whole character. The low
  //    surrogate used to map to +2 and Backspace left an unpaired
  //    surrogate on disk. Bytes (LE, no BOM): "a" 61 00, 😀 3D D8 00 DE.
  {
    final bytes = Uint8List.fromList([0x61, 0x00, 0x3D, 0xD8, 0x00, 0xDE]);
    final dt = utf16LeTextCodec.decode(bytes);
    expect('both surrogate units map to the same first byte', dt.byteOffsets.join(','), '0,2,2');
    await File(p('sp.txt')).writeAsBytes(bytes);
    final d = await Document.open(p('sp.txt'), scanOriginalLineFeeds: false);
    d.codec = utf16LeTextCodec;
    expect('charLeft(6) lands on surrogate pair start', await d.charLeft(6), 2);
    expect('charRight(2) skips the whole surrogate pair', await d.charRight(2), 6);
    await d.delete(2, 4); // what Backspace does: the whole pair
    expect('deletes the whole emoji', _hex(await d.readRangeBytes(0, d.length)), '61 00');
    await d.close();
  }

  await dir.delete(recursive: true);
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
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
