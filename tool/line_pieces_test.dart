// Headless tests for cutting overlong lines into pieces:
//   dart run tool/line_pieces_test.dart
//
// Whatever offset a lookup starts from, it must see the same cuts; the pieces
// must add up to the line; and edits must not leave a stale line start.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';
import 'package:madedit2/editor/line_pieces.dart';

var _pass = 0, _fail = 0;

void check(String name, bool ok, [Object? detail]) {
  if (ok) {
    _pass++;
  } else {
    _fail++;
    if (_fail <= 20) print('  ✗ $name ${detail ?? ''}');
  }
}

/// Brute-force start of the line containing [off].
int slowLineStart(List<int> b, int off, TextCodec c) {
  final u = c.unitSize;
  for (var i = off - off % u - u; i >= 0; i -= u) {
    if (unitValueAt(b, i, u, c.littleEndian) == 10) return i + u;
  }
  return 0;
}

Future<void> verify(String name, Document doc, int cap) async {
  final bytes = Uint8List.fromList(await doc.readAllBytes());
  final codec = doc.codec;
  // Walk the document piece by piece.
  final pieces = <LinePiece>[];
  var pos = 0;
  while (true) {
    final p = await doc.pieceAt(pos, cap);
    check('$name: walk lands on a piece start', p.start == pos,
        '$pos -> ${p.start}');
    check('$name: within the limit', p.text.length <= cap);
    check('$name: map end', p.map.last == p.end - p.start);
    pieces.add(p);
    if (p.next < 0) break;
    if (p.next <= pos) {
      check('$name: walk advances', false, '$pos -> ${p.next}');
      return;
    }
    pos = p.next;
  }
  // The pieces of a line add up to the line.
  final want = await doc.readWindow(0, 1 << 30);
  final got = <String>[];
  for (final p in pieces) {
    if (p.isFirst) {
      got.add(p.text);
    } else {
      got[got.length - 1] += p.text;
    }
  }
  check('$name: pieces add up', got.join('\n') == want.lines.join('\n'));
  for (final p in pieces) {
    if (!p.isWhole) continue;
    check('$name: only long lines are cut', p.text.length <= cap);
  }
  for (var i = 0; i < want.lines.length; i++) {
    if (want.lines[i].length > cap) continue;
    final p = await doc.pieceAt(want.offsets[i], cap);
    check('$name: short line is whole', p.isWhole, want.lines[i]);
  }
  // Every character offset finds the piece the walk found.
  final all = codec.decode(bytes);
  final offs = {...all.byteOffsets, bytes.length}.toList()..shuffle(Random(1));
  for (final o in offs.take(150)) {
    var i = pieces.length - 1;
    while (pieces[i].start > o) {
      i--;
    }
    final p = await doc.pieceAt(o, cap);
    check('$name: lookup at $o', p.start == pieces[i].start,
        '${p.start} vs ${pieces[i].start}');
    check('$name: line start at $o',
        await doc.lineStartOf(o) == slowLineStart(bytes, o, codec));
  }
  // A window read from any row start sees the same pieces.
  for (var t = 0; t < 12; t++) {
    final o = offs[t % offs.length];
    // Never the anchor: between the \r and \n of a terminator.
    if (o > (await doc.pieceAt(o, cap)).end) continue;
    final w = await doc.readPieces(o, 7, cap: cap, startLine: 0);
    var expectPos = o;
    for (var i = 0; i < w.lines.length; i++) {
      final p = await doc.pieceAt(expectPos, cap);
      final part = w.partAt(i);
      check('$name: window entry $i', w.offsets[i] == max(expectPos, p.start),
          'at $o: ${w.offsets[i]} vs $expectPos');
      check('$name: window text $i',
          (part?.lead ?? '') + w.lines[i] == p.text);
      check('$name: endsMid $i', (part?.endsMid ?? false) == !p.isLast);
      if (p.next < 0) {
        check('$name: window ends at EOF', i == w.lines.length - 1 && w.atEof);
        break;
      }
      expectPos = p.next;
    }
    check('$name: window next', w.atEof || w.nextOffset == expectPos,
        '${w.nextOffset} vs $expectPos');
  }
}

String randomText(Random r, bool ascii) {
  final sb = StringBuffer();
  final n = r.nextInt(8);
  for (var i = 0; i < n; i++) {
    final len = r.nextInt(3) == 0 ? r.nextInt(400) : r.nextInt(12);
    for (var k = 0; k < len; k++) {
      final x = r.nextInt(10);
      sb.write(ascii || x < 5 ? String.fromCharCode(48 + r.nextInt(70))
          : x < 9 ? '中文字編碼測試'[r.nextInt(7)] : '🎉');
    }
    if (i + 1 < n || r.nextBool()) sb.write(r.nextBool() ? '\n' : '\r\n');
  }
  return sb.toString();
}

Future<void> main() async {
  final r = Random(42);
  for (final codec in allTextCodecs) {
    for (var round = 0; round < 6; round++) {
      final cap = [4, 5, 16, 33][r.nextInt(4)];
      final doc = await Document.openEmpty();
      doc.codec = codec;
      await doc.insert(0, randomText(r, codec is SingleByteCodec));
      await verify('${codec.name} cap $cap', doc, cap);
      for (var e = 0; e < 5; e++) {
        final text = codec.decode(Uint8List.fromList(await doc.readAllBytes()));
        int at() => text.byteForCodeUnit(r.nextInt(text.text.length + 1));
        final a = at(), b = at();
        // Warm the line-start cache somewhere, then edit elsewhere.
        await doc.lineStartOf(at());
        if (r.nextBool()) {
          final rev = await doc.insert(a, r.nextBool() ? '\n' : 'xy');
          if (r.nextInt(3) == 0) await doc.apply(rev);
        } else {
          final rev = await doc.delete(min(a, b), (a - b).abs() ~/ 4 * 4);
          if (r.nextBool()) await doc.apply(rev);
        }
      }
      await verify('${codec.name} cap $cap edited', doc, cap);
      await doc.close();
    }
  }

  // Exact limits and segment-sized lines.
  for (final n in [15, 16, 17, 63, 64, 65, 128, 129]) {
    for (final nl in ['', '\n', '\r\n', '\nab']) {
      final doc = await Document.openEmpty();
      await doc.insert(0, 'a' * n + nl);
      await verify('len $n + ${nl.length}', doc, 16);
      await doc.close();
    }
  }

  final cut = safeHighlightStart('bc", "key": 1, "x');
  check('safe start', cut == 4, cut);
  check('no safe start', safeHighlightStart('abc') == 0);

  // Lookups deep inside a huge line stay cheap.
  final doc = await Document.openEmpty();
  await doc.insertBytes(0, Uint8List(20 << 20)..fillRange(0, 20 << 20, 97));
  final sw = Stopwatch()..start();
  var p = 19 << 20;
  for (var i = 0; i < 50; i++) {
    p = (await doc.pieceAt(p, 10000)).next;
  }
  print('50 steps deep in a 20 MB line: ${sw.elapsedMilliseconds} ms');
  check('deep steps are cheap', sw.elapsedMilliseconds < 3000);
  await doc.close();

  print('\npassed $_pass / failed $_fail');
  exit(_fail == 0 ? 0 : 1);
}
