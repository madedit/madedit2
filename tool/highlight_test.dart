// Pure-Dart highlighter headless test:
//   dart run tool/highlight_test.dart

import 'dart:io';
import 'dart:math';

import 'package:madedit2/editor/highlight.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  // The lexer config is data now (assets/highlight.json → settings/highlight.json
  // in the app); tests load the bundled default from the repo directly.
  HighlightConfig.instance = HighlightConfig.fromJsonString(
    File('assets/highlight.json').readAsStringSync(),
  );

  // ── C family: keywords / function calls / numbers / line comments ──
  {
    final h = SimpleHighlighter.forExtension('c');
    final spans = h.highlight(['int main() { return 0; } // hi']).first;
    expect(
      'C line: keyword/function/number/comment',
      _fmt(spans),
      '0-3:kw 4-8:fn 13-19:kw 20-21:num 25-30:cm',
    );
  }

  // ── strings (with escapes) ──
  {
    final h = SimpleHighlighter.forExtension('js');
    final spans = h.highlight([r'const s = "a\"b";']).first;
    // const(0-5 kw) string "a\"b" (10..16)
    expect('JS string with escape', _fmt(spans), '0-5:kw 10-16:str');
  }

  // ── block comment spanning several lines ──
  {
    final h = SimpleHighlighter.forExtension('c');
    final res = h.highlight(['/* aaa', 'bbb', 'c */ x']);
    expect('block comment line 0', _fmt(res[0]), '0-6:cm');
    expect('block comment line 1 (still inside)', _fmt(res[1]), '0-3:cm');
    expect('block comment line 2 (ends)', _fmt(res[2]), '0-4:cm');
  }

  // ── Python: # comment, def keyword, no block comment ──
  {
    final h = SimpleHighlighter.forExtension('py');
    final spans = h.highlight(['def f(): # c']).first;
    // def(0-3 kw) f(4-5 fn, followed by '(') # c (9-12 cm)
    expect('Python def/call/# comment', _fmt(spans), '0-3:kw 4-5:fn 9-12:cm');
  }

  // ── JSON: constants true/false/null + strings ──
  {
    final h = SimpleHighlighter.forExtension('json');
    final spans = h.highlight(['{"k": true}']).first;
    // "k"(1-4 str) true(6-10 const)
    expect('JSON string + constant', _fmt(spans), '1-4:str 6-10:const');
  }

  // ── plain-text extension -> no highlight ──
  {
    final h = highlighterForPath('a.txt');
    expect('plain text not highlighted', _fmt(h.highlight(['int x = 1;']).first), '');
    expect('no extension not highlighted', highlighterForPath('README') is NoHighlighter, true);
  }

  // ── Lua: `--` line comment (so `script (x)` inside a comment is not a
  //    "call"), Lua keywords, no /* */ block comment ──
  {
    final h = SimpleHighlighter.forExtension('lua');
    final res = h.highlight([
      '-- user script (menu) in Lua',
      'local function f(s) return s end',
      '/* not a comment */ nil',
    ]);
    expect('Lua -- full-line comment', _fmt(res[0]), '0-28:cm');
    // local(0-5) function(6-14) f(15-16 fn) return(20-26) end(29-32)
    expect(
      'Lua keyword/call',
      _fmt(res[1]),
      '0-5:kw 6-14:kw 15-16:fn 20-26:kw 29-32:kw',
    );
    // /* */ is plain code here; `not`(3-6) and `a`... `nil`(20-23) → keyword/const
    expect('Lua no block comment', _fmt(res[2]), '3-6:kw 20-23:const');
  }

  // ── unknown extension uses the default config (still has generic keywords) ──
  {
    final h = SimpleHighlighter.forExtension('xyz');
    final spans = h.highlight(['return 1;']).first;
    expect('unknown extension uses default keywords', _fmt(spans), '0-6:kw 7-8:num');
    expect('unknown extension flagged isDefault', h.isDefault, true);
    expect('known extension not isDefault',
        SimpleHighlighter.forExtension('C').isDefault, false);
  }

  // ── JSON tolerance: bad language entries skipped, missing fields default ──
  {
    final cfg = HighlightConfig.fromJson({
      'plainExtensions': ['foo', 42],
      'languages': [
        'junk',
        {'extensions': 'not a list'},
        {
          'extensions': ['q'],
          'keywords': ['kw', 3],
          'hashComment': 'yes', // non-bool -> false
        },
      ],
    });
    expect('bad plain entry skipped', cfg.plainExtensions.join(','), 'foo');
    expect('bad language entry skipped, good one kept', cfg.byExtension.keys.join(','), 'q');
    expect('non-string keyword skipped', cfg.forExt('q').keywords.join(','), 'kw');
    expect('non-bool field uses default', cfg.forExt('q').hashComment, false);
    expect('unlisted extension uses fallback', cfg.forExt('zzz').keywords.isEmpty, true);
  }

  // ── Incremental session: after every random line edit the patched cache must equal a full
  //    re-lex. Snippets open/close block comments so the state cascade past the edit is exercised.
  {
    final rnd = Random(3);
    const snippets = [
      'int x = 1; // c',
      '/* open',
      'still */ return 2;',
      'y = "s"; /* a */ z',
      '',
      'if (a) { b(); }',
      '*/',
      '/*',
      'float f = 1.5;',
    ];
    var doc = [
      for (var i = 0; i < 40; i++) snippets[rnd.nextInt(snippets.length)],
    ];
    final session = SimpleHighlighter.forExtension('c').createSession()!;
    var cache = (await session.open(doc))!;
    Future<List<String>> read(int a, int b) async => doc.sublist(a, b);
    String fmtAll(List<List<HlSpan>> s) => s.map(_fmt).join('|');
    expect(
      'session open == highlight',
      fmtAll(cache),
      fmtAll(SimpleHighlighter.forExtension('c').highlight(doc)),
    );
    var ok = true;
    String? why;
    var edits = 0;
    for (var step = 0; step < 300 && ok; step++) {
      final a = rnd.nextInt(doc.length + 1);
      final b = a + rnd.nextInt(min(3, doc.length - a) + 1);
      final m = rnd.nextInt(3);
      final nl = [
        for (var i = 0; i < m; i++) snippets[rnd.nextInt(snippets.length)],
      ];
      if (a == b && m == 0) continue;
      if (a == 0 && b == doc.length && m == 0) {
        continue; // the editor never empties a file
      }
      doc = [...doc.sublist(0, a), ...nl, ...doc.sublist(b)];
      final p = await session.edit(a, b, nl, read);
      if (p == null) {
        ok = false;
        why = 'edit $step returned null';
        break;
      }
      edits++;
      final delta = m - (b - a);
      cache = [
        ...cache.sublist(0, p.start),
        ...p.lines,
        ...cache.sublist(p.end - delta),
      ];
      final fresh = SimpleHighlighter.forExtension('c').highlight(doc);
      if (fmtAll(cache) != fmtAll(fresh)) {
        ok = false;
        why =
            'step $step (lines $a..$b → +$m, patch ${p.start}..${p.end}) differs';
      }
    }
    expect('SimpleHlSession $edits random line edits == full recompute ${why ?? ''}', ok, true);
    // Cascade past the edited lines: opening a block comment above recolors the lines below.
    final s2 = SimpleHighlighter.forExtension('c').createSession()!;
    var d2 = ['int a;', 'int b;', 'int c; */', 'int d;'];
    await s2.open(d2);
    d2 = ['/* x', ...d2];
    final p2 = await s2.edit(0, 0, ['/* x'], (a, b) async => d2.sublist(a, b));
    expect('inserting /* chains down to the */ line', '${p2!.start}-${p2.end}', '0-4');
    expect('chained line becomes comment color', _fmt(p2.lines[2]), '0-6:cm');
    expect('line with */ fully comment color', _fmt(p2.lines[3]), '0-9:cm');
    expect('line after */ not in patch (state already consistent)', p2.lines.length, 4);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

String _fmt(List<HlSpan> spans) =>
    spans.map((s) => '${s.start}-${s.end}:${_name(s.style)}').join(' ');

String _name(int style) => switch (style) {
  Hl.keyword => 'kw',
  Hl.string => 'str',
  Hl.comment => 'cm',
  Hl.number => 'num',
  Hl.type => 'ty',
  Hl.function => 'fn',
  Hl.constant => 'const',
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
