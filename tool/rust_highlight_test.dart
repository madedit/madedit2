// Headless test for the Rust (tree-sitter) highlighting backend + the byte→line span mapping:
//   Build the native library first: PowerShell `cd rust; cargo build`
//   Then run:                       dart run tool/rust_highlight_test.dart
//
// Initializes RustLib straight from the debug library (the GUI gets it from cargokit; here we point
// at it manually; override the path with the HL_DLL environment variable).
//
// Goes through the FRB bindings + [mapSpansToLines] rather than RustHighlighter, because the latter
// reaches wasm_grammar.dart → config_loader.dart → package:flutter, which plain `dart run` (no
// dart:ui) cannot load.

import 'dart:io';
import 'dart:math';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/hl_span_map.dart';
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

  final lines = [
    '{',
    '  "name": "alice",',
    '  "age": 30,',
    '  "ok": true',
    '}',
  ];
  final spans = _highlight(lines);

  expect('JSON key -> property, string -> string', _fmt(spans[1]), '2-8:prop 10-17:str');
  expect('JSON number -> number', _fmt(spans[2]), '2-7:prop 9-11:num');
  expect('JSON constant -> constant', _fmt(spans[3]), '2-6:prop 8-12:const');
  expect('bracket line not highlighted', _fmt(spans[0]), '');
  expect('supports(json)', rust.supportedLanguage(ext: 'json'), true);
  expect('supports(xyz)', rust.supportedLanguage(ext: 'xyz'), false);

  // Byte ranges from Rust must land on UTF-16 code unit indices (what ParagraphBuilder indexes by),
  // so multi-byte text and astral characters (emoji = 2 code units) must not shift the spans.
  final wide = ['{', '  "名字": "值🎉x",', '  "n": 1', '}'];
  final wideSpans = _highlight(wide);
  final key = wideSpans[1].first, val = wideSpans[1][1];
  expect('multi-byte key cut on char boundary', wide[1].substring(key.start, key.end), '"名字"');
  expect(
    'emoji (astral) does not shift string span',
    wide[1].substring(val.start, val.end),
    '"值🎉x"',
  );

  // The mapping walks the line table with a cursor; repeating the same block must produce the same
  // spans on every copy (catches the cursor drifting across many lines).
  final many = [for (var i = 0; i < 400; i++) ...lines];
  final manySpans = _highlight(many);
  var repeatOk = manySpans.length == many.length;
  for (var i = 0; repeatOk && i < many.length; i++) {
    repeatOk = _fmt(manySpans[i]) == _fmt(spans[i % lines.length]);
  }
  expect('2000 repeated blocks have identical spans', repeatOk, true);

  // Whole-file highlighting goes through the async (Rust worker thread) path; same result.
  final source = many.join('\n');
  final asyncSpans = mapSpansToLines(
    many,
    await rust.highlightOffThread(lang: 'json', source: source),
  );
  expect(
    'highlightOffThread == highlight',
    asyncSpans.map(_fmt).join('|'),
    manySpans.map(_fmt).join('|'),
  );

  // ── Incremental sessions (hl_doc_*): after every random line edit the patched cache must equal
  //    what tree-sitter-highlight produces for the whole new text — this checks both the
  //    line-replacement → InputEdit bookkeeping and the re-implemented capture resolution.
  {
    const snippets = [
      '"k": [1, 2, {"z": null}],',
      '/* c',
      '*/',
      '"s": "a\\"b",',
      '',
      '{',
      '}',
      '"x": tru',
      '"n": -3.5e2,',
      '"名": "值🎉",',
    ];
    final why = await _sessionDiff(
      id: 1,
      lang: 'json',
      wasm: false,
      seed: [for (var i = 0; i < 60; i++) ...lines],
      snippets: snippets,
      steps: 200,
      fresh: (doc) => mapSpansToLines(
        doc,
        rust.highlight(lang: 'json', source: doc.join('\n')),
      ),
    );
    expect('JSON session: random line edits == full recompute ${why ?? ''}', why == null, true);
    rust.hlDocClose(id: 1);
    expect(
      'edit after close returns null',
      await rust.hlDocEdit(
            id: 1,
            startLine: 0,
            oldEndLine: 1,
            newLines: ['{}'],
          ) ==
          null,
      true,
    );
  }

  // Same through a WASM grammar: bundled assets/grammars/ first, then a
  // user-installed settings/grammars/ (either one is fine; skipped if neither).
  var luaDir = Directory('assets/grammars/lua');
  if (!luaDir.existsSync()) luaDir = Directory('settings/grammars/lua');
  if (luaDir.existsSync()) {
    final wasm = File('${luaDir.path}/tree-sitter-lua.wasm').readAsBytesSync();
    final query = File('${luaDir.path}/highlights.scm').readAsStringSync();
    final ok = rust.registerWasmGrammar(lang: 'lua', wasm: wasm, query: query);
    expect('lua wasm grammar registers', ok, true);
    const luaSnippets = [
      'local x = 1 -- c',
      '--[[ block',
      ']]',
      'function f(a, b) return a + b end',
      's = "str" .. \'q\'',
      'if x then y = nil end',
      '',
      'for i = 1, 10 do print(i) end',
      't = { k = true, [2] = 0x1F }',
    ];
    final rnd = Random(11);
    final why = await _sessionDiff(
      id: 2,
      lang: 'lua',
      wasm: true,
      seed: [
        for (var i = 0; i < 300; i++)
          luaSnippets[rnd.nextInt(luaSnippets.length)],
      ],
      snippets: luaSnippets,
      steps: 200,
      fresh: (doc) => mapSpansToLines(
        doc,
        rust.highlightWasm(lang: 'lua', source: doc.join('\n')),
      ),
    );
    expect('lua wasm session: random line edits == full recompute ${why ?? ''}', why == null, true);
    rust.hlDocClose(id: 2);
  } else {
    stdout.writeln('  (wasm session test skipped: neither assets/grammars/lua nor settings/grammars/lua exists)');
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

// Open a session on [seed], apply [steps] random line replacements (drawn from [snippets]),
// keep a cache patched from the session's answers and compare it with [fresh] (a from-scratch
// highlight of the current text) after every edit. Returns null when everything matched, else a
// description of the first mismatch.
Future<String?> _sessionDiff({
  required int id,
  required String lang,
  required bool wasm,
  required List<String> seed,
  required List<String> snippets,
  required int steps,
  required List<List<HlSpan>> Function(List<String> doc) fresh,
}) async {
  String raw(List<List<HlSpan>> s) => s
      .map((l) => l.map((x) => '${x.start}-${x.end}:${x.style}').join(' '))
      .join('|');
  final rnd = Random(7);
  var doc = List<String>.of(seed);
  final full = await rust.hlDocOpen(
    id: id,
    lang: lang,
    wasm: wasm,
    source: doc.join('\n'),
  );
  if (full == null) return 'open returned null';
  var cache = mapSpansToLines(doc, full);
  if (raw(cache) != raw(fresh(doc))) return 'open differs from highlight()';
  for (var step = 0; step < steps; step++) {
    final a = rnd.nextInt(doc.length + 1);
    final b = a + rnd.nextInt(min(4, doc.length - a) + 1);
    final m = rnd.nextInt(4);
    final nl = [
      for (var i = 0; i < m; i++) snippets[rnd.nextInt(snippets.length)],
    ];
    if (a == b && m == 0) continue;
    if (a == 0 && b == doc.length && m == 0) {
      continue; // the editor never empties a file
    }
    doc = [...doc.sublist(0, a), ...nl, ...doc.sublist(b)];
    final p = await rust.hlDocEdit(
      id: id,
      startLine: a,
      oldEndLine: b,
      newLines: nl,
    );
    if (p == null) return 'edit $step returned null';
    final n = p.endLine - p.startLine;
    final patched = List.generate(n, (_) => <HlSpan>[]);
    for (final s in p.spans) {
      patched[s.line - p.startLine].add(HlSpan(s.start, s.end, s.style));
    }
    final delta = m - (b - a);
    cache = [
      ...cache.sublist(0, p.startLine),
      ...patched,
      ...cache.sublist(p.endLine - delta),
    ];
    final f = fresh(doc);
    if (cache.length != f.length) {
      return 'step $step: ${cache.length} lines vs ${f.length}';
    }
    for (var i = 0; i < f.length; i++) {
      if (raw([cache[i]]) != raw([f[i]])) {
        return 'step $step line $i (edit $a..$b → +$m, patch ${p.startLine}..${p.endLine}): '
            'session ${raw([cache[i]])} vs fresh ${raw([f[i]])} text "${doc[i]}"';
      }
    }
  }
  return null;
}

List<List<HlSpan>> _highlight(List<String> lines) => mapSpansToLines(
  lines,
  rust.highlight(lang: 'json', source: lines.join('\n')),
);

String _fmt(List<HlSpan> spans) =>
    spans.map((s) => '${s.start}-${s.end}:${_name(s.style)}').join(' ');

String _name(int style) => switch (style) {
  Hl.string => 'str',
  Hl.number => 'num',
  Hl.constant => 'const',
  Hl.property => 'prop',
  Hl.comment => 'cm',
  Hl.keyword => 'kw',
  _ => '?',
};

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}
