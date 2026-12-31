// Headless test for the file-comparison core (lib/editor/diff.dart):
//   dart run tool/diff_test.dart

import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/diff.dart';

var _pass = 0, _fail = 0;

/// Apply hunks to [a] and check the result equals [b] (the diff is valid).
bool _valid(List<int> a, List<int> b, List<DiffHunk> hunks) {
  final out = <int>[];
  var ia = 0;
  for (final h in hunks) {
    if (h.aStart < ia) return false; // overlapping / unordered
    out.addAll(a.sublist(ia, h.aStart));
    out.addAll(b.sublist(h.bStart, h.bEnd));
    ia = h.aEnd;
  }
  out.addAll(a.sublist(ia));
  if (out.length != b.length) return false;
  for (var i = 0; i < out.length; i++) {
    if (out[i] != b[i]) return false;
  }
  return true;
}

/// Naive LCS length (DP) — the optimum a correct Myers must reach.
int _lcs(List<int> a, List<int> b) {
  final prev = List<int>.filled(b.length + 1, 0);
  final cur = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      cur[j] = a[i - 1] == b[j - 1]
          ? prev[j - 1] + 1
          : (prev[j] > cur[j - 1] ? prev[j] : cur[j - 1]);
    }
    prev.setAll(0, cur);
  }
  return prev[b.length];
}

int _matched(int aLen, List<DiffHunk> hunks) {
  var removed = 0;
  for (final h in hunks) {
    removed += h.aEnd - h.aStart;
  }
  return aLen - removed;
}

Future<void> main() async {
  // ── basic shapes ──
  {
    final r = diffSequences([1, 2, 3], [1, 2, 3]);
    expect('identical = no hunk', r.hunks.length, 0);
    final ins = diffSequences([1, 3], [1, 2, 3]);
    expect('insert', ins.hunks.join(';'), 'a[1,1) → b[1,2)');
    final del = diffSequences([1, 2, 3], [1, 3]);
    expect('delete', del.hunks.join(';'), 'a[1,2) → b[1,1)');
    final rep = diffSequences([1, 2, 3, 4], [1, 9, 8, 4]);
    expect('replace', rep.hunks.join(';'), 'a[1,3) → b[1,3)');
    final empty = diffSequences([], [1, 2]);
    expect('empty vs non-empty', empty.hunks.join(';'), 'a[0,0) → b[0,2)');
    final two = diffSequences([1, 2, 3, 4, 5, 6], [1, 9, 3, 4, 8, 6]);
    expect('two places', two.hunks.length, 2);
  }

  // ── random sequences: valid and optimal (matches LCS) ──
  {
    final rnd = Random(42);
    var ok = true, optimal = true;
    for (var t = 0; t < 300; t++) {
      final n = rnd.nextInt(40),
          m = rnd.nextInt(40),
          alpha = 2 + rnd.nextInt(5);
      final a = [for (var i = 0; i < n; i++) rnd.nextInt(alpha)];
      final b = [for (var i = 0; i < m; i++) rnd.nextInt(alpha)];
      final r = diffSequences(a, b);
      if (!_valid(a, b, r.hunks)) ok = false;
      if (_matched(a.length, r.hunks) != _lcs(a, b)) optimal = false;
    }
    expect('random sequence: applying hunks yields b', ok, true);
    expect('random sequence: optimal LCS', optimal, true);
  }

  // ── budget exhaustion stays valid ──
  {
    final rnd = Random(7);
    final a = [for (var i = 0; i < 2000; i++) rnd.nextInt(50)];
    final b = [for (var i = 0; i < 2000; i++) rnd.nextInt(50)];
    final r = diffSequences(a, b, budget: 500);
    expect('budget exhausted = coarse', r.coarse, true);
    expect('coarse result still valid', _valid(a, b, r.hunks), true);
    final full = diffSequences(a, b);
    expect('enough budget = fine', full.coarse, false);
    expect('fine result valid', _valid(a, b, full.hunks), true);
  }

  // ── align rows ──
  {
    final (rows, starts) = alignRows(4, 5, [
      const DiffHunk(1, 3, 1, 2), // 2 lines → 1: one change + one delete
      const DiffHunk(4, 4, 3, 5), // pure insert of 2 at the end
    ]);
    expect('row kind sequence', rows.map((r) => r.kind).join(''), '031022');
    expect('hunk start rows', starts.join(','), '1,4');
    expect('deleted row has no right line', rows[2].ib, -1);
    expect('added row has no left line', rows[4].ia, -1);
  }

  // ── changed span, split lines ──
  {
    expect(
      'changed span',
      changedSpan('hello world', 'hello there').toString(),
      '(6, 11, 6, 11)',
    );
    expect('identical = empty span', changedSpan('abc', 'abc').toString(), '(3, 3, 3, 3)');
    expect('prefix changed', changedSpan('Xabc', 'abc').toString(), '(0, 1, 0, 0)');
    expect('split CRLF/LF', splitLines('a\r\nb\nc\n').join('|'), 'a|b|c');
    expect('split without trailing newline', splitLines('a\nb').join('|'), 'a|b');
    expect('split empty', splitLines('').length, 0);
  }

  // ── files: encoding detection, counts ──
  {
    final dir = await Directory.systemTemp.createTemp('diff_test');
    try {
      final l = '${dir.path}${Platform.pathSeparator}l.txt';
      final r = '${dir.path}${Platform.pathSeparator}r.txt';
      File(l).writeAsStringSync('one\ntwo\nthree\nfour\n');
      File(r).writeAsStringSync('one\r\ntwo!\r\nthree\r\nfive\r\nsix\r\n');
      final d = computeFileDiff(l, r);
      expect('left line count', d.left.lines.length, 4);
      expect('right line count (CRLF)', d.right.lines.length, 5);
      expect('changed/added/deleted', '${d.changed}/${d.added}/${d.deleted}', '2/1/0');
      expect('hunk count', d.hunkRows.length, 2);
      expect('utf-8 detected', d.left.codecName.toLowerCase(), 'utf-8');
      // UTF-16 LE side.
      final u = '${dir.path}${Platform.pathSeparator}u.txt';
      final bytes = <int>[0xFF, 0xFE];
      for (final cu in 'one\ntwo\n'.codeUnits) {
        bytes.addAll([cu & 0xff, cu >> 8]);
      }
      File(u).writeAsBytesSync(bytes);
      final d2 = computeFileDiff(l, u);
      expect('UTF-16 decoded into lines', d2.right.lines.join('|'), 'one|two');
      expect('UTF-16 vs UTF-8 diff = 2 deleted lines', d2.deleted, 2);
      var threw = false;
      try {
        computeFileDiff(l, r, maxBytes: 10);
      } on DiffTooLarge {
        threw = true;
      }
      expect('over limit rejected', threw, true);
    } finally {
      await dir.delete(recursive: true);
    }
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
