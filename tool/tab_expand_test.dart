// Headless test for tab-stop expansion (lib/editor/tab_expand.dart):
//   dart run tool/tab_expand_test.dart

import 'dart:io';

import 'package:madedit2/editor/tab_expand.dart';

var _pass = 0, _fail = 0;

void main() {
  // No tabs: identity map.
  {
    final e = expandTabs('abc', 4);
    expect('no tab: text unchanged', e.display, 'abc');
    expect('no tab: identity map', e.map.join(','), '0,1,2,3');
    expect('no tab: end column', e.endColumn, 3);
  }
  // Tab at column 0 → 4 spaces; tab at column 2 → 2 spaces.
  {
    final e = expandTabs('\tab\tc', 4);
    expect('expand', e.display, '    ab  c');
    expect('map', e.map.join(','), '0,4,5,6,8,9');
    expect('end column', e.endColumn, 9);
  }
  // Start column from a wrapped prefix: a tab at column 3 reaches 4.
  {
    final e = expandTabs('\tx', 4, startColumn: 3);
    expect('start column 3 -> tab pads 1', e.display, ' x');
  }
  // Wide chars count 2 cells, so a tab after 中 (col 2) adds 2.
  {
    final e = expandTabs('中\tz', 4);
    expect('tab after wide char', e.display, '中  z');
    expect('wide char map', e.map.join(','), '0,1,3,4');
  }
  // Surrogate pair stays intact; both halves map to the same spot.
  {
    final e = expandTabs('\t🎉', 4);
    expect('surrogate pair expand', e.display, '    🎉');
    expect('surrogate pair map', e.map.join(','), '0,4,4,6');
  }
  // displayColumn shorthand.
  expect('displayColumn', displayColumn('a\tb', 8), 9);
  expect('displayColumn empty', displayColumn('', 8), 0);
  expect('tabSize 0 treated as 1', expandTabs('\ta', 0).display, ' a');

  // charForDisplay: inverse of the map, snapping inside a tab.
  {
    final e = expandTabs('\tab', 4); // map 0,4,5,6
    expect('display 0 → char 0', charForDisplay(e.map, 0), 0);
    expect('tab left half -> before tab', charForDisplay(e.map, 1), 0);
    expect('tab right half -> after tab', charForDisplay(e.map, 3), 1);
    expect('display 4 → char 1', charForDisplay(e.map, 4), 1);
    expect('display 5 → char 2', charForDisplay(e.map, 5), 2);
    expect('beyond -> line end', charForDisplay(e.map, 99), 3);
    final s = expandTabs('a🎉b', 4); // map 0,1,1,3,4
    expect('never returns middle of surrogate pair', charForDisplay(s.map, 2), 3);
    expect('surrogate pair start', charForDisplay(s.map, 1), 1);
  }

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
