// Headless test for the status-bar caret column: dart run tool/caret_column_test.dart

import 'package:madedit2/editor/caret_column.dart';

var _pass = 0, _fail = 0;

void check(String name, Object? got, Object? want) {
  if (got == want) {
    _pass++;
    print('  ✓ $name');
  } else {
    _fail++;
    print('  ✗ $name: got $got, want $want');
  }
}

void main() {
  check('empty line, start', charColumn('', 0, 4), 1);
  check('ascii: index 3 → col 4', charColumn('abcdef', 3, 4), 4);
  check('end of line', charColumn('abcdef', 6, 4), 7);
  check('index past end clamps', charColumn('abc', 10, 4), 4);
  check('negative index clamps', charColumn('abc', -1, 4), 1);

  // Tabs advance to the next stop (tabSize 4): "\tx" → x is at col 5.
  check('leading tab', charColumn('\tx', 1, 4), 5);
  check('tab after 2 chars → col 5', charColumn('ab\tx', 3, 4), 5);
  check('tab exactly at a stop', charColumn('abcd\tx', 5, 4), 9);
  check('two tabs', charColumn('\t\tx', 2, 4), 9);
  check('tabSize 8', charColumn('a\tx', 2, 8), 9);
  check('tabSize 0 treated as 1', charColumn('\tx', 1, 0), 2);

  // Code points count one regardless of width.
  check('CJK counts 1 each', charColumn('中文字x', 3, 4), 4);
  check('tab after CJK: stop by chars, not cells', charColumn('中文\tx', 3, 4), 5);
  check('surrogate pair counts 1', charColumn('😀x', 2, 4), 2);
  check('index inside a pair → still that char', charColumn('😀x', 1, 4), 1);
  check('mixed', charColumn('a😀\tb', 4, 4), 5);

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
