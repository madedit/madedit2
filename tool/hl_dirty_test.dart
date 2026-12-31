// Headless test for the incremental-highlight dirty-range bookkeeping:
//   dart run tool/hl_dirty_test.dart

import 'dart:io';

import 'package:madedit2/editor/hl_dirty.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── DirtyBytes: splices merge into one range in current coordinates ──
  {
    final d = DirtyBytes();
    expect('starts empty', d.isEmpty, true);
    d.add(10, 3); // insert 3 at 10
    expect('insert -> [10,13)', '${d.start},${d.end}', '10,13');
    d.add(12, 2); // insert inside
    expect('insert inside -> end extends', '${d.start},${d.end}', '10,15');
    d.add(2, 4); // insert before → range shifts
    expect('insert before -> shifted and merged', '${d.start},${d.end}', '2,19');
    d.add(30, -5); // delete after → just a point
    expect('delete after -> merged to that point', '${d.start},${d.end}', '2,30');
    d.clear();
    expect('empty after clear', d.isEmpty, true);
  }
  {
    final d = DirtyBytes();
    d.add(20, 5); // [20,25)
    d.add(10, -8); // delete [10,18) before it
    expect('delete before -> shift -8', '${d.start},${d.end}', '10,17');
  }
  {
    final d = DirtyBytes();
    d.add(20, 5); // [20,25)
    d.add(22, -10); // delete [22,32): crosses the end
    expect('delete across end -> collapses to delete point', '${d.start},${d.end}', '20,22');
  }
  {
    final d = DirtyBytes();
    d.add(20, 5); // [20,25)
    d.add(15, -10); // delete [15,25): swallows it whole
    expect('delete swallows range -> point', '${d.start},${d.end}', '15,15');
  }
  {
    final d = DirtyBytes();
    d.add(7, -1); // a lone deletion is a point
    expect('lone delete -> point', '${d.start},${d.end}', '7,7');
    d.add(7, 1);
    expect('then insert 1', '${d.start},${d.end}', '7,8');
  }

  // ── DirtyLines: merge line ranges across a growing/shrinking file ──
  {
    final d = DirtyLines()..localLines = 100;
    d.add(10, 12, 101); // line 10 → lines 10..11 (one newline typed)
    expect(
      'first entry [10,12) with 101 lines',
      '${d.start},${d.end},${d.localLines}',
      '10,12,101',
    );
    expect('old end = 12-(101-100)', d.oldEnd(100), 11);
    d.add(50, 51, 101); // edit inside line 50, no count change
    expect('edit after -> merged into [10,51)', '${d.start},${d.end}', '10,51');
    d.add(5, 5, 99); // delete lines 5..6 (two lines) before the range
    expect('delete 2 lines before -> start 5, end -2', '${d.start},${d.end}', '5,49');
    expect('old end still maps to pre-sync line', d.oldEnd(100), 50);
    d.add(48, 52, 102); // replace the tail of the range with 4 lines (+3)
    expect('overlap at end -> extends', '${d.start},${d.end}', '5,52');
    expect('old end', d.oldEnd(100), 50);
  }
  {
    final d = DirtyLines()..localLines = 10;
    d.add(3, 4, 10);
    d.add(8, 9, 10); // disjoint after → one range covering both
    expect('non-adjacent -> single covering range', '${d.start},${d.end}', '3,9');
    d.add(0, 3, 12); // insert two lines at the top
    expect('insert at top -> whole range shifted', '${d.start},${d.end}', '0,11');
  }

  // ── mapSyncedLine: where a line numbered at sync time lives now ──
  {
    final d = DirtyLines()..localLines = 100;
    d.add(10, 13, 102); // old lines 10..11 became 10..13 (+2)
    expect('before dirty range unchanged', mapSyncedLine(5, d, 100), 5);
    expect('after dirty range shifted +2', mapSyncedLine(11, d, 100), 13);
    expect('inside dirty range -> -1', mapSyncedLine(10, d, 100), -1);
    final clean = DirtyLines()..localLines = 100;
    expect('no dirty range -> unchanged', mapSyncedLine(42, clean, 100), 42);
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
