// Headless tests for the pure soft-wrap functions:
//   dart run tool/soft_wrap_test.dart
//
// The same math serves painting, caret, hit-testing and scrolling, so the cut
// points, byte offsets and syntax span slicing must all agree.

import 'dart:io';

import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/soft_wrap.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── Cut points ──
  expect('short line not cut', wrapBoundaries('hello', 10).join(','), '0,5');
  expect('exactly at limit not cut', wrapBoundaries('abcde', 5).join(','), '0,5');
  expect('over the limit is cut', wrapBoundaries('abcdefghij', 4).join(','), '0,4,8,10');
  expect('columns<=0 means no wrap', wrapBoundaries('abcdefghij', 0).join(','), '0,10');
  expect('empty line', wrapBoundaries('', 4).join(','), '0,0');

  // An emoji (surrogate pair) must not be split in half.
  final emoji = '${'a' * 3}🎉${'b' * 3}'; // a a a 🎉(2 code unit) b b b
  final cuts = wrapBoundaries(emoji, 4);
  // 8 code units: the first cut would be at 4, inside the pair -> backs off to 3;
  // the last boundary is the line length 8.
  expect('no cut inside a surrogate pair', cuts.join(','), '0,3,7,8');
  for (final c in cuts) {
    if (c > 0 && c < emoji.length) {
      final u = emoji.codeUnitAt(c);
      expect('cut $c is not a low surrogate', !(u >= 0xDC00 && u < 0xE000), true);
    }
  }

  // ── Byte offsets ──
  expect('ASCII: char count = byte count', byteOffsetOfChar('abcdef', 3), 3);
  expect('CJK: 3 bytes per char', byteOffsetOfChar('中文字', 2), 6);
  expect('emoji: 4 bytes per char', byteOffsetOfChar('🎉x', 2), 4);
  expect('0 -> 0', byteOffsetOfChar('中文', 0), 0);

  // ── Window expansion ──
  final lines = ['aaaaaaaa', 'bb', '中中中中'];
  final offsets = [0, 9, 12]; // 'aaaaaaaa\n' = 9 bytes, 'bb\n' = 3
  final rows = wrapWindow(lines, offsets, 3);
  expect('row count after expansion', rows.length, 3 + 1 + 2); // 8/3 -> 3 rows, 2 -> 1 row, 4 chars/3 -> 2 rows
  expect('first row text', rows[0].text, 'aaa');
  expect('second row byte offset', rows[1].offset, 3);
  expect('second row is not a line-start row', rows[1].isFirst, false);
  expect('third row is the last row of its line', rows[2].isLast, true);
  expect('third row text (remaining 2 chars)', rows[2].text, 'aa');
  expect('next line is isFirst again', rows[3].isFirst, true);
  expect('next line offset', rows[3].offset, 9);
  expect('CJK line second row offset (3 chars x 3 bytes)', rows[5].offset, 12 + 9);
  expect('CJK line second row text', rows[5].text, '中');
  expect('each row remembers its logical line', '${rows[2].lineIndex}${rows[3].lineIndex}', '01');

  final noWrap = wrapWindow(lines, offsets, 0);
  expect('wrap off -> one row per line', noWrap.length, 3);
  expect(
    'wrap off: isFirst and isLast both true',
    '${noWrap[0].isFirst}${noWrap[0].isLast}',
    'truetrue',
  );

  // ── Span slicing ──
  const spans = [HlSpan(0, 4, Hl.keyword), HlSpan(6, 10, Hl.string)];
  expect('span inside row shifts to row coordinates', _fmt(sliceSpans(spans, 0, 5)), '0-4:1');
  expect('span straddling rows is clipped', _fmt(sliceSpans(spans, 3, 8)), '0-1:1 3-5:2');
  expect('span outside row is dropped', _fmt(sliceSpans(spans, 10, 20)), '');
  expect('no spans', _fmt(sliceSpans(null, 0, 5)), '');

  // ── "Previous cut point" for scrolling back ──
  expect('inside a row -> back to that row start', wrapStartAtOrBefore('abcdefghij', 4, 6), 4);
  expect('exactly on a cut', wrapStartAtOrBefore('abcdefghij', 4, 8), 8);
  expect('inside first row -> 0', wrapStartAtOrBefore('abcdefghij', 4, 2), 0);
  expect('previous cut', wrapStartBefore('abcdefghij', 4, 8), 4);
  expect('first row has no previous cut', wrapStartBefore('abcdefghij', 4, 3), -1);
  expect('previous cut at line end', wrapStartBefore('abcdefghij', 4, 10), 8);

  // ── Next row start (core of wheel scrolling down; a mistake gets it stuck) ──
  List<int> by4(String t) => wrapBoundaries(t, 4);
  expect('row full -> next wrap point in same line', nextRowCharOffset('abcdefgh', by4), 4);
  expect('row reaches line end -> skip newline to next line', nextRowCharOffset('abc\nxyz', by4), 4);
  expect('line exactly one row -> still skip newline', nextRowCharOffset('abcd\nxyz', by4), 5);
  expect('empty line must not stay in place', nextRowCharOffset('\nabc', by4), 1);
  expect('consecutive empty lines', nextRowCharOffset('\n\n', by4), 1);
  expect('no newline (end of overlong line) -> null, defer to line navigation', nextRowCharOffset('abc', by4), null);
  expect('empty string (EOF) -> null', nextRowCharOffset('', by4), null);
  expect(
    'wrap off: whole line is one row',
    nextRowCharOffset('abcdefgh\nx', (t) => wrapBoundaries(t, 0)),
    9,
  );

  // ── Previous row start (wheel scrolling up; one formula serves both cases) ──
  expect('last row of prefix = previous row start', lastRowCharStart('abcdefgh', by4), 4);
  expect('prefix is one row -> back to line start', lastRowCharStart('abcd', by4), 0);
  expect('prefix shorter than a row -> line start', lastRowCharStart('ab', by4), 0);
  expect('empty prefix (already at line start) -> 0', lastRowCharStart('', by4), 0);
  expect('last row of whole line (10 chars / 4)', lastRowCharStart('abcdefghij', by4), 8);
  expect('exact multiple of rows', lastRowCharStart('abcdefghijkl', by4), 8);
  expect(
    'wrap off: whole line one row -> 0',
    lastRowCharStart('abcdefgh', (t) => wrapBoundaries(t, 0)),
    0,
  );
  expect('surrogate pair unaffected (never cut inside)', lastRowCharStart('aaa🎉bbb', by4), 7);

  // ── Row location for vertical movement: which row the caret is in, target row by goal column ──
  {
    final cuts = wrapBoundaries('abcdefghij', 4); // [0,4,8,10]
    expect('row index: line start', rowIndexOfChar(cuts, 0), 0);
    expect('row index: middle of first row', rowIndexOfChar(cuts, 3), 0);
    expect('row index: exactly on cut = next row start', rowIndexOfChar(cuts, 4), 1);
    expect('row index: last row', rowIndexOfChar(cuts, 9), 2);
    expect('row index: line end', rowIndexOfChar(cuts, 10), 2);
    expect('row index: no wrap has one row', rowIndexOfChar([0, 10], 7), 0);
    expect('goal column lands in second row', charInRowForColumn('abcdefghij', cuts, 1, 2), 6);
    expect(
      'non-last row goal column overflow -> stop one char before cut',
      charInRowForColumn('abcdefghij', cuts, 1, 9),
      7,
    );
    expect('last row goal column overflow -> stop at line end', charInRowForColumn('abcdefghij', cuts, 2, 9), 10);
    expect('last row goal column 0 -> row start', charInRowForColumn('abcdefghij', cuts, 2, 0), 8);
    final emoji = wrapBoundaries('ab🎉cd', 4); // [0,4,6] (🎉 takes 2 code units)
    expect('non-last row ending in surrogate pair -> stop before the pair', charInRowForColumn('ab🎉cd', emoji, 0, 9), 2);
    final wide = wrapBoundaries('中文字abc', 3); // [0,3,6]
    expect(
      'wide-char row: goal column 3 (display width) -> after 2nd char',
      charInRowForColumn('中文字abc', wide, 0, 3),
      1,
    );
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

String _fmt(List<HlSpan> spans) =>
    spans.map((s) => '${s.start}-${s.end}:${s.style}').join(' ');

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}
