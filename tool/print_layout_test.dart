// Headless test for the print row layout: dart run tool/print_layout_test.dart

import 'package:madedit2/editor/column_block.dart' show runeWidth;
import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/print_layout.dart';

var _pass = 0, _fail = 0;

void check(String name, Object? got, Object? want) {
  final ok = got.toString() == want.toString();
  if (ok) {
    _pass++;
    print('  ✓ $name');
  } else {
    _fail++;
    print('  ✗ $name: got $got, want $want');
  }
}

String rows(List<PrintRow> r) =>
    r.map((x) => '${x.line}${x.first ? '*' : ''}:${x.text}').join('|');

// A 2:1 monospace stand-in: 1 unit per cell, CJK = 2.
double cells(int rune) => runeWidth(rune).toDouble();

void main() {
  // rowBounds
  check('ascii fits', rowBounds('abc', 10, cells), [(0, 3)]);
  check('ascii cut at 4', rowBounds('abcdefgh', 4, cells), [(0, 4), (4, 8)]);
  check('exact multiple → no empty tail', rowBounds('abcd', 4, cells), [(0, 4)]);
  check('empty', rowBounds('', 4, cells), [(0, 0)]);
  check('CJK is 2 cells', rowBounds('中文字', 4, cells), [(0, 2), (2, 3)]);
  check('wide char straddling edge moves whole', rowBounds('abc中', 4, cells), [
    (0, 3),
    (3, 4),
  ]);
  check('surrogate pair kept together', rowBounds('a😀b', 2, cells), [
    (0, 1),
    (1, 3),
    (3, 4),
  ]);
  check('one wide char on 1 column still advances', rowBounds('中文', 1, cells), [
    (0, 1),
    (1, 2),
  ]);
  // Proportional widths: 'i' narrow, 'W' wide.
  double prop(int r) => r == 0x69 ? 0.3 : (r == 0x57 ? 1.0 : 0.6);
  // 4×0.3 = 1.2, +W = 2.2 > 2.0 → cut; then W+W = 2.0 fits exactly.
  check('proportional widths accumulate', rowBounds('iiiiWW', 2.0, prop), [
    (0, 4),
    (4, 6),
  ]);

  // layoutPrintRows
  final r1 = layoutPrintRows(
    ['a\tb', '', 'xxxxxxxx'],
    null,
    tabSize: 4,
    maxWidth: 4,
    wrap: true,
    advance: cells,
  );
  // 'a\tb' expands to 'a   b' (5 cells) → wraps at 4: 'a   ' + 'b'.
  check('tab expanded, empty line one row, wrap', rows(r1), '0*:a   |0:b|1*:|2*:xxxx|2:xxxx');

  final r2 = layoutPrintRows(
    ['xxxxxxxx'],
    null,
    tabSize: 4,
    maxWidth: 4,
    wrap: false,
    advance: cells,
  );
  check('no wrap → single row', rows(r2), '0*:xxxxxxxx');

  // Spans go through the tab expansion and get sliced per row.
  final r3 = layoutPrintRows(
    ['\tif x'],
    [
      [const HlSpan(1, 3, 7)], // "if" in original indices
    ],
    tabSize: 4,
    maxWidth: 5,
    wrap: true,
    advance: cells,
  );
  // "\tif x" → "    if x" (8 cells): rows "    i" and "f x".
  check('spans remapped then sliced (row 0)', r3[0].spans.map((s) => (s.start, s.end, s.style)).toList(), [(4, 5, 7)]);
  check('spans remapped then sliced (row 1)', r3[1].spans.map((s) => (s.start, s.end, s.style)).toList(), [(0, 1, 7)]);

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
