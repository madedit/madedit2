// Verify that a WASM grammar is compatible with the runtime (can load_language) and print the highlight spans.
// After installing a new grammar (or building your own .wasm), use this to headless verify before launching the GUI.
//   First build the native library: PowerShell `cd rust; cargo build`
//   Usage: dart run tool/wasm_grammar_check.dart <wasm> <scm> [lang] [source file]
//     <wasm>    the grammar's .wasm (defaults to assets/grammars/json/tree-sitter-json.wasm)
//     <scm>     the highlights query (defaults to assets/grammars/json/highlights.scm)
//     [lang]    tree_sitter language name (defaults to 'json')
//     [source file]  the example file to highlight (omit -> use the built-in JSON sample)
//   Prints each span's byte range / style id (matching the Hl in lib/editor/highlight.dart) / text.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:madedit2/src/rust/api/highlight.dart' as rust;
import 'package:madedit2/src/rust/frb_generated.dart';

Future<void> main(List<String> args) async {
  const dll = 'rust/target/debug/rust_lib_madedit2.dll';
  if (!File(dll).existsSync()) {
    stdout.writeln('skipped: $dll not found (run `cd rust; cargo build` in PowerShell first)');
    return;
  }
  final wasmPath = args.isNotEmpty
      ? args[0]
      : 'assets/grammars/json/tree-sitter-json.wasm';
  final scmPath = args.length > 1 ? args[1] : 'assets/grammars/json/highlights.scm';
  final lang = args.length > 2 ? args[2] : 'json';
  final source = args.length > 3
      ? await File(args[3]).readAsString()
      : '{\n  "name": "alice",\n  "age": 30,\n  "ok": true\n}\n';

  await RustLib.init(externalLibrary: ExternalLibrary.open(dll));
  final wasm = await File(wasmPath).readAsBytes();
  final query = await File(scmPath).readAsString();

  final ok = rust.registerWasmGrammar(lang: lang, wasm: wasm, query: query);
  stdout.writeln('registerWasmGrammar($lang) = $ok  ($wasmPath)');
  if (!ok) {
    stdout.writeln('✗ wasm still incompatible or query failed to compile');
    exit(1);
  }

  final spans = rust.highlightWasm(lang: lang, source: source);
  // byte range -> extract the original text (slice on UTF-8 boundaries to avoid multi-byte misalignment).
  final bytes = utf8.encode(source);
  stdout.writeln('highlightWasm produced ${spans.length} spans:');
  for (final s in spans) {
    final text = utf8.decode(bytes.sublist(s.start, s.end)).replaceAll('\n', r'\n');
    stdout.writeln('  ${s.start}-${s.end} style=${s.style}  "$text"');
  }
  stdout.writeln(spans.isNotEmpty ? '✓ WASM highlighting works' : '✗ no spans');
}
