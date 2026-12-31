// Headless test for offsetBeforeSplices (window_splice.dart):
//   dart run tool/window_splice_test.dart

import 'dart:io';

import 'package:madedit2/editor/window_splice.dart';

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

void main() {
  // "abc\n" caret at the line end (3); typing 'x' inserts 1 byte at 3 and
  // the caret is 4 = the NEXT line's start in the old window. Mapped back
  // it is 3: the old line end, where the caret visually belongs.
  expect('typing at line end: new caret maps back to old line end', offsetBeforeSplices(4, [(3, 1)]), 3);
  expect('three chars (three splices)', offsetBeforeSplices(6, [(3, 1), (4, 1), (5, 1)]), 3);
  expect('single multi-byte insert', offsetBeforeSplices(7, [(3, 4)]), 3);
  // Offsets before the edit are untouched; inside the inserted text park at
  // the insertion point.
  expect('before edit point unchanged', offsetBeforeSplices(2, [(3, 4)]), 2);
  expect('inside inserted text -> insert point', offsetBeforeSplices(5, [(3, 4)]), 3);
  // Backspace at 4 removed 1 byte at 3: the caret 3 maps to 4 (after the
  // byte the old window still shows), never onto another row.
  expect('caret after delete maps past deleted bytes', offsetBeforeSplices(3, [(3, -1)]), 4);
  expect('before delete point unchanged', offsetBeforeSplices(1, [(3, -1)]), 1);
  // Mixed history applies newest first: insert 2 at 10, then delete 1 at 5.
  expect('mixed: insert then delete', offsetBeforeSplices(12, [(10, 2), (5, -1)]), 11);
  expect('no splices = same value', offsetBeforeSplices(9, const []), 9);

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}
