// Large-file backend benchmark: generate a test file -> background index -> random seeks, measuring latency and verifying correctness.
//
// Usage (from the project root):
//   dart run tool/large_file_bench.dart                 # default: generate a 512MB temp file
//   dart run tool/large_file_bench.dart --mb 1200       # generate ~1.2GB
//   dart run tool/large_file_bench.dart --path D:\big.log --iters 500
//   dart run tool/large_file_bench.dart --mb 800 --stride 2000 --keep
//
// Arguments:
//   --mb N        size of the generated test file (MB), default 512
//   --path P      use an existing file instead (nothing is generated)
//   --stride S    sparse index stride (lines), default 1000
//   --iters N     number of random seeks, default 300
//   --keep        keep the generated temp file afterwards

import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/large_file.dart';

Future<void> main(List<String> argv) async {
  final args = _parseArgs(argv);
  final mb = int.parse(args['mb'] ?? '512');
  final par = int.parse(args['par'] ?? '0'); // 0 = default (cores - 2)
  final iters = int.parse(args['iters'] ?? '300');
  final keep = args.containsKey('keep');
  final compare = args.containsKey('compare');

  String path = args['path'] ?? '';
  var generated = false;
  int? expectedLines;

  if (path.isEmpty) {
    final dir = Directory.systemTemp.createTempSync('lf_bench');
    path = '${dir.path}${Platform.pathSeparator}big.txt';
    stdout.writeln('Generating test file: $path (target ${mb}MB)...');
    final sw = Stopwatch()..start();
    expectedLines = await _generate(path, mb * 1024 * 1024);
    sw.stop();
    final size = File(path).lengthSync();
    generated = true;
    stdout.writeln(
      '  done: ${_fmtBytes(size)}, $expectedLines lines, '
      'took ${sw.elapsedMilliseconds}ms (${_mbps(size, sw.elapsedMilliseconds)} MB/s)',
    );
  } else if (!File(path).existsSync()) {
    stderr.writeln('file not found: $path');
    exit(1);
  }

  // ── open + background parallel indexing ──
  final cores = Platform.numberOfProcessors;
  final usePar = par > 0 ? par : (cores - 2).clamp(1, 16);
  stdout.writeln('\nOpening and indexing (parallelism=$usePar, cores=$cores)...');
  final lf = await LargeFile.open(path);
  lf.startIndexing(parallelism: usePar);
  final idxSw = Stopwatch()..start();
  var lastPct = -1;
  await for (final p in lf.progress) {
    final pct = (p.fraction * 100).floor();
    if (pct >= lastPct + 10 || p.done) {
      lastPct = pct;
      stdout.writeln(
        '  index ${pct.toString().padLeft(3)}%  '
        'lines=${p.lineCount}  scanned ${_fmtBytes(p.indexedBytes)}',
      );
    }
    if (p.done) break;
  }
  idxSw.stop();
  stdout.writeln(
    'Index done: ${lf.lineCount} lines, took ${idxSw.elapsedMilliseconds}ms'
    ' (${_mbps(lf.totalBytes, idxSw.elapsedMilliseconds)} MB/s scan throughput)',
  );

  // ── seek correctness + latency ──
  final total = lf.lineCount;
  stdout.writeln('\nRandom seek/read $iters times (50 lines each)...');
  final rnd = Random(42);
  final latencies = <int>[];
  var verified = 0, mismatch = 0;
  for (var n = 0; n < iters; n++) {
    final start = total > 60 ? rnd.nextInt(total - 60) : 0;
    final sw = Stopwatch()..start();
    final lines = await lf.readLines(start, 50);
    sw.stop();
    latencies.add(sw.elapsedMicroseconds);
    if (expectedLines != null && lines.isNotEmpty) {
      final tag = 'L${start.toString().padLeft(10, '0')}';
      if (lines.first.startsWith(tag)) {
        verified++;
      } else {
        mismatch++;
        if (mismatch <= 3) {
          stdout.writeln('  ⚠ line $start expected prefix "$tag", got "${_head(lines.first)}"');
        }
      }
    }
  }
  latencies.sort();
  stdout.writeln(
    '  latency: avg ${_ms(_avg(latencies))}  p50 ${_ms(_pct(latencies, .5))}'
    '  p95 ${_ms(_pct(latencies, .95))}  max ${_ms(latencies.last)}',
  );
  if (expectedLines != null) {
    stdout.writeln('  seek check: $verified correct / $mismatch wrong');
  }

  // ── jump to first/middle/last ──
  stdout.writeln('\nJump test:');
  for (final entry in {
    'first line': 0,
    'middle line': total ~/ 2,
    'last line': total - 1,
  }.entries) {
    final sw = Stopwatch()..start();
    final lines = await lf.readLines(entry.value, 1);
    sw.stop();
    stdout.writeln(
      '  ${entry.key}(#${entry.value}): ${_ms(sw.elapsedMicroseconds)}  '
      '→ "${_head(lines.isEmpty ? '' : lines.first)}"',
    );
  }

  // ── byte navigation API correctness (indexed line numbers as ground truth) ──
  stdout.writeln('\nByte-anchor API check (50 times)...');
  final byteLat = <int>[];
  var bok = 0, bbad = 0;
  for (var n = 0; n < 50; n++) {
    final L = total > 10 ? rnd.nextInt(total - 6) : 0;
    final off = await lf.byteOffsetOfLine(L); // ground truth offset
    final sw = Stopwatch()..start();
    final win = await lf.readWindow(off, 5, startLine: L);
    sw.stop();
    byteLat.add(sw.elapsedMicroseconds);
    final ref = await lf.readLines(L, 5);
    final sameText =
        win.lines.length == ref.length &&
        List.generate(
          ref.length,
          (i) => win.lines[i] == ref[i],
        ).every((x) => x);
    final sameOffset = win.offsets.isNotEmpty && win.offsets.first == off;
    // align from mid-line back to line start
    final mid = off + (win.lines.first.length ~/ 2);
    final aligned = await lf.alignToLineStart(mid);
    // forward 3 lines then back 3 lines should return to the origin
    final fwd = await lf.lineStartForward(off, 3);
    final back = await lf.lineStartBack(fwd, 3);
    // recover the line number via lineAtOffset after jumping (exact once indexed)
    final rec = await lf.lineAtOffset(off);
    if (sameText &&
        sameOffset &&
        aligned == off &&
        back == off &&
        rec.line == L &&
        rec.exact) {
      bok++;
    } else {
      bbad++;
      if (bbad <= 3) {
        stdout.writeln(
          '  ⚠ L=$L text=$sameText off=$sameOffset '
          'align=${aligned == off} roundtrip=${back == off} recover=${rec.line == L && rec.exact}',
        );
      }
    }
  }
  byteLat.sort();
  stdout.writeln(
    '  readWindow latency: avg ${_ms(_avg(byteLat))}  p95 ${_ms(_pct(byteLat, .95))}',
  );
  stdout.writeln('  byte API check: $bok correct / $bbad wrong');

  final chunks = (lf.totalBytes + (1 << 20) - 1) ~/ (1 << 20);
  stdout.writeln(
    '\nchunk line-count table: ~$chunks entries ≈ ${_fmtBytes(chunks * 8)}'
    ' (vs. whole file ${_fmtBytes(lf.totalBytes)})',
  );

  await lf.close();

  // ── parallel vs single-core index throughput ──
  if (compare) {
    stdout.writeln('\nParallel vs single-core indexing:');
    for (final p in [1, usePar]) {
      final f = await LargeFile.open(path);
      final sw = Stopwatch()..start();
      f.startIndexing(parallelism: p);
      await for (final pr in f.progress) {
        if (pr.done) break;
      }
      sw.stop();
      stdout.writeln(
        '  parallelism $p: ${sw.elapsedMilliseconds}ms'
        ' (${_mbps(f.totalBytes, sw.elapsedMilliseconds)} MB/s)',
      );
      await f.close();
    }
  }
  if (generated && !keep) {
    File(path).parent.deleteSync(recursive: true);
    stdout.writeln('\nTemp file deleted (pass --keep to retain).');
  }
}

Future<int> _generate(String path, int targetBytes) async {
  final sink = File(path).openWrite();
  var written = 0;
  var i = 0;
  final batch = StringBuffer(); // accumulate ~4MB before each write (per-line writes are too slow)
  const flushAt = 4 << 20;
  while (written < targetBytes) {
    // each line carries its line number (for seek verification); length varies with it (non-uniform offsets)
    batch
      ..write('L')
      ..write(i.toString().padLeft(10, '0'))
      ..write(' | ');
    final reps = (i % 17) + 1;
    for (var r = 0; r < reps; r++) {
      batch.write('lorem-ipsum-dolor-sit ');
    }
    batch.write('\n');
    i++;
    if (batch.length >= flushAt) {
      final s = batch.toString();
      sink.write(s);
      written += s.length;
      batch.clear();
    }
  }
  if (batch.isNotEmpty) {
    final s = batch.toString();
    sink.write(s);
    written += s.length;
  }
  await sink.flush();
  await sink.close();
  return i;
}

Map<String, String> _parseArgs(List<String> argv) {
  final m = <String, String>{};
  for (var i = 0; i < argv.length; i++) {
    final a = argv[i];
    if (a.startsWith('--')) {
      final key = a.substring(2);
      if (i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
        m[key] = argv[++i];
      } else {
        m[key] = 'true';
      }
    }
  }
  return m;
}

double _avg(List<int> xs) =>
    xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;
int _pct(List<int> sorted, double p) => sorted.isEmpty
    ? 0
    : sorted[(sorted.length * p).clamp(0, sorted.length - 1).floor()];
String _ms(num micros) => '${(micros / 1000).toStringAsFixed(2)}ms';
String _head(String s) => s.length > 48 ? '${s.substring(0, 48)}…' : s;
String _fmtBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)}GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)}MB';
  if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(1)}KB';
  return '${b}B';
}

String _mbps(int bytes, int ms) =>
    ms == 0 ? '∞' : (bytes / (1 << 20) / (ms / 1000)).toStringAsFixed(0);
