// Headless test for bracket matching (lib/editor/bracket_match.dart):
//   dart run tool/bracket_match_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/bracket_match.dart';
import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';

var _pass = 0, _fail = 0;
var _n = 0;
late Directory _dir;

Future<Document> open(List<int> bytes, [String? codec]) async {
  final p = '${_dir.path}${Platform.pathSeparator}b${_n++}.txt';
  File(p).writeAsBytesSync(bytes);
  final d = await Document.open(p);
  if (codec != null) d.codec = textCodecByName(codec)!;
  return d;
}

Future<void> main() async {
  _dir = await Directory.systemTemp.createTemp('bracket_test');
  try {
    // ── basic matching and nesting ──
    {
      final doc = await open(utf8.encode('a(b[c{d}e]f)g'));
      expect('( → )', await findMatchingBracket(doc, 1), 11);
      expect(') → (', await findMatchingBracket(doc, 11), 1);
      expect('[ → ]', await findMatchingBracket(doc, 3), 9);
      expect('{ → }', await findMatchingBracket(doc, 5), 7);
      expect('} → {', await findMatchingBracket(doc, 7), 5);
      expect('non-bracket -> null', await findMatchingBracket(doc, 0), null);
      await doc.close();
    }

    // ── same-kind nesting (only its own kind is counted) ──
    {
      final doc = await open(utf8.encode('((()))'));
      expect('outer ( -> outermost )', await findMatchingBracket(doc, 0), 5);
      expect('inner ( -> inner )', await findMatchingBracket(doc, 2), 3);
      expect('outermost ) -> outer (', await findMatchingBracket(doc, 5), 0);
      await doc.close();
    }

    // ── unbalanced -> null ──
    {
      final doc = await open(utf8.encode('(((x)'));
      expect('extra ( has no match', await findMatchingBracket(doc, 0), null);
      await doc.close();
    }

    // ── interleaved multi-byte content (byte coordinates correct) ──
    {
      final bytes = utf8.encode('中(文「」{測}試)尾');
      final doc = await open(bytes);
      // '中'=3B → '(' at 3; '{' at 3+1+3+3+3=13; '}' at 13+1+3=17; ')' at 21.
      expect('CJK interleaved ( -> )', await findMatchingBracket(doc, 3), 21);
      expect('CJK interleaved } -> {', await findMatchingBracket(doc, 17), 13);
      await doc.close();
    }

    // ── UTF-16 LE (unit-based, byte coordinates) ──
    {
      final b = <int>[];
      for (final cu in '(a)'.codeUnits) {
        b.addAll([cu & 0xff, cu >> 8]);
      }
      final doc = await open(b, 'UTF-16 LE');
      expect('UTF-16 ( → )', await findMatchingBracket(doc, 0), 4);
      expect('UTF-16 ) → (', await findMatchingBracket(doc, 4), 0);
      await doc.close();
    }

    // ── across chunks (>256KB apart), both directions ──
    {
      final filler = 'x' * (300 << 10);
      final doc = await open(utf8.encode('($filler)'));
      final closeAt = 1 + (300 << 10);
      expect('across chunks forward', await findMatchingBracket(doc, 0), closeAt);
      expect('across chunks backward', await findMatchingBracket(doc, closeAt), 0);
      await doc.close();
    }

    // ── scan limit ──
    {
      final filler = 'y' * (300 << 10);
      final doc = await open(utf8.encode('($filler)'));
      expect(
        'beyond maxScanBytes -> null',
        await findMatchingBracket(doc, 0, maxScanBytes: 64 << 10),
        null,
      );
      await doc.close();
    }

    // ── file boundaries ──
    {
      final doc = await open(utf8.encode('()'));
      expect('first byte ( -> last byte )', await findMatchingBracket(doc, 0), 1);
      expect('offset out of range -> null', await findMatchingBracket(doc, 2), null);
      await doc.close();
    }
  } finally {
    await _dir.delete(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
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
