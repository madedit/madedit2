// Three-way merge headless test:
//   dart run tool/merge3_test.dart

import 'dart:io';

import 'package:madedit2/editor/diff.dart';
import 'package:madedit2/editor/merge3.dart';

var _pass = 0, _fail = 0;

void expect(String name, Object? actual, Object? expected) {
  final a = actual.toString(), e = expected.toString();
  if (a == e) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $e\n      actual $a');
  }
}

List<String> L(String s) => s.isEmpty ? const [] : s.split(' ');

String out(
  List<String> b,
  List<String> l,
  List<String> r, [
  List<MergeChoice> choices = const [],
]) {
  final res = mergeThreeWay(b, l, r);
  return mergeOutput(res, b, l, r, choices).map((e) => e.text).join(' ');
}

String kinds(List<String> b, List<String> l, List<String> r) =>
    mergeThreeWay(b, l, r).chunks.map((c) => c.kind.name).join(',');

Future<void> main() async {
  final base = L('a b c d e f g h');

  // ── no change at all ──
  expect('all equal = one same block', kinds(base, base, base), 'same');
  expect('all equal output = base', out(base, base, base), base.join(' '));

  // ── one side only ──
  final left1 = L('a b X d e f g h');
  expect('left only changed', kinds(base, left1, base), 'same,leftOnly,same');
  expect('left only changed -> take left', out(base, left1, base), left1.join(' '));
  final right1 = L('a b c d e f g Y');
  expect('right only changed (at tail)', kinds(base, base, right1), 'same,rightOnly');
  expect('right only changed -> take right', out(base, base, right1), right1.join(' '));

  // ── both sides, non-overlapping → both applied ──
  expect('both changed different places -> both taken', out(base, left1, right1), 'a b X d e f g Y');
  expect('both changed different places: no conflict', mergeThreeWay(base, left1, right1).conflicts.length, 0);

  // ── identical change on both sides ──
  expect('both changed identically', kinds(base, left1, left1), 'same,bothSame,same');
  expect('both changed identically -> appears once', out(base, left1, left1), left1.join(' '));

  // ── overlapping different changes → conflict ──
  final l2 = L('a b X d e f g h');
  final r2 = L('a b Z d e f g h');
  final res2 = mergeThreeWay(base, l2, r2);
  expect('same place changed differently -> conflict', kinds(base, l2, r2), 'same,conflict,same');
  expect('conflict count', res2.conflicts, [1]);
  expect(
    'unresolved -> marker output',
    out(base, l2, r2),
    'a b <<<<<<< LEFT X ||||||| BASE c ======= Z >>>>>>> RIGHT d e f g h',
  );
  expect('take left', out(base, l2, r2, [MergeChoice.left]), l2.join(' '));
  expect('take right', out(base, l2, r2, [MergeChoice.right]), r2.join(' '));
  expect('take base', out(base, l2, r2, [MergeChoice.base]), base.join(' '));
  expect(
    'left+right',
    out(base, l2, r2, [MergeChoice.leftRight]),
    'a b X Z d e f g h',
  );
  expect(
    'right+left',
    out(base, l2, r2, [MergeChoice.rightLeft]),
    'a b Z X d e f g h',
  );

  // ── insert at the same point, different text → conflict ──
  final l3 = L('a b P c d e f g h');
  final r3 = L('a b Q c d e f g h');
  expect('different inserts at same point -> conflict', kinds(base, l3, r3), 'same,conflict,same');
  final c3 = mergeThreeWay(base, l3, r3).chunks[1];
  expect('same-point insert: base range empty', '${c3.b0},${c3.b1}', '2,2');
  expect('same-point insert: at least one row', c3.rows, 1);

  // ── delete vs modify → conflict ──
  final l4 = L('a b d e f g h'); // deleted c
  final r4 = L('a b C d e f g h'); // modified c
  expect('delete vs modify -> conflict', kinds(base, l4, r4), 'same,conflict,same');
  expect('delete vs modify: take left', out(base, l4, r4, [MergeChoice.left]), l4.join(' '));

  // ── both delete the same lines → not a conflict ──
  expect('both deleted same span', kinds(base, l4, l4), 'same,bothSame,same');
  expect('both deleted same span: output', out(base, l4, l4), l4.join(' '));

  // ── touching (adjacent) changes count as overlapping ──
  final l5 = L('a b X d e f g h'); // changed c (base index 2)
  final r5 = L('a b c Y e f g h'); // changed d (base index 3)
  expect('adjacent changes on both sides -> conflict', kinds(base, l5, r5), 'same,conflict,same');

  // ── far apart, plus deletions shifting offsets ──
  final l6 = L('b c d e f g h'); // deleted a
  final r6 = L('a b c d e f g h i j'); // appended
  expect('delete at head, add at tail', out(base, l6, r6), 'b c d e f g h i j');
  final res6 = mergeThreeWay(base, l6, r6);
  final last = res6.chunks.last;
  expect('offset correct (right tail block)', '${last.r0},${last.r1}', '8,10');
  expect('offset correct (left tail block)', '${last.l0},${last.l1}', '7,7');

  // ── alignment rows ──
  final (rows, starts) = alignMerge(res2.chunks);
  expect('row count', rows.length, 8);
  expect('block start rows', starts, [0, 2, 3]);
  final crow = rows[2];
  expect('conflict row indices', '${crow.il},${crow.ib},${crow.ir}', '2,2,2');
  final (rows3, _) = alignMerge(mergeThreeWay(base, l3, r3).chunks);
  final ins = rows3[2];
  expect('insert row: no base line', '${ins.il},${ins.ib},${ins.ir}', '2,-1,2');

  // ── empty inputs ──
  expect('empty base, both add -> conflict', kinds(const [], L('x'), L('y')), 'conflict');
  expect('all empty', kinds(const [], const [], const []), '');

  // ── file loading: CRLF detection ──
  final dir = await Directory.systemTemp.createTemp('merge3');
  try {
    final p = '${dir.path}${Platform.pathSeparator}crlf.txt';
    await File(p).writeAsString('one\r\ntwo\r\n');
    final side = loadDiffSide(p);
    expect('CRLF detected', side.crlf, true);
    expect('CRLF line count', side.lines.length, 2);
    final q = '${dir.path}${Platform.pathSeparator}lf.txt';
    await File(q).writeAsString('one\ntwo');
    expect('LF detected', loadDiffSide(q).crlf, false);
    // end-to-end
    final b = '${dir.path}${Platform.pathSeparator}b.txt';
    final l = '${dir.path}${Platform.pathSeparator}l.txt';
    final r = '${dir.path}${Platform.pathSeparator}r.txt';
    await File(b).writeAsString('1\n2\n3\n');
    await File(l).writeAsString('1\nL\n3\n');
    await File(r).writeAsString('1\n2\n3\nR\n');
    final data = computeFileMerge(b, l, r);
    expect('file merge: no conflict', data.result.conflicts.length, 0);
    expect(
      'file merge: output',
      mergeOutput(
        data.result,
        data.base.lines,
        data.left.lines,
        data.right.lines,
        const [],
      ).map((e) => e.text).join(','),
      '1,L,3,R',
    );
  } finally {
    await dir.delete(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}
