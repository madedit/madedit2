// Headless test for the line operations (lib/editor/line_ops.dart):
//   dart run tool/line_ops_test.dart

import 'dart:io';

import 'package:madedit2/editor/line_ops.dart';

var _pass = 0, _fail = 0;

void main() {
  String op(String name, String text, [String nl = '\n']) =>
      applyLineOp(name, text, nl) ?? 'NULL';

  expect('sortAsc', op('sortAsc', 'b\na\nc\n'), 'a\nb\nc\n');
  expect('sortDesc', op('sortDesc', 'b\na\nc'), 'c\nb\na');
  expect('sort keeps trailing newline', op('sortAsc', 'b\na\n'), 'a\nb\n');
  expect('sort without trailing newline', op('sortAsc', 'b\na'), 'a\nb');
  expect('dedupe keeps first occurrence', op('dedupeLines', 'a\nb\na\nc\nb\n'), 'a\nb\nc\n');
  expect(
    'removeEmpty (whitespace-only counts as empty)',
    op('removeEmptyLines', 'a\n\n  \nb\n'),
    'a\nb\n',
  );
  expect('trimTrailing', op('trimTrailing', 'a  \nb\t\n c \n'), 'a\nb\n c\n');
  expect('reverse', op('reverseLines', '1\n2\n3\n'), '3\n2\n1\n');
  expect('join: trims seams, empty lines vanish', op('joinLines', '  a  \n\n b\nc \n'), 'a b c\n');
  expect('join single line unchanged', op('joinLines', 'only'), 'only');
  expect('CRLF input: rejoined with document newline', op('sortAsc', 'b\r\na\r\n', '\r\n'), 'a\r\nb\r\n');
  expect(
    'CRLF input trim',
    op('trimTrailing', 'a \r\nb\r\n', '\r\n'),
    'a\r\nb\r\n',
  );
  expect('empty string', op('sortAsc', ''), '');
  expect('unknown op -> null', op('explode', 'x'), 'NULL');
  // Dart's toUpperCase maps é but keeps ß (no SpecialCasing) — documented.
  expect('upper (Unicode)', applyCaseOp('upper', 'straße é'), 'STRAßE É');
  expect('lower', applyCaseOp('lower', 'ÄbC'), 'äbc');
  expect('unknown case op -> null', applyCaseOp('x', 'a'), null);
  expect('splitLines trailing flag', splitLines('a\nb\n').$2, true);
  expect('splitLines no trailing', splitLines('a\nb').$2, false);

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
