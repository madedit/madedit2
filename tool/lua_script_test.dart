// Headless test for the Lua user-script backend (rust/src/api/lua_script.rs):
//   Build the native library first: PowerShell `cd rust; cargo build`
//   Then run:                       dart run tool/lua_script_test.dart
//
// Same shape as tool/js_script_test.dart (runs go through the engine-agnostic
// sessions in script.rs). The runaway-script case waits out the interrupt
// budget (~10 s).

import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:madedit2/src/rust/api/lua_script.dart' as rust;
import 'package:madedit2/src/rust/api/script.dart' as sess;
import 'package:madedit2/src/rust/frb_generated.dart';

var _pass = 0, _fail = 0;

Future<sess.JsTransformOut> _once(
  String name,
  List<String> lines, {
  int first = 1,
}) async {
  final s = await sess.scriptSessionOpen(engine: 'lua', name: name);
  if (s.error != null) {
    return sess.JsTransformOut(
      lines: const [],
      deleted: const [],
      error: s.error,
    );
  }
  try {
    return await sess.scriptSessionTransformLines(
      id: s.id,
      lines: lines,
      firstLineNo: first,
    );
  } finally {
    sess.scriptSessionClose(id: s.id);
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
  final okErr = rust.luaRegisterScript(
    name: 'trim',
    source: '''
function transform_line(line, line_no)
  local trimmed = line:gsub("%s+\$", "")
  if trimmed == line then return nil end
  return trimmed
end
''',
  );
  expect('valid script registers', okErr, null);
  expect(
    'syntax error reports a message',
    rust.luaRegisterScript(name: 'bad', source: 'function (') != null,
    true,
  );
  expect(
    'missing contract function reports a message',
    rust.luaRegisterScript(name: 'nofn', source: 'local x = 1'),
    'script defines neither transform_line(line, line_no) nor transform_text(text)',
  );

  // ── transform (nil = unchanged) ──
  final out = await _once('trim', ['a  ', 'b', '  c\t ']);
  expect('transform error is null', out.error, null);
  expect('transform result', out.lines.join('|'), 'a|b|  c');

  // line_no is passed as the second argument
  rust.luaRegisterScript(
    name: 'evens',
    source:
        'function transform_line(line, no) if no % 2 == 0 then return "L" .. no end end',
  );
  final evens = await _once('evens', ['a', 'b', 'c', 'd'], first: 7);
  expect('nil=unchanged, line_no correct', evens.lines.join('|'), 'a|L8|c|L10');

  // ── false = delete the line ──
  rust.luaRegisterScript(
    name: 'filter',
    source:
        'function transform_line(l) if l:sub(1,1) == "#" then return false end end',
  );
  final filtered = await _once('filter', ['a', '# x', 'b']);
  expect('false -> deleted flag', filtered.deleted.join(','), 'false,true,false');

  // ── sandbox: io/os absent ──
  rust.luaRegisterScript(
    name: 'sandbox',
    source:
        'function transform_line(l) return tostring(io == nil) .. "," .. tostring(os == nil) end',
  );
  final sb = await _once('sandbox', ['x']);
  expect('sandbox has no io/os', sb.lines.single, 'true,true');

  // ── session state persists + begin/end hooks ──
  rust.luaRegisterScript(
    name: 'counter',
    source: '''
n = 0
began = false
function begin_transform() began = true end
function transform_line(l) n = n + 1 return (began and "" or "?") .. n .. ":" .. l end
''',
  );
  final s = await sess.scriptSessionOpen(engine: 'lua', name: 'counter');
  expect('session opens', s.error, null);
  expect('has_line/has_text', '${s.hasLine}/${s.hasText}', 'true/false');
  final c1 = await sess.scriptSessionTransformLines(
    id: s.id,
    lines: ['a', 'b'],
    firstLineNo: 1,
  );
  final c2 = await sess.scriptSessionTransformLines(
    id: s.id,
    lines: ['c'],
    firstLineNo: 3,
  );
  expect(
    'state persists across calls',
    '${c1.lines.join('|')}|${c2.lines.join('|')}',
    '1:a|2:b|3:c',
  );
  sess.scriptSessionClose(id: s.id);

  // ── transform_text ──
  rust.luaRegisterScript(
    name: 'rev',
    source: 'function transform_text(t) return t:reverse() end',
  );
  final ts = await sess.scriptSessionOpen(engine: 'lua', name: 'rev');
  expect('text-only flags', '${ts.hasLine}/${ts.hasText}', 'false/true');
  final rev = await sess.scriptSessionTransformText(id: ts.id, text: 'abc');
  expect('transform_text result', rev.text, 'cba');
  sess.scriptSessionClose(id: ts.id);

  // ── runtime error -> error carries the line number ──
  rust.luaRegisterScript(
    name: 'boom',
    source:
        'function transform_line(line, no) if line == "x" then error("nope") end return line end',
  );
  final boom = await _once('boom', ['a', 'x'], first: 5);
  expect('runtime error sets error', boom.error != null, true);
  expect('error carries line number', boom.error!.startsWith('line 6:'), true);

  // returning something other than string/nil/false -> error
  rust.luaRegisterScript(
    name: 'badret',
    source: 'function transform_line(l) return 42 end',
  );
  final badret = await _once('badret', ['a']);
  expect(
    'returning a number is a type error',
    badret.error?.contains('want string, nil or false') ?? false,
    true,
  );

  // ── re-registering replaces the source ──
  rust.luaRegisterScript(
    name: 'trim',
    source: 'function transform_line(l) return "v2:" .. l end',
  );
  final v2 = await _once('trim', ['z']);
  expect('re-registration takes effect', v2.lines.single, 'v2:z');

  // ── retain drops uninstalled scripts ──
  rust.luaRetainScripts(names: ['trim']);
  final gone = await sess.scriptSessionOpen(engine: 'lua', name: 'evens');
  expect('removed script reports not registered', gone.error, 'script not registered: evens');

  // ── infinite loop is interrupted (~10 s) ──
  stdout.writeln('  ...infinite loop interrupt test (~10 s)');
  rust.luaRegisterScript(
    name: 'loop',
    source: 'function transform_line(l) while true do end end',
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
