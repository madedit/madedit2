// Headless test for the multi-cursor bookkeeping (lib/editor/multi_cursor.dart):
//   dart run tool/multi_cursor_test.dart

import 'dart:io';

import 'package:madedit2/editor/multi_cursor.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── edit pass: highest first, processed ones shift ──
  {
    final p = Cursor(10);
    final all = [p, Cursor(30, anchor: 25), Cursor(50)];
    final order = editOrder(all);
    expect('higher offset first', order.map((c) => c.caret).join(','), '50,30,10');
    final done = <Cursor>[];
    // simulate: each cursor inserts 3 bytes at its caret
    for (final c in order) {
      c.caret += 3;
      shiftProcessed(done, 3);
      done.add(c);
    }
    expect('highest cursor shifted by the two later inserts', order[0].caret, 50 + 3 + 3 + 3);
    expect('middle cursor shifted once', order[1].caret, 30 + 3 + 3);
    expect('anchor shifted along', order[1].anchor, 25 + 3);
    expect('lowest cursor only its own shift', p.caret, 13);
    final extras = mergeExtras(all, p);
    expect(
      'extras ascending and excluding primary',
      extras.map((c) => c.caret).join(','),
      '36,59',
    );
  }

  // ── merge: cursors that collapsed together ──
  {
    final p = Cursor(5);
    final all = [Cursor(5), p, Cursor(9), Cursor(9)];
    final extras = mergeExtras(all, p);
    expect('same point merged', extras.map((c) => c.caret).join(','), '9');
  }

  // ── toggle ──
  {
    var ex = toggleCursor(const [], 0, 7);
    expect('add', ex.map((c) => c.caret).join(','), '7');
    ex = toggleCursor(ex, 0, 3);
    expect('sorted after add', ex.map((c) => c.caret).join(','), '3,7');
    ex = toggleCursor(ex, 0, 7);
    expect('clicking again removes', ex.map((c) => c.caret).join(','), '3');
    ex = toggleCursor(ex, 3, 3);
    expect('primary position not added', ex.map((c) => c.caret).join(','), '3');
  }

  // ── paste distribution ──
  {
    expect('one line per cursor', splitForCursors('a\nb\nc\n', 3)?.join('|'), 'a|b|c');
    expect('CRLF also split', splitForCursors('a\r\nb', 2)?.join('|'), 'a|b');
    expect('line count mismatch = whole text', splitForCursors('a\nb', 3), null);
    expect('single cursor not split', splitForCursors('a\nb', 1), null);
  }

  // ── painter pairs ──
  {
    final pairs = selectionPairs([
      Cursor(4, anchor: 2),
      Cursor(9),
      Cursor(12, anchor: 15),
    ]);
    expect('selection pairs (no selection skipped, normalized start/end)', pairs.join(','), '2,4,12,15');
  }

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
