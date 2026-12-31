// Headless test for the Find-in-Files core (lib/editor/find_in_files.dart):
//   dart run tool/find_in_files_test.dart

import 'dart:io';

import 'package:madedit2/editor/find_in_files.dart';
import 'package:madedit2/editor/search.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('fif_test');
  final sep = Platform.pathSeparator;
  String p(String rel) => '${dir.path}$sep${rel.replaceAll('/', sep)}';

  try {
    // ── fixture tree ──
    File(p('a.txt')).writeAsStringSync('alpha needle one\nplain\nNeedle two\n');
    Directory(p('sub')).createSync();
    File(p('sub/b.md')).writeAsStringSync('# doc\r\nwith needle inside\r\n');
    File(p('sub/c.log')).writeAsStringSync('no hits here\n');
    File(p('bin.dat')).writeAsBytesSync([0, 1, 2, 0x6E, 0x65, 0x65, 0]);
    Directory(p('.git')).createSync();
    File(p('.git/needle.txt')).writeAsStringSync('needle in hidden dir\n');
    // UTF-16 LE with BOM containing the needle.
    final u16 = <int>[0xFF, 0xFE];
    for (final cu in 'u16 needle here\n'.codeUnits) {
      u16.addAll([cu & 0xff, cu >> 8]);
    }
    File(p('u.txt')).writeAsBytesSync(u16);

    // ── Basics: recursive, case-insensitive, line numbers, preview highlight ──
    {
      final hits = <FifMatch>[];
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: false),
        onMatch: hits.add,
      );
      expect('file count (skips bin and .git)', s.filesScanned, 5);
      expect('matched file count', s.filesMatched, 3);
      expect('total matches', s.matches, 4);
      expect('not truncated', s.truncated, false);
      final byPath = <String, List<FifMatch>>{};
      for (final h in hits) {
        byPath.putIfAbsent(h.path, () => []).add(h);
      }
      final a = byPath[p('a.txt')]!;
      expect('a.txt has two hits', a.length, 2);
      expect('line numbers 1/3', '${a[0].line}/${a[1].line}', '1/3');
      expect('preview = whole line', a[0].preview, 'alpha needle one');
      expect(
        'highlight range points at the match',
        a[0].preview.substring(a[0].hlStart, a[0].hlEnd),
        'needle',
      );
      expect('byte range', '${a[0].byteStart}-${a[0].byteEnd}', '6-12');
      final b = byPath[p('sub/b.md')]!;
      expect('CRLF file preview strips \\r', b.single.preview, 'with needle inside');
      expect('CRLF file line number', b.single.line, 2);
      final u = byPath[p('u.txt')]!;
      expect('UTF-16 hit detected', u.single.preview.contains('needle'), true);
      // UTF-16 LE: 'needle' starts at char 4 (incl. BOM char) → byte 2+4*2=10.
      expect('UTF-16 byte range is in byte coordinates', u.single.byteStart, 10);
    }

    // ── File name pattern filter ──
    {
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: false),
        patterns: '*.md;*.log',
      );
      expect('scanned count after pattern filter', s.filesScanned, 2);
      expect('matches after pattern filter', s.matches, 1);
    }

    // ── Non-recursive ──
    {
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: false),
        recursive: false,
      );
      expect('non-recursive skips sub/', s.matches, 3);
    }

    // ── regex + case-sensitive ──
    {
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery(r'^Needle \w+', regex: true, caseSensitive: true),
      );
      expect('regex anchored + case-sensitive', s.matches, 1);
    }

    // ── Truncation at the match cap ──
    {
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('e', regex: false, caseSensitive: false),
        maxMatches: 3,
      );
      expect('truncated at cap', '${s.matches}/${s.truncated}', '3/true');
    }

    // ── maxFileBytes skips large files ──
    {
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: false),
        maxFileBytes: 10,
      );
      expect('oversized files all skipped', s.matches, 0);
    }

    // ── Line numbers across the chunk boundary (file > 1MB core window) ──
    {
      final big = StringBuffer();
      for (var i = 0; i < 90000; i++) {
        big.writeln('filler line $i padding padding'); // ~2.7MB, >2 chunks
      }
      big.writeln('the needle at the end');
      File(p('big.txt')).writeAsStringSync(big.toString());
      final hits = <FifMatch>[];
      await findInFiles(
        root: dir.path,
        re: compileQuery('the needle at', regex: false, caseSensitive: true),
        patterns: 'big.txt',
        onMatch: hits.add,
      );
      expect('line number correct across chunks', hits.single.line, 90001);
    }

    // ── Cancel ──
    {
      final cancel = FifCancel()..cancelled = true;
      final s = await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: false),
        cancel: cancel,
      );
      expect('cancelled = zero scanned', '${s.filesScanned}/${s.cancelled}', '0/true');
    }

    // ── compileFilePatterns ──
    expect('empty pattern = accept all', compileFilePatterns('  '), null);
    expect('glob conversion', compileFilePatterns('*.t?t')!.hasMatch('A.TXT'), true);
    expect(
      'glob does not over-match',
      compileFilePatterns('*.txt')!.hasMatch('a.txt.bak'),
      false,
    );

    // ── Long-line preview truncation still contains the match ──
    {
      final long = '${'x' * 500}needle${'y' * 500}';
      File(p('long.txt')).writeAsStringSync('$long\n');
      final hits = <FifMatch>[];
      await findInFiles(
        root: dir.path,
        re: compileQuery('needle', regex: false, caseSensitive: true),
        patterns: 'long.txt',
        onMatch: hits.add,
      );
      final h = hits.single;
      expect('preview length is capped', h.preview.length <= maxPreviewChars, true);
      expect(
        'truncated preview still highlights the match',
        h.preview.substring(h.hlStart, h.hlEnd),
        'needle',
      );
    }

    // ── Replace in files (fif_replace): disk rewrite, open files via callback, CRLF/UTF-16 preserved ──
    {
      final r = await Directory.systemTemp.createTemp('fif_replace');
      String rp(String rel) => '${r.path}$sep${rel.replaceAll('/', sep)}';
      try {
        File(rp('a.txt')).writeAsStringSync('alpha needle one\nNeedle two\n');
        Directory(rp('sub')).createSync();
        File(rp('sub/b.md')).writeAsStringSync('# doc\r\nwith needle\r\n');
        File(rp('sub/c.log')).writeAsStringSync('no hits here\n');
        File(rp('bin.dat')).writeAsBytesSync([0, 1, 0x6E, 0x65, 0x65, 0]);
        File(rp('open.txt')).writeAsStringSync('needle stays on disk\n');
        final u16 = <int>[0xFF, 0xFE];
        for (final cu in 'u16 needle\n'.codeUnits) {
          u16.addAll([cu & 0xff, cu >> 8]);
        }
        File(rp('u.txt')).writeAsBytesSync(u16);

        final done = <String, FifReplaceOutcome>{};
        final s = await replaceInFiles(
          root: r.path,
          re: compileQuery('needle', regex: false, caseSensitive: false),
          replacement: 'PIN',
          regex: false,
          inOpenFile: (path) async =>
              path.endsWith('open.txt') ? 7 : null, // "open in a pane"
          onFileDone: (path, out) => done[path] = out,
        );
        expect('files scanned', s.filesScanned, 6);
        expect('files changed (incl. open-file callback)', s.filesChanged, 4);
        expect('total replacements', s.replacements, 2 + 1 + 1 + 7);
        expect('no failures', s.failed, 0);
        expect(
          'a.txt rewritten (two places, case-insensitive)',
          File(rp('a.txt')).readAsStringSync(),
          'alpha PIN one\nPIN two\n',
        );
        expect(
          'CRLF preserved',
          File(rp('sub/b.md')).readAsStringSync(),
          '# doc\r\nwith PIN\r\n',
        );
        expect(
          'file without hits untouched',
          File(rp('sub/c.log')).readAsStringSync(),
          'no hits here\n',
        );
        expect(
          'binary skipped',
          File(rp('bin.dat')).readAsBytesSync().join(','),
          '0,1,110,101,101,0',
        );
        expect(
          'open file goes through callback, disk untouched',
          File(rp('open.txt')).readAsStringSync(),
          'needle stays on disk\n',
        );
        expect('open file count comes from callback', done[rp('open.txt')]?.count, 7);
        final ub = File(rp('u.txt')).readAsBytesSync();
        final udec = String.fromCharCodes([
          for (var i = 2; i < ub.length; i += 2) ub[i] | (ub[i + 1] << 8),
        ]);
        expect('UTF-16 BOM preserved', '${ub[0]},${ub[1]}', '255,254');
        expect('UTF-16 content rewritten in the same encoding', udec, 'u16 PIN\n');
        expect(
          'no leftover temp file',
          r.listSync().any((e) => e.path.contains('.tmp~')),
          false,
        );

        // regex groups and $ escape
        File(rp('g.txt')).writeAsStringSync('k1=v1\nk2=v2\n');
        final s2 = await replaceInFiles(
          root: r.path,
          re: compileQuery(r'(\w+)=(\w+)', regex: true, caseSensitive: true),
          replacement: r'$2:$1$$',
          regex: true,
          patterns: 'g.txt',
        );
        expect('regex replacement count', s2.replacements, 2);
        expect(
          'regex group expansion',
          File(rp('g.txt')).readAsStringSync(),
          'v1:k1\$\nv2:k2\$\n',
        );

        // Cancel: an already-cancelled token = no file is changed
        final c = FifCancel()..cancelled = true;
        final s3 = await replaceInFiles(
          root: r.path,
          re: compileQuery('PIN', regex: false, caseSensitive: true),
          replacement: 'x',
          cancel: c,
        );
        expect('cancelled changes no files', s3.filesChanged, 0);
        expect(
          'content unchanged after cancel',
          File(rp('a.txt')).readAsStringSync(),
          'alpha PIN one\nPIN two\n',
        );
      } finally {
        await r.delete(recursive: true);
      }
    }
  } finally {
    await dir.delete(recursive: true);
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
