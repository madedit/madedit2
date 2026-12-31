// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/save_transform.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual.toString() == expected.toString()) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label: expected $expected, got $actual');
  }
}

Uint8List run(
  SaveTransform t,
  List<List<int>> chunks,
) {
  final b = BytesBuilder();
  for (final c in chunks) {
    b.add(t.push(c));
  }
  b.add(t.close());
  return b.toBytes();
}

SaveTransform t({
  bool trim = false,
  bool nl = false,
  int unitSize = 1,
  bool littleEndian = true,
  List<int>? newlineBytes,
}) => SaveTransform(
  unitSize: unitSize,
  littleEndian: littleEndian,
  trimTrailingWhitespace: trim,
  ensureFinalNewline: nl,
  newlineBytes: newlineBytes ??
      (unitSize == 1
          ? [0x0A]
          : List.generate(unitSize, (i) => littleEndian && i == 0 || !littleEndian && i == unitSize - 1 ? 0x0A : 0)),
);

List<int> u16le(String s) {
  final b = BytesBuilder();
  for (final c in s.codeUnits) {
    b.addByte(c & 0xFF);
    b.addByte(c >> 8);
  }
  return b.toBytes();
}

List<int> u16be(String s) {
  final b = BytesBuilder();
  for (final c in s.codeUnits) {
    b.addByte(c >> 8);
    b.addByte(c & 0xFF);
  }
  return b.toBytes();
}

List<int> u32le(String s) {
  final b = BytesBuilder();
  for (final c in s.runes) {
    b.addByte(c & 0xFF);
    b.addByte((c >> 8) & 0xFF);
    b.addByte((c >> 16) & 0xFF);
    b.addByte((c >> 24) & 0xFF);
  }
  return b.toBytes();
}

Future<void> main() async {
  // ── passthrough ─────────────────────────────────────────────────
  expect(
    run(t(), [
      [97, 10, 98, 32, 32],
    ]),
    [97, 10, 98, 32, 32],
    'both off: bytes unchanged',
  );

  // ── trim (unitSize 1) ───────────────────────────────────────────
  expect(
    run(t(trim: true), [
      [97, 32, 32, 10, 98, 9, 10, 99, 32],
    ]),
    [97, 10, 98, 10, 99],
    'trim: lines and unterminated tail',
  );
  expect(
    run(t(trim: true), [
      [32, 32, 10],
    ]),
    [10],
    'trim: whitespace-only line keeps its terminator',
  );
  expect(run(t(trim: true), []), <int>[], 'trim: empty file stays empty');
  expect(
    run(t(trim: true), [
      [32, 9, 32],
    ]),
    <int>[],
    'trim: whitespace-only tail trims to nothing',
  );

  // ── CRLF ────────────────────────────────────────────────────────
  expect(
    run(t(trim: true), [
      [97, 9, 13, 10, 98],
    ]),
    [97, 13, 10, 98],
    'trim: CR before LF kept as terminator',
  );
  expect(
    run(t(trim: true, nl: true, newlineBytes: [13, 10]), [
      [97, 32, 13, 10, 98, 32],
    ]),
    [97, 13, 10, 98, 13, 10],
    'trim+final newline uses CRLF bytes',
  );

  // ── final newline ───────────────────────────────────────────────
  expect(
    run(t(nl: true), [
      [97, 10, 98],
    ]),
    [97, 10, 98, 10],
    'final newline added to unterminated line',
  );
  expect(
    run(t(nl: true), [
      [97, 10],
    ]),
    [97, 10],
    'final newline not doubled',
  );
  expect(run(t(nl: true), []), <int>[], 'final newline: empty stays empty');

  // ── chunk splitting ─────────────────────────────────────────────
  expect(
    run(t(trim: true, nl: true), [
      [97, 32],
      [32, 10, 98],
      [9, 9],
    ]),
    [97, 10, 98, 10],
    'chunk split mid-line and mid-trailing-space',
  );
  expect(
    run(t(trim: true), [
      [97, 32, 13],
      [10, 98],
    ]),
    [97, 13, 10, 98],
    'chunk split between CR and LF',
  );

  // ── UTF-16LE ────────────────────────────────────────────────────
  expect(
    run(t(trim: true, unitSize: 2), [u16le('a  \nb\t\nc')]),
    u16le('a\nb\nc'),
    'utf16le trim',
  );
  expect(
    run(t(trim: true, nl: true, unitSize: 2), [u16le('a \nb')]),
    u16le('a\nb\n'),
    'utf16le trim + final newline',
  );
  expect(
    run(t(trim: true, unitSize: 2), [u16le('a \r\nb')]),
    u16le('a\r\nb'),
    'utf16le CR unit kept as terminator',
  );
  expect(
    run(t(trim: true, unitSize: 2), [
      u16le('ab  ').sublist(0, 5),
      u16le('ab  ').sublist(5),
    ]),
    u16le('ab'),
    'utf16le chunk split on odd byte',
  );
  // 0x0A as a lone byte must not match inside a unit (e.g. U+410A).
  expect(
    run(t(trim: true, unitSize: 2), [u16le('\u410a x')]),
    u16le('\u410a x'),
    'utf16le: byte 0x0A inside a unit is not a newline',
  );

  // ── UTF-16BE ────────────────────────────────────────────────────
  expect(
    run(t(trim: true, unitSize: 2, littleEndian: false), [u16be('a  \nb')]),
    u16be('a\nb'),
    'utf16be trim',
  );

  // ── UTF-32LE ────────────────────────────────────────────────────
  expect(
    run(t(trim: true, nl: true, unitSize: 4), [u32le('a\t\nb ')]),
    u32le('a\nb\n'),
    'utf32le trim + final newline',
  );

  // ── sink wrapper ────────────────────────────────────────────────
  final dir = await Directory.systemTemp.createTemp('save_transform');
  try {
    final a = File('${dir.path}/a.txt');
    var inner = a.openWrite();
    expect(
      identical(
        saveTransformSink(
          inner,
          trimTrailingWhitespace: false,
          ensureFinalNewline: false,
          unitSize: 1,
          littleEndian: true,
          newlineBytes: [10],
        ),
        inner,
      ),
      true,
      'sink: both off returns inner untouched',
    );
    await inner.close();

    final b = File('${dir.path}/b.txt');
    final sink = saveTransformSink(
      b.openWrite(),
      trimTrailingWhitespace: true,
      ensureFinalNewline: true,
      unitSize: 1,
      littleEndian: true,
      newlineBytes: [10],
    );
    sink.add([104, 101, 108, 108, 111, 32, 32]);
    sink.add([10, 119, 111, 114, 108, 100, 9]);
    await sink.flush();
    await sink.close();
    expect(
      await b.readAsBytes(),
      [104, 101, 108, 108, 111, 10, 119, 111, 114, 108, 100, 10],
      'sink: transformed bytes on disk',
    );
  } finally {
    await dir.delete(recursive: true);
  }

  if (failures > 0) {
    print('$failures failure(s)');
    exitCode = 1;
  } else {
    print('all ok');
  }
}
