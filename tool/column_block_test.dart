// Headless tests for the pure column (block) selection functions:
//   dart run tool/column_block_test.dart
//
// The same math serves highlight painting, copying and block editing, so the
// column<->char<->byte conversions, per-line slice clamping and edit order
// (must be bottom-up) all have to be right.

import 'dart:io';

import 'package:madedit2/editor/column_block.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── Corners -> top/bottom/left/right ──
  const b = ColumnBlock(anchorLine: 100, anchorCol: 8, caretLine: 10, caretCol: 3);
  expect('top/bottom ignore which corner is the anchor', '${b.topLine},${b.bottomLine}', '10,100');
  expect('left/right ignore which corner is the anchor', '${b.leftCol},${b.rightCol}', '3,8');
  expect('multi-line', b.multiLine, true);
  expect('has width', b.hasWidth, true);
  expect('single point = empty', const ColumnBlock.at(5, 2).isEmpty, true);
  expect('zero-width on one line has no width', const ColumnBlock.at(5, 2).hasWidth, false);
  expect(
    'zero-width but multi-line -> not empty (typing inserts into every line)',
    const ColumnBlock(anchorLine: 0, anchorCol: 2, caretLine: 9, caretCol: 2).isEmpty,
    false,
  );
  expect('withCaret moves only the caret corner', b.withCaret(20, 1).toString(), 'ColumnBlock(100:8 → 20:1)');
  expect('line inside block (top bound)', b.coversLine(10), true);
  expect('line inside block (bottom bound)', b.coversLine(100), true);
  expect('line outside block', b.coversLine(101), false);

  // ── Display width (wide chars count 2 columns) ──
  expect('ASCII is 1 column', runeWidth('a'.runes.first), 1);
  expect('CJK is 2 columns', runeWidth('中'.runes.first), 2);
  expect('Japanese kana 2 columns', runeWidth('あ'.runes.first), 2);
  expect('Korean 2 columns', runeWidth('한'.runes.first), 2);
  expect('full-width punctuation 2 columns', runeWidth('，'.runes.first), 2);
  expect('emoji 2 columns', runeWidth('🎉'.runes.first), 2);
  expect('half-width katakana 1 column', runeWidth('ｱ'.runes.first), 1);
  expect('accented Latin 1 column', runeWidth('é'.runes.first), 1);

  // ── Column <-> UTF-16 <-> byte ──
  // Tabs advance to the next tab stop (tabSize 4): "a\tb" → a=0, tab=1..3, b=4.
  expect('tab: column count includes expansion', columnCount('a\tb', tabSize: 4), 5);
  expect('tab: default tabSize 1 keeps old behavior', columnCount('a\tb'), 3);
  expect('tab: column 4 = b', charIndexForColumn('a\tb', 4, tabSize: 4), 2);
  expect('tab: column 2 inside tab -> snap left', charIndexForColumn('a\tb', 2, tabSize: 4), 1);
  expect('tab: column 2 inside tab -> snap right', charIndexForColumn('a\tb', 2, roundUp: true, tabSize: 4), 2);
  expect('tab: index -> column', columnForCharIndex('\t\tx', 2, tabSize: 4), 8);
  expect('tab: leading tab alignment', columnForCharIndex('ab\tc', 3, tabSize: 4), 4);
  {
    // Block columns 4..6 over "a\tbcd": with tabSize 4 the tab spans cols
    // 1..3 so 4..6 = "bc"; with tabSize 1 the tab is one column and 4..6
    // starts at "d" (the line's last column).
    final blk = ColumnBlock(anchorLine: 0, anchorCol: 4, caretLine: 0, caretCol: 6);
    final s = sliceLine(blk, 0, 'a\tbcd', tabSize: 4)!;
    expect('tab: slice follows tab stops', 'a\tbcd'.substring(s.startChar, s.endChar), 'bc');
    final s1 = sliceLine(blk, 0, 'a\tbcd')!;
    expect('tab: slice differs with tabSize 1', 'a\tbcd'.substring(s1.startChar, s1.endChar), 'd');
  }
  expect('ASCII: column = char index', charIndexForColumn('abcdef', 3), 3);
  expect('column past line length -> clamps to line end', charIndexForColumn('abc', 99), 3);
  expect('negative column -> 0', charIndexForColumn('abc', -1), 0);
  expect('CJK: column 2 = second char', charIndexForColumn('中文字', 2), 1);
  expect('CJK: column 4 = third char', charIndexForColumn('中文字', 4), 2);
  expect('column inside wide char: snap left (never split a char)', charIndexForColumn('中文字', 3), 1);
  expect('column inside wide char: roundUp snaps right', charIndexForColumn('中文字', 3, roundUp: true), 2);
  expect('roundUp has no effect on a boundary', charIndexForColumn('中文字', 4, roundUp: true), 2);
  expect('emoji takes 2 columns and 2 code units', charIndexForColumn('a🎉b', 3), 3);
  expect('inside emoji snaps left', charIndexForColumn('a🎉b', 2), 1);
  expect('inside emoji roundUp', charIndexForColumn('a🎉b', 2, roundUp: true), 3);
  expect('reverse: code unit -> column', columnForCharIndex('a🎉b', 3), 3);
  expect('reverse: line end', columnForCharIndex('a🎉b', 4), 4);
  expect('column count (emoji counts 2)', columnCount('a🎉b'), 4);
  expect('column count (CJK)', columnCount('中文字'), 6);
  expect('column count of mixed CJK/ASCII', columnCount('ab中c'), 5);
  expect('CJK: column 2 = 3 bytes', byteOffsetOfColumn('中文字', 2), 3);
  expect('emoji: crossing it is 4 bytes', byteOffsetOfColumn('🎉x', 2), 4);
  expect('byte offset clamped to line end', byteOffsetOfColumn('abc', 99), 3);

  // ── Per-line slices ──
  const blk = ColumnBlock(anchorLine: 0, anchorCol: 2, caretLine: 40, caretCol: 5);
  expect('slice (char/byte coordinates)', sliceLine(blk, 0, 'abcdefgh').toString(), '2-5/2-5');
  expect('outside block lines -> null', sliceLine(blk, 41, 'abcdefgh'), null);
  expect('short line slices only to line end', sliceLine(blk, 10, 'abcd').toString(), '2-4/2-4');
  expect('shorter than left edge -> empty slice at line end', sliceLine(blk, 10, 'a').toString(), '1-1/1-1');
  expect('empty slice is recognizable', sliceLine(blk, 10, 'a')!.isEmpty, true);
  expect('CJK line: right edge inside wide char -> whole char included', sliceLine(blk, 10, '中文字典啊').toString(), '1-3/3-9');

  // ── Copied text ──
  final lines = ['abcdefgh', '中文字典啊', 'xy', ''];
  final starts = [0, 10, 30, 40];
  expect(
    'each line contributes its own slice',
    blockSliceTexts(blk, lines, starts).join('|'),
    'cde|文字||',
  );
  expect(
    'covers only some lines',
    blockSliceTexts(
      const ColumnBlock(anchorLine: 10, anchorCol: 0, caretLine: 30, caretCol: 2),
      lines,
      starts,
    ).join('|'),
    '中|xy',
  );

  // ── Block edits: order must be bottom-up ──
  final del = blockEdits(blk, lines, starts);
  expect('skips lines with nothing to delete (xy / empty)', del.length, 2);
  expect('bottom-up (decreasing offsets)', del.map((e) => e.start).join(','), '13,2');
  expect('first edit is the bottom line (CJK line in byte coordinates)', del.first.toString(), 'BlockEdit(13-19,"")');
  expect('last edit is the top line', del.last.toString(), 'BlockEdit(2-5,"")');

  final ins = blockEdits(blk, lines, starts, insert: 'Z');
  expect('insert: one edit per line (incl. empty)', ins.length, 4);
  expect('insert is also bottom-up', ins.map((e) => e.start).join(','), '40,32,13,2');
  expect('empty line inserts at line start', ins.first.toString(), 'BlockEdit(40-40,"Z")');
  expect('short line inserts at line end (no padding)', ins[1].toString(), 'BlockEdit(32-32,"Z")');
  expect('line with content = replace slice', ins.last.toString(), 'BlockEdit(2-5,"Z")');

  final zeroWidth = blockEdits(
    const ColumnBlock(anchorLine: 0, anchorCol: 1, caretLine: 10, caretCol: 1),
    lines,
    starts,
  );
  expect('zero-width with nothing to insert -> no edits', zeroWidth.isEmpty, true);
  expect(
    'zero-width with insert -> one edit per line (column 1 inside the wide char -> snap left, insert at line start)',
    blockEdits(
      const ColumnBlock(anchorLine: 0, anchorCol: 1, caretLine: 10, caretCol: 1),
      lines,
      starts,
      insert: 'Z',
    ).map((e) => '${e.start}').join(','),
    '10,1',
  );

  // ── Line-start shifts after edits (for caret placement / continued typing) ──
  expect('each edit remembers its line (line start, not edit position)', ins.map((e) => e.lineStart).join(','), '40,30,10,0');
  expect('insert 1 byte -> delta +1', ins.last.delta, 1 - 3); // replaces the 3-byte 'cde'
  expect('deletion delta is negative', del.first.delta, -6); // 2 CJK chars = 6 bytes
  expect('top line unaffected', shiftedLineStart(ins, 0), 0);
  expect(
    'line 2 shifted by the line above (-2)',
    shiftedLineStart(ins, 10),
    8,
  );
  expect('line 3 accumulates the two deltas above (-2-5)', shiftedLineStart(ins, 30), 23);
  expect('pure deletion also computes', shiftedLineStart(del, 10), 7);
  expect('no edits -> unchanged', shiftedLineStart(const [], 42), 42);

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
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
