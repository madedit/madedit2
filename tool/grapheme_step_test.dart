// Headless test: Document.charLeft/charRight step by grapheme cluster.
//   dart run tool/grapheme_step_test.dart
//
// A base letter with combining marks (Latin accent, Arabic harakat, Hebrew
// points), an emoji ZWJ family, a flag pair and CRLF are each ONE step, in
// UTF-8 and in UTF-16 LE; plain characters still step one at a time.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';

var _pass = 0, _fail = 0;

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}

/// Walk the whole document with charRight and back with charLeft; both
/// must visit exactly the cluster boundaries of [text].
Future<void> _walk(String label, Document doc, List<String> clusters) async {
  final bytesOf = <int>[];
  var acc = 0;
  for (final c in clusters) {
    bytesOf.add(acc);
    acc += (doc.codec.encode(c).bytes).length;
  }
  bytesOf.add(acc); // end
  final fwd = <int>[0];
  var p = 0;
  while (p < doc.length) {
    final n = await doc.charRight(p);
    if (n <= p) {
      fwd.add(-1);
      break;
    }
    p = n;
    fwd.add(p);
  }
  expect('$label: charRight per cluster', fwd.join(','), bytesOf.join(','));
  final back = <int>[doc.length];
  p = doc.length;
  while (p > 0) {
    final n = await doc.charLeft(p);
    if (n >= p) {
      back.add(-1);
      break;
    }
    p = n;
    back.add(p);
  }
  expect(
    '$label: charLeft per cluster',
    back.join(','),
    bytesOf.reversed.join(','),
  );
}

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('grapheme_step');
  String p(String n) => '${dir.path}${Platform.pathSeparator}$n';

  // Clusters: a | e+acute(combining) | Arabic beh + fatha + shadda | Hebrew
  // shin + dagesh + shin dot | family ZWJ sequence | flag TW | CRLF | b
  final clusters = <String>[
    'a',
    'é',
    'بَّ',
    'שּׁ',
    '\u{1F468}‍\u{1F469}‍\u{1F467}‍\u{1F466}',
    '\u{1F1F9}\u{1F1FC}',
    '\r\n',
    'b',
  ];
  final text = clusters.join();

  // UTF-8
  await File(p('u8.txt')).writeAsBytes(utf8.encode(text));
  final d8 = await Document.open(p('u8.txt'), scanOriginalLineFeeds: false);
  await _walk('UTF-8', d8, clusters);
  // Backspace at the very end removes exactly "b", then the whole CRLF.
  var off = d8.length;
  var prev = await d8.charLeft(off);
  await d8.delete(prev, off - prev);
  off = prev;
  prev = await d8.charLeft(off);
  await d8.delete(prev, off - prev);
  expect(
    'UTF-8: two Backspaces delete b and the whole CRLF',
    (await d8.readRangeDecoded(0, d8.length)).text,
    clusters.sublist(0, 6).join(),
  );
  // Delete at 0 removes exactly "a"; the next removes the whole é cluster.
  var nx = await d8.charRight(0);
  await d8.delete(0, nx);
  nx = await d8.charRight(0);
  await d8.delete(0, nx);
  expect(
    'UTF-8: two Deletes delete a and the whole é',
    (await d8.readRangeDecoded(0, d8.length)).text,
    clusters.sublist(2, 6).join(),
  );
  await d8.close();

  // UTF-16 LE (BOM-less; codec set explicitly)
  final u16 = utf16LeTextCodec.encode(text).bytes;
  await File(p('u16.txt')).writeAsBytes(Uint8List.fromList(u16));
  final d16 = await Document.open(p('u16.txt'), scanOriginalLineFeeds: false);
  d16.codec = utf16LeTextCodec;
  await _walk('UTF-16 LE', d16, clusters);
  await d16.close();

  // Plain ASCII still steps one byte at a time.
  await File(p('plain.txt')).writeAsString('abc');
  final dp = await Document.open(p('plain.txt'), scanOriginalLineFeeds: false);
  expect('ASCII charRight(0)', await dp.charRight(0), 1);
  expect('ASCII charLeft(3)', await dp.charLeft(3), 2);
  await dp.close();

  dir.deleteSync(recursive: true);
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}
