// Randomized undo/redo consistency test over Document + UndoStack + the
// line-script transform:
//   dart run tool/undo_fuzz_test.dart [--seeds N] [--ops N] [--seed S]
//
// Each round opens a small file and applies a random sequence of the edits
// the editor makes — typed characters (coalescing pushes), pastes,
// backspace / delete (coalescing), range deletes, caret moves (which break
// coalescing), whole-file line scripts (one grouped step), an occasional
// UndoStack.rebase (what a save does) — and checks, after every forward
// edit, that the document matches a plain-String reference model.
// At checkpoints it verifies the invariants the user relies on:
//   - undo N then redo N gives back exactly the text before;
//   - undo everything gives back the ORIGINAL file;
//   - redo everything after that gives back the text before undoing.
// A failure prints the seed and the tail of the operation log so the
// sequence can be replayed with --seed.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/script_transform.dart';

const _pool = ['a', 'b', 'c', 'x', 'y', ' ', ' ', '1', '中', '文', '😀', '\t'];

late String _nl; // '\n' or '\r\n' for the round

Future<String> _all(Document doc) async =>
    (await doc.readRangeDecoded(0, doc.length)).text;

int _byteOf(String ref, int cu) => utf8.encode(ref.substring(0, cu)).length;

/// Code-unit index of the character start at or before [cu]: never inside
/// a surrogate pair, and never between the \r and \n of a CRLF (the
/// document's charLeft/charRight treat CRLF as one character, like the
/// editor's Backspace does).
int _alignDown(String s, int cu) {
  if (cu > 0 && cu < s.length) {
    final c = s.codeUnitAt(cu);
    if (c >= 0xDC00 && c <= 0xDFFF) return cu - 1;
    if (c == 0x0A && s.codeUnitAt(cu - 1) == 0x0D) return cu - 1;
  }
  return cu;
}

int _runeLenBefore(String s, int cu) {
  if (cu >= 2) {
    final lo = s.codeUnitAt(cu - 1), hi = s.codeUnitAt(cu - 2);
    if (lo >= 0xDC00 && lo <= 0xDFFF && hi >= 0xD800 && hi <= 0xDBFF) return 2;
    if (lo == 0x0A && hi == 0x0D) return 2; // CRLF
  }
  return cu > 0 ? 1 : 0;
}

int _runeLenAt(String s, int cu) {
  if (cu + 1 < s.length) {
    final hi = s.codeUnitAt(cu), lo = s.codeUnitAt(cu + 1);
    if (hi >= 0xD800 && hi <= 0xDBFF && lo >= 0xDC00 && lo <= 0xDFFF) return 2;
    if (hi == 0x0D && lo == 0x0A) return 2; // CRLF
  }
  return cu < s.length ? 1 : 0;
}

/// Byte offset → code-unit index in [ref] (both UTF-8 text).
int _cuOf(String ref, int byte) {
  var b = 0;
  var i = 0;
  while (i < ref.length && b < byte) {
    final n = _runeLenAt(ref, i);
    b += utf8.encode(ref.substring(i, i + n)).length;
    i += n;
  }
  return i;
}

class _Fail implements Exception {
  _Fail(this.msg);
  final String msg;
  @override
  String toString() => msg;
}

Future<void> _round(int seed, int ops, Directory dir) async {
  final rnd = Random(seed);
  _nl = seed.isEven ? '\n' : '\r\n';
  final original =
      'first line here$_nl' 'second 中文 line$_nl' '  indented$_nl' 'tail';
  final path = '${dir.path}${Platform.pathSeparator}f$seed.txt';
  await File(path).writeAsBytes(utf8.encode(original));
  final doc = await Document.open(path);
  final undo = UndoStack();
  var ref = original;
  var ci = 0; // caret, code units into ref
  final log = <String>[];

  void check(String what) {
    // Verified lazily by the caller (needs an await).
  }

  Future<void> expectDoc(String what) async {
    final got = await _all(doc);
    if (got != ref) {
      throw _Fail(
        '$what: document ≠ reference\n  ref: ${jsonEncode(ref)}\n  doc: ${jsonEncode(got)}',
      );
    }
  }

  Future<void> undoAllRedoAll(String what) async {
    // Pending redos (an undo just happened) would be replayed by redo-all
    // beyond the snapshot: fold them in first so "before" is the newest
    // reachable state.
    while (undo.canRedo) {
      await undo.redo(doc);
    }
    final before = await _all(doc);
    // undo j / redo j
    final j = undo.length == 0 ? 0 : rnd.nextInt(undo.length + 1);
    for (var k = 0; k < j; k++) {
      await undo.undo(doc);
    }
    for (var k = 0; k < j; k++) {
      await undo.redo(doc);
    }
    final back = await _all(doc);
    if (back != before) {
      throw _Fail(
        '$what: undo×$j then redo×$j ≠ before\n  before: ${jsonEncode(before)}\n  after:  ${jsonEncode(back)}',
      );
    }
    // undo all → original
    var steps = 0;
    while (undo.canUndo) {
      await undo.undo(doc);
      steps++;
    }
    final orig = await _all(doc);
    if (orig != original) {
      throw _Fail(
        '$what: undo-all ($steps steps) ≠ original\n  orig: ${jsonEncode(original)}\n  got:  ${jsonEncode(orig)}',
      );
    }
    // redo all → before
    while (undo.canRedo) {
      await undo.redo(doc);
    }
    final again = await _all(doc);
    if (again != before) {
      throw _Fail(
        '$what: redo-all ≠ before\n  before: ${jsonEncode(before)}\n  after:  ${jsonEncode(again)}',
      );
    }
    ref = before;
    ci = ci.clamp(0, ref.length);
    ci = _alignDown(ref, ci);
  }

  try {
    for (var op = 0; op < ops; op++) {
      final r = rnd.nextInt(100);
      if (r < 30) {
        // typed character (coalescing)
        var ch = _pool[rnd.nextInt(_pool.length)];
        if (rnd.nextInt(12) == 0) ch = _nl; // Enter
        log.add('type ${jsonEncode(ch)} @$ci');
        final rev = await doc.insert(_byteOf(ref, ci), ch);
        undo.push(rev, coalesce: true);
        ref = ref.substring(0, ci) + ch + ref.substring(ci);
        ci += ch.length;
        await expectDoc('type');
      } else if (r < 38) {
        // paste
        final n = 1 + rnd.nextInt(8);
        final s = List.generate(n, (_) => _pool[rnd.nextInt(_pool.length)])
            .join()
            .replaceAll('\t', _nl);
        log.add('paste ${jsonEncode(s)} @$ci');
        undo.breakCoalescing();
        final rev = await doc.insert(_byteOf(ref, ci), s);
        undo.push(rev);
        undo.breakCoalescing();
        ref = ref.substring(0, ci) + s + ref.substring(ci);
        ci += s.length;
        await expectDoc('paste');
      } else if (r < 52) {
        // backspace (coalescing)
        final n = _runeLenBefore(ref, ci);
        if (n == 0) continue;
        log.add('backspace @$ci');
        final b = _byteOf(ref, ci);
        final prev = await doc.charLeft(b);
        final expectPrev = _byteOf(ref, ci - n);
        if (prev != expectPrev) {
          throw _Fail('backspace: charLeft($b)=$prev, expected $expectPrev');
        }
        final rev = await doc.delete(prev, b - prev);
        undo.push(rev, coalesce: true);
        ref = ref.substring(0, ci - n) + ref.substring(ci);
        ci -= n;
        await expectDoc('backspace');
      } else if (r < 60) {
        // delete forward
        final n = _runeLenAt(ref, ci);
        if (n == 0) continue;
        log.add('delete @$ci');
        final b = _byteOf(ref, ci);
        final next = await doc.charRight(b);
        final expectNext = _byteOf(ref, ci + n);
        if (next != expectNext) {
          throw _Fail('delete: charRight($b)=$next, expected $expectNext');
        }
        final rev = await doc.delete(b, next - b);
        undo.push(rev, coalesce: true);
        ref = ref.substring(0, ci) + ref.substring(ci + n);
        await expectDoc('delete');
      } else if (r < 66) {
        // delete a selection
        if (ref.isEmpty) continue;
        var a = _alignDown(ref, rnd.nextInt(ref.length + 1));
        var b = _alignDown(ref, rnd.nextInt(ref.length + 1));
        if (a > b) (a, b) = (b, a);
        if (a == b) continue;
        log.add('deleteRange $a..$b');
        undo.breakCoalescing();
        final rev = await doc.delete(_byteOf(ref, a), _byteOf(ref, b) - _byteOf(ref, a));
        undo.push(rev);
        undo.breakCoalescing();
        ref = ref.substring(0, a) + ref.substring(b);
        ci = a;
        await expectDoc('deleteRange');
      } else if (r < 74) {
        // caret move
        ci = _alignDown(ref, rnd.nextInt(ref.length + 1));
        undo.breakCoalescing();
        log.add('move @$ci');
      } else if (r < 82) {
        // undo one step
        if (!undo.canUndo) continue;
        log.add('undo');
        final rev = await undo.undo(doc);
        ref = await _all(doc);
        ci = _cuOf(ref, rev!.caretAfterApply.clamp(0, doc.length));
      } else if (r < 88) {
        // redo one step
        if (!undo.canRedo) continue;
        log.add('redo');
        final rev = await undo.redo(doc);
        ref = await _all(doc);
        ci = _cuOf(ref, rev!.caretAfterApply.clamp(0, doc.length));
      } else if (r < 94) {
        // whole-file line script, one grouped undo step
        final which = rnd.nextInt(4);
        log.add('script #$which');
        Future<List<String?>> fn(List<String> lines, int first) async => [
          for (var i = 0; i < lines.length; i++)
            switch (which) {
              0 => lines[i].toUpperCase(),
              1 => (first + i).isEven ? null : lines[i], // drop odd lines
              2 => '${lines[i]}$_nl${lines[i]}', // duplicate every line
              _ => lines[i], // identity
            },
        ];
        undo.breakCoalescing();
        final res = await applyLineTransform(doc, fn, newline: _nl);
        if (res.reverses.isNotEmpty) {
          undo.push(ReverseEdit.group(res.reverses.reversed.toList()));
        }
        undo.breakCoalescing();
        ref = await _all(doc);
        ci = ci.clamp(0, ref.length);
        ci = _alignDown(ref, ci);
      } else if (r < 97) {
        // "save": materialize the history like _save does before reopening
        log.add('rebase');
        await undo.rebase(doc);
        undo.markSaved();
      } else {
        log.add('checkpoint');
        await undoAllRedoAll('checkpoint@$op');
      }
      check('');
    }
    await undoAllRedoAll('final');
  } catch (e) {
    final style = _nl == '\n' ? 'LF' : 'CRLF';
    stdout.writeln('✗ seed $seed ($style) failed: $e');
    stdout.writeln('  last ops: ${log.skip(max(0, log.length - 40)).join(' | ')}');
    stdout.writeln('  replay: dart run tool/undo_fuzz_test.dart --seed $seed --ops $ops');
    await doc.close();
    rethrow;
  }
  await doc.close();
}

Future<void> main(List<String> args) async {
  var seeds = 40, ops = 250, only = -1;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--seeds') seeds = int.parse(args[++i]);
    if (args[i] == '--ops') ops = int.parse(args[++i]);
    if (args[i] == '--seed') only = int.parse(args[++i]);
  }
  final dir = Directory.systemTemp.createTempSync('undo_fuzz');
  var pass = 0;
  try {
    for (var s = 0; s < seeds; s++) {
      final seed = only >= 0 ? only : s + 1;
      try {
        await _round(seed, ops, dir);
        pass++;
      } on _Fail {
        stdout.writeln('\npassed $pass / failed 1');
        exit(1);
      }
      if (only >= 0) break;
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
  stdout.writeln('✓ $pass round(s) × $ops ops, LF and CRLF alternating');
  stdout.writeln('\npassed $pass / failed 0');
}
