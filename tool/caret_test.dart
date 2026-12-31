// Caret navigation headless test (UTF-8 boundaries / line start-end / range reads):
//   dart run tool/caret_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/document.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = Directory.systemTemp.createTempSync('caret_test');
  final path = '${dir.path}${Platform.pathSeparator}s.txt';
  // Content: ASCII + Chinese (3 bytes/char) + emoji (4 bytes) + multiple lines, no trailing newline.
  const text = 'abc中文de\nx😀y\nlast';
  File(path).writeAsBytesSync(utf8.encode(text));

  try {
    final doc = await Document.open(path);
    final bytes = utf8.encode(text);

    // ── charRight: moving right from 0 should visit every character boundary and end at EOF ──
    final rightStops = <int>[];
    var o = 0;
    while (o < doc.length) {
      rightStops.add(o);
      o = await doc.charRight(o);
    }
    rightStops.add(o); // EOF
    final expectStops = _charBoundaries(text);
    expect('charRight visits all char boundaries', rightStops, expectStops);

    // ── charLeft: moving left from EOF should visit the same boundaries in reverse ──
    final leftStops = <int>[];
    o = doc.length;
    while (o > 0) {
      leftStops.add(o);
      o = await doc.charLeft(o);
    }
    leftStops.add(0);
    expect('charLeft visits the same in reverse', leftStops, expectStops.reversed.toList());

    // ── never stuck off-boundary: charRight/charLeft are inverses ──
    var roundtripOk = true;
    for (final b in expectStops) {
      if (b > 0 && await doc.charRight(await doc.charLeft(b)) != b) {
        roundtripOk = false;
      }
    }
    expect('charLeft∘charRight inverse on boundaries', roundtripOk, true);

    // ── lineEndOf / lineStartOf ──
    // line 0: 'abc中文de' = 0..(len bytes), ends at the first \n
    final nl1 = bytes.indexOf(10);
    final nl2 = bytes.indexOf(10, nl1 + 1);
    expect('lineEndOf(mid line 0)', await doc.lineEndOf(3), nl1);
    expect('lineStartOf(mid line 0)', await doc.lineStartOf(3), 0);
    expect('lineEndOf(mid line 1)', await doc.lineEndOf(nl1 + 2), nl2);
    expect('lineStartOf(mid line 1)', await doc.lineStartOf(nl1 + 2), nl1 + 1);
    expect('lineEndOf(last line, no newline) -> EOF', await doc.lineEndOf(nl2 + 1), doc.length);
    expect('lineStartOf(last line)', await doc.lineStartOf(doc.length), nl2 + 1);

    // ── readRangeString ──
    expect('readRangeString(line 0)', await doc.readRangeString(0, nl1), 'abc中文de');
    expect(
      'readRangeString(whole)',
      await doc.readRangeString(0, doc.length),
      text,
    );

    await doc.close();

    // ── CRLF: \r\n must act as one character; the caret never stops in between ──
    final cpath = '${dir.path}${Platform.pathSeparator}crlf.txt';
    const crlf = 'ab\r\ncd\r\nef'; // ab | \r\n | cd | \r\n | ef (no trailing newline)
    File(cpath).writeAsBytesSync(utf8.encode(crlf));
    final cdoc = await Document.open(cpath);
    // line 0 content 'ab' = offset 0,1; \r=2, \n=3; line 1 'cd' start=4
    expect('CRLF lineEndOf(line 0) -> \\r position', await cdoc.lineEndOf(0), 2);
    expect('CRLF charRight(line-end \\r) -> crosses \\r\\n', await cdoc.charRight(2), 4);
    expect('CRLF charRight(in line) -> \\r', await cdoc.charRight(1), 2);
    expect('CRLF charLeft(next line start) -> crosses back over \\r\\n', await cdoc.charLeft(4), 2);
    expect('CRLF nextLineStart(line 0)', await cdoc.nextLineStart(0), 4);
    // moving right from line start: stops at 0,1,2(\r),4,5,6(\r),8,9,10(EOF) — never 3 or 7
    final stops = <int>[];
    var o2 = 0;
    while (o2 < cdoc.length) {
      stops.add(o2);
      o2 = await cdoc.charRight(o2);
    }
    stops.add(o2);
    expect('CRLF charRight never stops inside \\r\\n', stops, [0, 1, 2, 4, 5, 6, 8, 9, 10]);
    await cdoc.close();
  } finally {
    dir.deleteSync(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

// Byte offset of every character start in the text (including EOF); \n counts as a character.
List<int> _charBoundaries(String text) {
  final out = <int>[];
  var off = 0;
  for (final r in text.runes) {
    out.add(off);
    off += utf8.encode(String.fromCharCode(r)).length;
  }
  out.add(off);
  return out;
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
