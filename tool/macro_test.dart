// Headless test for keyboard macros (lib/editor/macro.dart):
//   dart run tool/macro_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/macro.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  // ── JSON round trip, lenient parse ──
  {
    final m = Macro('demo', [
      const MacroCommand('caret.lineEnd'),
      const MacroCommand('caret.wordRight', count: 3),
      const MacroCommand('view.gotoTab', args: {'n': 2}),
      const MacroInsert('hello\n'),
      const MacroKey('backspace'),
    ]);
    final back = Macro.fromJson(
      jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>,
    );
    expect('name', back.name, 'demo');
    expect('step count', back.steps.length, 5);
    expect('count preserved', (back.steps[1] as MacroCommand).count, 3);
    expect('args preserved', (back.steps[2] as MacroCommand).args?['n'], 2);
    expect('text preserved', (back.steps[3] as MacroInsert).text, 'hello\n');
    expect('key preserved', (back.steps[4] as MacroKey).key, 'backspace');
    final bad = Macro.fromJson({
      'name': 'x',
      'steps': [
        {'type': 'key', 'key': 'nope'},
        {'type': 'insert', 'text': ''},
        {'type': 'command', 'name': 'caret.left'},
        'garbage',
      ],
    });
    expect('bad step skipped', bad.steps.length, 1);
  }

  // ── recorder: merge typing, skip unrecordable ──
  {
    final r = MacroRecorder();
    r.add(const MacroInsert('ignored')); // not recording
    expect('not recording ignores steps', r.stepCount, 0);
    r.start();
    r.add(const MacroInsert('a'));
    r.add(const MacroInsert('b'));
    r.add(const MacroCommand('macro.record'));
    r.add(const MacroCommand('edit.undo'));
    r.add(const MacroCommand('caret.down'));
    r.add(const MacroInsert('c'));
    final m = r.stop()!;
    expect('consecutive typing merged, excluded commands ignored', m.steps.length, 3);
    expect('merged text', (m.steps[0] as MacroInsert).text, 'ab');
    expect('last updated', identical(r.last, m), true);
    r.start();
    expect('empty recording returns null', r.stop(), null);
    expect('empty recording keeps last', identical(r.last, m), true);
    expect('not recording after stop', r.recording, false);
  }

  // ── store ──
  {
    final dir = await Directory.systemTemp.createTemp('macro_test');
    try {
      final store = MacroStore(dir.path);
      expect('empty dir list', (await store.list()).length, 0);
      await store.save(Macro('B two', [const MacroInsert('x')]));
      await store.save(Macro('a one', [const MacroKey('tab')]));
      expect('list sorted (case-insensitive)', (await store.list()).join('|'), 'a one|B two');
      final got = await store.load('B two');
      expect('load back', (got?.steps.single as MacroInsert).text, 'x');
      expect('missing returns null', await store.load('zzz'), null);
      await store.delete('a one');
      expect('list after delete', (await store.list()).join('|'), 'B two');
      expect('bad name', MacroStore.validName('a/b'), false);
      expect('bad name (empty)', MacroStore.validName(''), false);
      expect('good name', MacroStore.validName('my macro 1'), true);
    } finally {
      await dir.delete(recursive: true);
    }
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
