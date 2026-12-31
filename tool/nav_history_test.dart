// dart run tool/nav_history_test.dart

import 'package:madedit2/editor/nav_history.dart';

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
  final h = NavHistory(capacity: 4);
  check('empty: no back', h.back(50), null);
  check('empty: no forward', h.forward(), null);

  h.record(10);
  h.record(10); // duplicate collapses
  h.record(20);
  check('records', h.items, [10, 20]);

  // At 30 now; back stashes 30 then walks to 20, 10.
  check('back 1', h.back(30), 20);
  check('back 2', h.back(30), 10);
  check('back 3: at the oldest', h.back(30), null);
  check('forward 1', h.forward(), 20);
  check('forward 2: returns to the stashed live position', h.forward(), 30);
  check('forward 3: at the live end', h.forward(), null);
  check('canBack after returning', h.canBack, true);

  // Walk back, then a new jump branches: newer entries are dropped.
  h.back(30); // → 20
  h.record(99);
  check('branching drops the future', h.items, [10, 20, 99]);
  check('no forward after branching', h.forward(), null);

  // Capacity: oldest entries fall off.
  h.record(1);
  h.record(2);
  check('capacity 4', h.items, [20, 99, 1, 2]);

  // Edits shift later offsets; an offset inside a deleted range clamps.
  final s = NavHistory()
    ..record(5)
    ..record(100)
    ..record(200);
  s.shift(50, 10); // insert 10 bytes at 50
  check('shift after insert', s.items, [5, 110, 210]);
  s.shift(100, -50); // delete [100,150)
  check('shift after delete clamps into the hole', s.items, [5, 100, 160]);

  s.clear();
  check('clear', s.length, 0);

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
