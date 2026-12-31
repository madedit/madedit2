// dart run tool/select_expand_test.dart

import 'package:madedit2/editor/select_expand.dart';

var _pass = 0, _fail = 0;

void check(String name, Object? got, Object? want) {
  if (got.toString() == want.toString()) {
    _pass++;
    print('  ✓ $name');
  } else {
    _fail++;
    print('  ✗ $name: got $got, want $want');
  }
}

void main() {
  const t = 'foo(bar[1, baz], qux)\nnext line';
  //         0123456789012345678901 2345678901
  // caret inside "baz" → word
  check('word at caret', expandedRange(t, 12, 12), (11, 14));
  // word → inner brackets [ ]
  check('word → inner []', expandedRange(t, 11, 14), (8, 14));
  check('inner [] → with brackets', expandedRange(t, 8, 14), (7, 15));
  check('[…] → inner ()', expandedRange(t, 7, 15), (4, 20));
  check('inner () → with ()', expandedRange(t, 4, 20), (3, 21));
  check('(…) → line', expandedRange(t, 3, 21), (0, 21));
  check('line → nothing larger inside text', expandedRange(t, 0, 21), null);

  // Caret between empty brackets: inner is empty (no growth) → outer.
  check('caret in "()"', expandedRange('x()y', 2, 2), (1, 3));
  // Caret at word end anchors on the word before it.
  check('caret at word end', expandedRange('ab cd', 2, 2), (0, 2));
  // Selection across a space is not a word → line.
  check('span over space → line', expandedRange('ab cd\nz', 1, 4), (0, 5));
  // CRLF line excludes the \r.
  check('CRLF line', expandedRange('ab\r\ncd', 0, 1), (0, 2));
  // Mismatched nesting: "(a]" has no [ pair; ( ) is found.
  check('kinds nest independently', enclosingPair('(a]b)', 1, 2), (0, 4));
  check('no enclosing pair', enclosingPair('abc', 1, 1), null);
  // CJK runs count as words.
  check('CJK word run', wordRangeAt('中文字 abc', 1, 1), (0, 3));
  check('word range on whitespace', wordRangeAt('a  b', 1, 1), (0, 1));

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
