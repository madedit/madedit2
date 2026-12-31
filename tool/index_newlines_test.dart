// Headless test: newline counting through the chunk index, and the first edit
// of an unindexed document building the index instead of scanning.
//   dart run tool/index_newlines_test.dart

import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/large_file.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('idx_nl_');
  try {
    // ~40 KB with an irregular newline layout; tiny chunks so the range
    // arithmetic crosses many chunk boundaries.
    final rnd = Random(5);
    final sb = StringBuffer();
    while (sb.length < 40000) {
      sb.write('x' * rnd.nextInt(30));
      if (rnd.nextInt(4) != 0) sb.write('\n');
    }
    final text = sb.toString();
    final path = '${dir.path}/t.txt';
    await File(path).writeAsString(text);
    final bytes = await File(path).readAsBytes();
    int brute(int a, int b) {
      var n = 0;
      for (var i = a; i < b; i++) {
        if (bytes[i] == 10) n++;
      }
      return n;
    }

    const chunk = 4096;
    final lf = await LargeFile.open(path, chunkSize: chunk);
    expect('unindexed: count matches brute force', await lf.newlinesIn(100, 30000), brute(100, 30000));
    await lf.whenIndexed(parallelism: 3);
    expect('indexDone after whenIndexed', lf.indexDone, true);
    expect('total lines after indexing', lf.lineCount, brute(0, bytes.length) + 1);
    // Ranges: chunk-aligned, straddling, inside one chunk, whole file, tail.
    final cases = <(int, int)>[
      (0, bytes.length),
      (chunk, chunk * 3),
      (chunk - 5, chunk * 2 + 7),
      (10, 20),
      (chunk + 1, chunk + 2),
      (bytes.length - 100, bytes.length),
      (chunk * 5 + 3, bytes.length - 1),
      (7, 7),
    ];
    for (final (a, b) in cases) {
      expect('indexed count [$a,$b)', await lf.newlinesIn(a, b), brute(a, b));
    }
    await lf.close();

    await _testIndexedLineStarts(dir);

    // Document opened without scanning (the GUI's big-file path): the first
    // insert must build the index and still yield exact line numbers.
    final doc = await Document.open(path, scanOriginalLineFeeds: false);
    expect('unindexed on open', doc.indexDone, false);
    final mid = bytes.length ~/ 2;
    await doc.insert(mid, 'Q');
    expect('index built after first edit', doc.indexDone, true);
    expect('total lines exact after first edit', doc.absoluteLineCount, brute(0, bytes.length) + 1);
    final la = await doc.absoluteLineAt(bytes.length - 1 + 1);
    expect(
      'EOF line number (with insert shift) exact',
      '${la.line}/${la.exact}',
      '${brute(0, bytes.length - 1)}/true',
    );
    await doc.insert(bytes.length - 3 + 1, '\n');
    expect('total lines +1 after distant newline insert', doc.absoluteLineCount, brute(0, bytes.length) + 2);
    await doc.close();
  } finally {
    await dir.delete(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

Future<void> _testIndexedLineStarts(Directory dir) async {
  final cases = <(List<int>, int, List<int>)>[
    ([0x61, 0x0a], 4, [0, 2]),
    ([0x61, 0x0a, 0x62, 0x0a], 2, [0, 2, 4]),
    ([0x61, 0x0a, 0x62, 0x0a, 0x63, 0x63, 0x64, 0x64, 0x0a], 6, [0, 2, 4, 9]),
    ([0x61, 0x0a, 0x62], 2, [0, 2]),
    ([0x61, 0x0a, 0x62, 0x0a, 0x63], 2, [0, 2, 4]),
    ([0x61, 0x0a, 0x62, 0x0a], 1, [0, 2, 4]),
    ([0x61, 0x0a, 0x62], 1, [0, 2]),
  ];
  for (var i = 0; i < cases.length; i++) {
    final (bytes, chunkSize, expected) = cases[i];
    final path = '${dir.path}${Platform.pathSeparator}line_start_$i.txt';
    await File(path).writeAsBytes(bytes);
    final lf = await LargeFile.open(path, chunkSize: chunkSize);
    await lf.whenIndexed(parallelism: 1);
    for (var line = 0; line < expected.length; line++) {
      expect(
        'indexed line start case $i line $line',
        await lf.byteOffsetOfLine(line),
        expected[line],
      );
    }
    await lf.close();
  }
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
