// Headless test for the QuickJS user-script backend (rust/src/api/script.rs):
//   Build the native library first: PowerShell `cd rust; cargo build`
//   Then run:                       dart run tool/js_script_test.dart
//
// Initializes RustLib straight from the debug library, like
// tool/rust_highlight_test.dart. Note: the runaway-script case waits out the
// full interrupt budget (~10 s), so this test is slower than the others.

import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:madedit2/src/rust/api/script.dart' as rust;
import 'package:madedit2/src/rust/frb_generated.dart';

var _pass = 0, _fail = 0;

/// Open a session on [name], run [lines] through it once, close it.
Future<rust.JsTransformOut> _once(
  String name,
  List<String> lines, {
  int first = 1,
}) async {
  final s = await rust.scriptSessionOpen(engine: 'js', name: name);
  if (s.error != null) {
    return rust.JsTransformOut(
      lines: const [],
      deleted: const [],
      error: s.error,
    );
  }
  try {
    return await rust.scriptSessionTransformLines(
      id: s.id,
      lines: lines,
      firstLineNo: first,
    );
  } finally {
    rust.scriptSessionClose(id: s.id);
  }
}

Future<void> main() async {
  final dll =
      Platform.environment['HL_DLL'] ??
      'rust/target/debug/rust_lib_madedit2.dll';
  if (!File(dll).existsSync()) {
    stdout.writeln('skipped: $dll not found (run `cd rust; cargo build` in PowerShell first)');
    return;
  }
  await RustLib.init(externalLibrary: ExternalLibrary.open(dll));

  // ── registration ──
  final okErr = rust.jsRegisterScript(
    name: 'upper',
    source: '''
function transformLine(line, lineNo) {
  return line.replace(/^(\\s*)(\\w+)/, (m, ws, w) => ws + w.toUpperCase());
}
''',
  );
  expect('valid script registers', okErr, null);
  expect(
    'syntax error reports a message',
    rust.jsRegisterScript(name: 'bad', source: 'function {') != null,
    true,
  );
  expect(
    'missing contract function reports a message',
    rust.jsRegisterScript(name: 'nofn', source: 'var x = 1;'),
    'script defines neither transformLine(line, lineNo) nor transformText(text)',
  );
  expect(
    'transformText alone is valid',
    rust.jsRegisterScript(
      name: 'textonly',
      source:
          'function transformText(t) { return t.split("\\n").sort().join("\\n"); }',
    ),
    null,
  );

  // ── transform ──
  final out = await _once('upper', ['hello world', '  foo bar', '']);
  expect('transform error is null', out.error, null);
  expect('transform result', out.lines.join('|'), 'HELLO world|  FOO bar|');
  expect('deleted all false', out.deleted.any((d) => d), false);

  // null/undefined = unchanged; lineNo is passed as the second argument
  rust.jsRegisterScript(
    name: 'evens',
    source:
        'function transformLine(line, no) { return no % 2 == 0 ? "L" + no : null; }',
  );
  final evens = await _once('evens', ['a', 'b', 'c', 'd'], first: 7);
  expect('null=unchanged, lineNo correct', evens.lines.join('|'), 'a|L8|c|L10');

  // ── false = delete the line ──
  rust.jsRegisterScript(
    name: 'filter',
    source:
        'function transformLine(l) { return l.startsWith("#") ? false : null; }',
  );
  final filtered = await _once('filter', ['a', '# x', 'b']);
  expect('false -> deleted flag', filtered.deleted.join(','), 'false,true,false');
  rust.jsRegisterScript(
    name: 'num',
    source: 'function transformLine(l) { return 42; }',
  );
  expect(
    'other return types are errors',
    (await _once('num', ['a'])).error?.contains('want string, null or false') ??
        false,
    true,
  );

  // ── session: state persists across chunks, begin/end hooks ──
  rust.jsRegisterScript(
    name: 'counter',
    source: '''
var n = 0, began = false;
function beginTransform() { began = true; }
function transformLine(l) { n++; return (began ? "" : "?") + n + ":" + l; }
''',
  );
  final sess = await rust.scriptSessionOpen(engine: 'js', name: 'counter');
  expect('session opens', sess.error, null);
  expect('has_line/has_text', '${sess.hasLine}/${sess.hasText}', 'true/false');
  final c1 = await rust.scriptSessionTransformLines(
    id: sess.id,
    lines: ['a', 'b'],
    firstLineNo: 1,
  );
  final c2 = await rust.scriptSessionTransformLines(
    id: sess.id,
    lines: ['c'],
    firstLineNo: 3,
  );
  expect(
    'state persists across two calls (begin ran too)',
    '${c1.lines.join('|')}|${c2.lines.join('|')}',
    '1:a|2:b|3:c',
  );
  rust.scriptSessionClose(id: sess.id);
  final closed = await rust.scriptSessionTransformLines(
    id: sess.id,
    lines: ['z'],
    firstLineNo: 1,
  );
  expect('call after close is an error', closed.error, 'script session is closed');
  // A fresh session starts the script over.
  final again = await _once('counter', ['q']);
  expect('new session starts fresh', again.lines.single, '1:q');

  // begin hook throws -> open fails
  rust.jsRegisterScript(
    name: 'badbegin',
    source:
        'function beginTransform() { throw new Error("no"); } function transformLine(l) { return l; }',
  );
  final bb = await rust.scriptSessionOpen(engine: 'js', name: 'badbegin');
  expect(
    'begin exception fails open',
    bb.error?.startsWith('beginTransform:') ?? false,
    true,
  );

  // ── transformText ──
  final ts = await rust.scriptSessionOpen(engine: 'js', name: 'textonly');
  expect('text-only flags', '${ts.hasLine}/${ts.hasText}', 'false/true');
  final sorted = await rust.scriptSessionTransformText(
    id: ts.id,
    text: 'b\na\nc',
  );
  expect('transformText result', sorted.text, 'a\nb\nc');
  final noline = await rust.scriptSessionTransformLines(
    id: ts.id,
    lines: ['a'],
    firstLineNo: 1,
  );
  expect('lines call without transformLine is an error', noline.error != null, true);
  rust.scriptSessionClose(id: ts.id);
  rust.jsRegisterScript(
    name: 'textnull',
    source: 'function transformText(t) { return null; }',
  );
  final tn = await rust.scriptSessionOpen(engine: 'js', name: 'textnull');
  final same = await rust.scriptSessionTransformText(id: tn.id, text: 'x');
  expect('transformText returning null = unchanged', '${same.text}/${same.error}', 'null/null');
  rust.scriptSessionClose(id: tn.id);

  // ── runtime exception -> error carries the line number ──
  rust.jsRegisterScript(
    name: 'boom',
    source:
        'function transformLine(line, no) { if (line == "x") throw new Error("nope"); return line; }',
  );
  final boom = await _once('boom', ['a', 'x'], first: 5);
  expect('runtime exception sets error', boom.error != null, true);
  expect('error carries line number', boom.error!.startsWith('line 6:'), true);
  expect('lines empty on error', boom.lines.isEmpty, true);

  // ── re-registering replaces the source ──
  rust.jsRegisterScript(
    name: 'upper',
    source: 'function transformLine(l) { return "v2:" + l; }',
  );
  final v2 = await _once('upper', ['z']);
  expect('re-registration takes effect', v2.lines.single, 'v2:z');

  // ── retain drops uninstalled scripts ──
  rust.jsRetainScripts(names: ['upper']);
  final gone = await rust.scriptSessionOpen(engine: 'js', name: 'evens');
  expect('removed script reports not registered', gone.error, 'script not registered: evens');

  // ── infinite loop is interrupted (waits out the interrupt budget, ~10 s) ──
  stdout.writeln('  ...infinite loop interrupt test (~10 s)');
  rust.jsRegisterScript(
    name: 'loop',
    source: 'function transformLine(l) { while (true) {} }',
  );
  final sw = Stopwatch()..start();
  final looped = await _once('loop', ['a']);
  sw.stop();
  expect('infinite loop interrupted', looped.error != null, true);
  expect('interrupted within budget (<30s)', sw.elapsed.inSeconds < 30, true);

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
