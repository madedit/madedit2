// Headless test for tree-sitter fold ranges (rust hl_doc_folds), on the
// statically compiled JSON grammar. Talks to the generated FRB API directly
// (rust_highlight.dart pulls in Flutter):
//   cd rust; cargo build   (first)
//   dart run tool/fold_test.dart

import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:madedit2/src/rust/api/highlight.dart' as rust;
import 'package:madedit2/src/rust/frb_generated.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dll =
      Platform.environment['HL_DLL'] ??
      'rust/target/debug/rust_lib_madedit2.dll';
  if (!File(dll).existsSync()) {
    stdout.writeln('skipped: $dll not found (run `cd rust; cargo build` in PowerShell first)');
    return;
  }
  await RustLib.init(externalLibrary: ExternalLibrary.open(dll));

  final lines = <String>[
    '{', // 0
    '  "a": [', // 1
    '    1,', // 2
    '    2', // 3
    '  ],', // 4
    '  "b": {"x": 1},', // 5  (single line: no fold)
    '  "c": {', // 6
    '    "d": 1', // 7
    '  }', // 8
    '}', // 9
  ];
  const id = 7001;
  final spans = await rust.hlDocOpen(
    id: id,
    lang: 'json',
    wasm: false,
    source: lines.join('\n'),
  );
  expect('open succeeds', spans != null, true);
  final folds = rust.hlDocFolds(id: id);
  expect('folds not null', folds != null, true);
  final f = {for (final r in folds!) r.startRow: r.endRow};
  expect('outer object: hides 1..8, keeps }', f[0], 8);
  expect('array: hides 2..3', f[1], 3);
  expect('single-line object not foldable', f.containsKey(5), false);
  expect('inner object: hides 7', f[6], 7);
  expect('one entry per header', folds.length, 3);

  // After an edit the ranges follow the new tree.
  await rust.hlDocEdit(
    id: id,
    startLine: 2,
    oldEndLine: 2,
    newLines: ['    9,', '    8,'],
  );
  final f2 = {for (final r in rust.hlDocFolds(id: id)!) r.startRow: r.endRow};
  expect('array range extends after edit', f2[1], 5);
  expect('outer range extends after edit', f2[0], 10);
  rust.hlDocClose(id: id);
  expect('folds null after close', rust.hlDocFolds(id: id), null);

  // Markdown sections (WASM grammar): a section node ends at column 0 of the
  // next heading's row — that row must stay out of the fold, or folding
  // "## A" would swallow the "## B" heading.
  final mdDir = Directory('assets/grammars/markdown');
  if (mdDir.existsSync()) {
    final ok = rust.registerWasmGrammar(
      lang: 'markdown',
      wasm: File('${mdDir.path}/tree-sitter-markdown.wasm').readAsBytesSync(),
      query: File('${mdDir.path}/highlights.scm').readAsStringSync(),
    );
    expect('markdown grammar registered', ok, true);
    final md = <String>[
      '# Title', // 0
      '', // 1
      '## A', // 2
      'text a', // 3
      '', // 4
      '## B', // 5
      'text b', // 6
    ];
    const mid = 7002;
    final ms = await rust.hlDocOpen(
      id: mid,
      lang: 'markdown',
      wasm: true,
      source: md.join('\n'),
    );
    expect('markdown open succeeds', ms != null, true);
    final mf = {for (final r in rust.hlDocFolds(id: mid)!) r.startRow: r.endRow};
    expect('## A folds to 4, excluding the ## B line', mf[2], 4);
    expect('# Title folds to EOF', mf[0], 6);
    expect('## B folds to 6', mf[5], 6);
    rust.hlDocClose(id: mid);
  } else {
    stdout.writeln('  (markdown fold test skipped: assets/grammars/markdown missing)');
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
