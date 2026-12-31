// Headless test for the column editor (lib/editor/column_editor.dart):
//   dart run tool/column_editor_test.dart

import 'dart:io';

import 'package:madedit2/editor/column_editor.dart';

var _pass = 0, _fail = 0;

void main() {
  expect('text', columnTexts(const ColumnEditorSpec.text('ab'), 3).join(','), 'ab,ab,ab');
  expect(
    'decimal increment, width aligned (spaces)',
    columnTexts(const ColumnEditorSpec.number(initial: 8, step: 1), 4).join(','),
    ' 8, 9,10,11',
  );
  expect(
    'zero padding',
    columnTexts(const ColumnEditorSpec.number(initial: 1, step: 5, leadingZeros: true), 3).join(','),
    '01,06,11',
  );
  expect(
    'repeat',
    columnTexts(const ColumnEditorSpec.number(initial: 1, step: 1, repeat: 2), 5).join(','),
    '1,1,2,2,3',
  );
  expect(
    'hex uppercase',
    columnTexts(const ColumnEditorSpec.number(initial: 250, step: 3, radix: 16), 3).join(','),
    ' FA, FD,100',
  );
  expect(
    'negative zero padding',
    columnTexts(const ColumnEditorSpec.number(initial: -2, step: 1, leadingZeros: true), 4).join(','),
    '-2,-1,00,01',
  );
  expect('binary', columnTexts(const ColumnEditorSpec.number(initial: 5, radix: 2), 1).join(','), '101');
  expect('count 0', columnTexts(const ColumnEditorSpec.number(), 0).length, 0);
  expect('short line padded', padForColumn('ab', 5), '   ');
  expect('long enough not padded', padForColumn('abcdef', 5), '');
  expect('wide char counts 2 columns', padForColumn('中', 4), '  ');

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
