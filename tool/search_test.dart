// Headless tests for the chunked document search (lib/editor/search.dart):
//   dart run tool/search_test.dart
//
// Covers: literal/regex/case modes, byte offsets across multi-byte UTF-8,
// backward search, multiline anchors, empty-match rejection, and matches
// straddling the 1MB chunk boundary.

import 'dart:io';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/search.dart';

var _pass = 0, _fail = 0;

void expect(String name, Object? actual, Object? expected) {
  if ('$actual' == '$expected') {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n    expected: $expected\n    actual:   $actual');
  }
}

String fmt(SearchMatch? m) => m == null ? 'null' : '${m.start}-${m.end}';

String fmtMatches(List<SearchMatch> ms) => ms.map(fmt).join(',');

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('search_test');

  // ── whole word ──
  {
    final w = compileQuery('abc', regex: false, caseSensitive: true, wholeWord: true);
    expect('whole word: standalone word matches', w.hasMatch('x abc y'), true);
    expect('whole word: letter glued before does not match', w.hasMatch('xabc y'), false);
    expect('whole word: digit glued after does not match', w.hasMatch('abc1'), false);
    expect('whole word: underscore is a word char', w.hasMatch('abc_'), false);
    expect('whole word: adjacent punctuation matches', w.hasMatch('(abc)'), true);
    expect('whole word: adjacent CJK does not match', w.hasMatch('中abc'), false);
    final wr = compileQuery('a.c', regex: true, caseSensitive: true, wholeWord: true);
    expect('whole word + regex', wr.hasMatch('- abc -') && !wr.hasMatch('xabc'), true);
  }

  // ── small file: modes and offsets ──
  {
    // Bytes: "abc 中文 ABC\nfoo123 abc\n" — 中文 is 6 UTF-8 bytes, so byte
    // offsets after it differ from char offsets (the point of the map).
    final path = '${dir.path}${Platform.pathSeparator}small.txt';
    await File(path).writeAsString('abc 中文 ABC\nfoo123 abc\n');
    final doc = await Document.open(path);

    final abc = compileQuery('abc', regex: false, caseSensitive: true);
    expect('literal search (first)', fmt(await searchForward(doc, abc, 0)), '0-3');
    expect(
      'from 1 -> second (byte position after multi-byte CJK)',
      fmt(await searchForward(doc, abc, 1)),
      '22-25',
    );
    expect('nothing after', fmt(await searchForward(doc, abc, 26)), 'null');

    final abcI = compileQuery('abc', regex: false, caseSensitive: false);
    expect('case-insensitive -> ABC counts', fmt(await searchForward(doc, abcI, 1)), '11-14');

    final num = compileQuery(r'\d+', regex: true, caseSensitive: true);
    expect('regex \\d+', fmt(await searchForward(doc, num, 0)), '18-21');

    final anchored = compileQuery(r'^foo', regex: true, caseSensitive: true);
    expect(
      'multiline ^ anchors to line start',
      fmt(await searchForward(doc, anchored, 0)),
      '15-18',
    );

    final cjk = compileQuery('中文', regex: false, caseSensitive: true);
    expect('byte range of CJK target', fmt(await searchForward(doc, cjk, 0)), '4-10');

    // Backward: last abc ending at or before EOF, then the earlier one.
    expect('backward (from EOF)', fmt(await searchBackward(doc, abc, doc.length)), '22-25');
    expect('backward (before boundary)', fmt(await searchBackward(doc, abc, 22)), '0-3');
    expect('backward (nothing earlier)', fmt(await searchBackward(doc, abc, 2)), 'null');

    // Empty matches are rejected, not looped on.
    final star = compileQuery('z*', regex: true, caseSensitive: true);
    expect('empty match rejected', fmt(await searchForward(doc, star, 0)), 'null');

    // Capture groups ride along for replacement expansion.
    final grp = compileQuery(r'(f)(oo)', regex: true, caseSensitive: true);
    final gm = await searchForward(doc, grp, 0);
    expect('capture groups', gm?.groups.join('|'), 'foo|f|oo');
    await doc.close();
  }

  // ── replacement expansion (pure) ──
  {
    const g = ['foo', 'f', 'oo'];
    expect(
      'replacement expands \$1\$2',
      expandReplacement(r'[$1-$2]', g, regex: true),
      '[f-oo]',
    );
    expect('replacement expands \$0', expandReplacement(r'<$0>', g, regex: true), '<foo>');
    expect('\$\$ escape', expandReplacement(r'$$1', g, regex: true), r'$1');
    expect('missing group = empty string', expandReplacement(r'a$9b', g, regex: true), 'ab');
    expect('literal mode does not expand', expandReplacement(r'a$1b', g, regex: false), r'a$1b');
  }

  // ── chunk boundary: match straddling the 1MB window edge ──
  {
    final path = '${dir.path}${Platform.pathSeparator}big.txt';
    final pad = 'a' * (searchChunk - 3); // NEEDLE starts 3 bytes before edge
    await File(path).writeAsString('${pad}NEEDLE${'b' * 1000}NEEDLE');
    final doc = await Document.open(path);
    final re = compileQuery('NEEDLE', regex: false, caseSensitive: true);
    final first = searchChunk - 3;
    expect(
      'match straddling the chunk boundary',
      fmt(await searchForward(doc, re, 0)),
      '$first-${first + 6}',
    );
    final second = first + 6 + 1000;
    expect(
      'match in the overlap belongs to the next round (search after the first)',
      fmt(await searchForward(doc, re, first + 1)),
      '$second-${second + 6}',
    );
    expect(
      'backward finds the second',
      fmt(await searchBackward(doc, re, doc.length)),
      '$second-${second + 6}',
    );
    expect(
      'backward across the boundary finds the first',
      fmt(await searchBackward(doc, re, second)),
      '$first-${first + 6}',
    );
    await doc.close();
  }

  // ── collectMatches: scrollbar marks ──
  {
    final path = '${dir.path}${Platform.pathSeparator}marks.txt';
    await File(path).writeAsString('abc 中文 ABC\nfoo123 abc\n');
    final doc = await Document.open(path);

    final abc = compileQuery('abc', regex: false, caseSensitive: true);
    expect(
      'collectMatches: all literal matches',
      fmtMatches(await collectMatches(doc, abc)),
      '0-3,22-25',
    );

    final abcI = compileQuery('abc', regex: false, caseSensitive: false);
    expect(
      'collectMatches: case-insensitive',
      fmtMatches(await collectMatches(doc, abcI)),
      '0-3,11-14,22-25',
    );
    expect(
      'collectMatches: scope excludes outside',
      fmtMatches(await collectMatches(doc, abcI, from: 5, to: 20)),
      '11-14',
    );
    expect(
      'collectMatches: maxMatches cap',
      fmtMatches(await collectMatches(doc, abcI, maxMatches: 2)),
      '0-3,11-14',
    );

    final grp = compileQuery(r'(f)(oo)', regex: true, caseSensitive: true);
    final gm = await collectMatches(doc, grp);
    expect('collectMatches: capture groups', gm.single.groups.join('|'), 'foo|f|oo');
    await doc.close();
  }

  // ── collectMatches: chunk boundary ──
  {
    final path = '${dir.path}${Platform.pathSeparator}marks_big.txt';
    final pad = 'a' * (searchChunk - 3);
    await File(path).writeAsString('${pad}NEEDLE${'b' * 1000}NEEDLE');
    final doc = await Document.open(path);
    final re = compileQuery('NEEDLE', regex: false, caseSensitive: true);
    final first = searchChunk - 3;
    final second = first + 6 + 1000;
    expect(
      'collectMatches: chunk boundary',
      fmtMatches(await collectMatches(doc, re)),
      '$first-${first + 6},$second-${second + 6}',
    );
    expect(
      'collectMatches: scope stops before to',
      fmtMatches(await collectMatches(doc, re, to: second)),
      '$first-${first + 6}',
    );
    await doc.close();
  }

  // ── hex byte patterns: parsing ──
  {
    String p(String s) {
      try {
        return parseHexPattern(s).map((b) => b?.toString() ?? '?').join(',');
      } on FormatException {
        return 'ERR';
      }
    }

    expect('space separated', p('FF 00 A1'), '255,0,161');
    expect('run together', p('ff00a1'), '255,0,161');
    expect('0x prefix + commas', p('0xFF,0x00 0xa1'), '255,0,161');
    expect('?? wildcard', p('FF ?? A1'), '255,?,161');
    expect('run together with ??', p('FF??A1'), '255,?,161');
    expect('single hex digit = one byte', p('F 0'), '15,0');
    expect('odd digit count is an error', p('FF0'), 'ERR');
    expect('non-hex is an error', p('GG'), 'ERR');
    expect('half wildcard is an error', p('?F'), 'ERR');
    expect('blank -> empty pattern', p('   '), '');
    expect('formatHexBytes', formatHexBytes([255, 0, 161]), 'FF 00 A1');

    expect('offset: decimal', parseOffsetInput('1234'), 1234);
    expect('offset: 0x', parseOffsetInput('0x1F'), 31);
    expect('offset: h suffix', parseOffsetInput('1fh'), 31);
    expect('offset: negative rejected', parseOffsetInput('-5'), null);
    expect('offset: garbage rejected', parseOffsetInput('12z'), null);
    expect('offset: bare 0x rejected', parseOffsetInput('0x'), null);
  }

  // ── hex byte patterns: search ──
  {
    final path = '${dir.path}${Platform.pathSeparator}bytes.bin';
    // 00 FF 00 A1 | 10 11 | FF 00 A1 | FF FF 00 A1
    await File(path).writeAsBytes([
      0x00,
      0xFF,
      0x00,
      0xA1,
      0x10,
      0x11,
      0xFF,
      0x00,
      0xA1,
      0xFF,
      0xFF,
      0x00,
      0xA1,
    ]);
    final doc = await Document.open(path);
    final pat = parseHexPattern('FF 00 A1');
    expect('byte sequence first', fmt(await searchBytesForward(doc, pat, 0)), '1-4');
    expect('from 2 -> second', fmt(await searchBytesForward(doc, pat, 2)), '6-9');
    expect(
      'third (extra FF before it)',
      fmt(await searchBytesForward(doc, pat, 7)),
      '10-13',
    );
    expect('nothing after', fmt(await searchBytesForward(doc, pat, 11)), 'null');
    expect(
      'backward (from EOF)',
      fmt(await searchBytesBackward(doc, pat, doc.length)),
      '10-13',
    );
    expect('backward (before boundary)', fmt(await searchBytesBackward(doc, pat, 10)), '6-9');
    expect(
      'backward (end exactly equals before)',
      fmt(await searchBytesBackward(doc, pat, 9)),
      '6-9',
    );
    expect('backward nothing earlier', fmt(await searchBytesBackward(doc, pat, 3)), 'null');
    final wild = parseHexPattern('FF ?? A1');
    expect('wildcard byte', fmt(await searchBytesForward(doc, wild, 0)), '1-4');
    final wild2 = parseHexPattern('10 ?? FF');
    expect('wildcard byte (across values)', fmt(await searchBytesForward(doc, wild2, 0)), '4-7');
    expect(
      'empty pattern does not match',
      fmt(await searchBytesForward(doc, const [], 0)),
      'null',
    );
    expect(
      'single byte 0x00 first',
      fmt(await searchBytesForward(doc, parseHexPattern('00'), 0)),
      '0-1',
    );
    await doc.close();
  }

  // ── long matches across the window edge (the old ">64KB can be missed" limit) ──
  {
    final path = '${dir.path}${Platform.pathSeparator}long.txt';
    final needle = 'N' * (100 << 10); // 100KB: longer than the lookahead
    final before = searchChunk - (50 << 10); // straddles the edge by 50KB
    await File(
      path,
    ).writeAsString('${'a' * before}$needle\n${'b' * 10}${needle}Z');
    final doc = await Document.open(path);
    final n = needle.length;
    final second = before + n + 1 + 10;
    // (A literal this long cannot even compile — Dart's RegExp rejects it —
    // so long matches only arise from regexes; the pattern stays short.)
    // A regex whose match is long must come back whole, not cut at the window.
    final re = compileQuery('N+', regex: true, caseSensitive: true);
    expect(
      'long regex match across the window edge not truncated',
      fmt(await searchForward(doc, re, 0)),
      '$before-${before + n}',
    );
    expect(
      'long regex match backward not truncated',
      fmt(await searchBackward(doc, re, doc.length)),
      '$second-${second + n}',
    );
    expect(
      'regex backward across the edge',
      fmt(await searchBackward(doc, re, second)),
      '$before-${before + n}',
    );
    // Ends on both sides of the fixed 1MB edge, on one line.
    final re2 = compileQuery('a{5}N{10}', regex: true, caseSensitive: true);
    expect(
      'in-line regex across the edge',
      fmt(await searchForward(doc, re2, before - 1000)),
      '${before - 5}-${before + 10}',
    );
    await doc.close();
  }
  // ── a line longer than the lookahead straddling the edge: the cut moves to its end ──
  {
    final path = '${dir.path}${Platform.pathSeparator}longline.txt';
    final start = searchChunk - 100;
    final mid =
        'y' *
        (70 << 10); // bar sits 70KB past the edge, beyond the 64KB lookahead
    await File(
      path,
    ).writeAsString('${'x' * start}foo${mid}bar\ntail foo bar\n');
    final doc = await Document.open(path);
    final re = compileQuery('foo.*bar', regex: true, caseSensitive: true);
    final end = start + 3 + mid.length + 3;
    expect(
      'in-line regex across the window edge (bar beyond the lookahead)',
      fmt(await searchForward(doc, re, 0)),
      '$start-$end',
    );
    expect(
      'next one on the tail line',
      fmt(await searchForward(doc, re, end)),
      '${end + 1 + 5}-${end + 1 + 12}',
    );
    expect(
      'backward: tail line first',
      fmt(await searchBackward(doc, re, doc.length)),
      '${end + 1 + 5}-${end + 1 + 12}',
    );
    expect(
      'backward: the one across the edge',
      fmt(await searchBackward(doc, re, end + 1)),
      '$start-$end',
    );
    await doc.close();
  }
  // ── byte pattern longer than the lookahead ──
  {
    final path = '${dir.path}${Platform.pathSeparator}longbytes.bin';
    final pat = List<int?>.filled(100 << 10, 0x5A);
    final before = searchChunk - (50 << 10);
    final f = File(path).openWrite();
    f.add(List.filled(before, 0x41));
    f.add(List.filled(100 << 10, 0x5A));
    f.add(List.filled(10, 0x42));
    await f.close();
    final doc = await Document.open(path);
    expect(
      '100KB byte match across the window edge',
      fmt(await searchBytesForward(doc, pat, 0)),
      '$before-${before + (100 << 10)}',
    );
    expect(
      'backward 100KB byte match',
      fmt(await searchBytesBackward(doc, pat, doc.length)),
      '$before-${before + (100 << 10)}',
    );
    await doc.close();
  }
  // ── hex byte search: chunk boundary ──
  {
    final path = '${dir.path}${Platform.pathSeparator}bigbytes.bin';
    final f = File(path).openWrite();
    f.add(List.filled(searchChunk - 3, 0x41));
    f.add([0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02]); // straddles the window edge
    f.add(List.filled(1000, 0x42));
    f.add([0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02]);
    await f.close();
    final doc = await Document.open(path);
    final pat = parseHexPattern('DE AD BE EF 01 02');
    final first = searchChunk - 3;
    expect(
      'byte match straddling the chunk boundary',
      fmt(await searchBytesForward(doc, pat, 0)),
      '$first-${first + 6}',
    );
    final second = first + 6 + 1000;
    expect(
      'match in the overlap belongs to the next round',
      fmt(await searchBytesForward(doc, pat, first + 1)),
      '$second-${second + 6}',
    );
    expect(
      'backward finds the second',
      fmt(await searchBytesBackward(doc, pat, doc.length)),
      '$second-${second + 6}',
    );
    expect(
      'backward across the boundary finds the first',
      fmt(await searchBytesBackward(doc, pat, second)),
      '$first-${first + 6}',
    );
    await doc.close();
  }

  await dir.delete(recursive: true);
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exitCode = 1;
}
