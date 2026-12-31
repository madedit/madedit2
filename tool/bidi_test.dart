// Headless test for isRtlText (bidi.dart): first-strong-character rule.
//   dart run tool/bidi_test.dart

import 'dart:io';

import 'package:madedit2/editor/bidi.dart';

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
  expect('empty line LTR', isRtlText(''), false);
  expect('digits/punctuation only LTR', isRtlText('  123 (4) .'), false);
  expect('ASCII letters LTR', isRtlText('hello'), false);
  expect('Chinese LTR', isRtlText('中文'), false);
  expect('Arabic RTL', isRtlText('ابج'), true);
  expect('Hebrew RTL', isRtlText('שלום'), true);
  expect('Arabic after leading spaces and digits RTL', isRtlText('  12 مرحبا abc'), true);
  expect('leading ASCII letter beats later Arabic', isRtlText('a مرحبا'), false);
  expect('leading punctuation then Arabic RTL', isRtlText('(م)'), true);
  expect('Persian (Arabic block extension) RTL', isRtlText('پارسی'), true);
  expect('Syriac RTL', isRtlText('ܐܒ'), true);
  expect('Arabic presentation forms RTL', isRtlText('ﺳﻠ'), true);
  expect('BOM is not a strong char', isRtlText('﻿'), false);
  expect('emoji not strong; following English decides', isRtlText('\u{1F600} abc'), false);
  expect('Hebrew after emoji decides', isRtlText('\u{1F600} א'), true);
  expect('Greek LTR', isRtlText('αβ'), false);

  // strongDirection: three-valued, neutral-only lines return null.
  expect('strongDirection empty = null', strongDirection(''), null);
  expect('strongDirection digits/punct = null', strongDirection('123 -- (4)'), null);
  expect('strongDirection English = false', strongDirection('12 ab'), false);
  expect('strongDirection Arabic = true', strongDirection('12 مرحبا'), true);

  // detectRtlLayout: first line with a strong character decides.
  expect('empty head = LTR', detectRtlLayout(const []), false);
  expect('empty head = fallback (new file under RTL UI)', detectRtlLayout(const [], fallback: true), true);
  expect('digits only = fallback', detectRtlLayout(const ['123'], fallback: true), true);
  expect('English present ignores fallback', detectRtlLayout(const ['abc'], fallback: true), false);
  expect('head with digits only = LTR', detectRtlLayout(const ['123', '', '456']), false);
  expect(
    'neutral lines skipped, first strong line decides (RTL)',
    detectRtlLayout(const ['# 1', '', 'مرحبا', 'abc']),
    true,
  );
  expect(
    'neutral lines skipped, first strong line decides (LTR)',
    detectRtlLayout(const ['---', 'abc', 'مرحبا']),
    false,
  );
  expect(
    'leading English in a line beats Arabic',
    detectRtlLayout(const ['x مرحبا']),
    false,
  );
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}
