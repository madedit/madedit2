// Headless test for the user keymap overlay (lib/editor/keybinding/user_keymap.dart):
//   dart run tool/user_keymap_test.dart

import 'dart:io';

import 'package:madedit2/editor/keybinding/key_chord.dart';
import 'package:madedit2/editor/keybinding/keymap.dart';
import 'package:madedit2/editor/keybinding/user_keymap.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  // labels
  expect(
    'label ctrl+shift+s',
    chordLabel(parseChord('ctrl+shift+s'), mac: false),
    'Ctrl+Shift+S',
  );
  expect('label pageup', chordLabel(parseChord('alt+pageup'), mac: false), 'Alt+PageUp');
  expect(
    'label sequence',
    chordsLabel(parseChords('ctrl+k ctrl+s'), mac: false),
    'Ctrl+K Ctrl+S',
  );
  expect('label symbol', chordLabel(parseChord('ctrl+/'), mac: false), 'Ctrl+/');
  expect('label uppercase = shift', chordLabel(parseChord('G'), mac: false), 'Shift+G');
  expect(
    'label forced non-mac',
    chordLabel(parseChord('ctrl+s'), mac: false),
    'Ctrl+S',
  );
  // macOS: ctrl in a keymap file means ⌘, control is the physical key;
  // labels use the keyboard glyphs in Apple's ⌃⌥⇧⌘ order.
  expect(
    'mac ctrl→meta',
    parseChord('ctrl+s', isMac: true).canonical,
    'meta+s',
  );
  expect(
    'mac control kept',
    parseChord('control+d', isMac: true).canonical,
    'ctrl+d',
  );
  expect(
    'mac glyphs',
    chordLabel(parseChord('ctrl+shift+s', isMac: true), mac: true),
    '⇧⌘S',
  );
  expect(
    'mac glyphs control+alt',
    chordLabel(parseChord('control+alt+up', isMac: true), mac: true),
    '⌃⌥↑',
  );
  expect(
    'mac sequence',
    chordsLabel(parseChords('ctrl+k ctrl+j', isMac: true), mac: true),
    '⌘K ⌘J',
  );
  expect('non-mac control is also ctrl', parseChord('control+d').canonical, 'ctrl+d');

  // toJson round trip
  final b = KeyBinding(
    chords: parseChords('ctrl+alt+d'),
    command: 'view.gotoTab',
    args: {'n': 2},
    mode: 'normal',
  );
  final back = KeyBinding.fromJson(b.toJson());
  expect('toJson keys', back.chordKey, 'alt+ctrl+d');
  expect('toJson args', back.args?['n'], 2);
  expect('toJson mode', back.mode, 'normal');
  expect('sameAs', back.sameAs(b), true);
  expect('argsEqual null vs {}', b.argsEqual(null), false);
  expect(
    'argsEqual empty',
    KeyBinding(chords: b.chords, command: 'x').argsEqual(const {}),
    true,
  );

  final dir = await Directory.systemTemp.createTemp('user_keymap');
  try {
    final path = '${dir.path}${Platform.pathSeparator}user.json';
    final u = UserKeymap(pathOverride: path);
    var notified = 0;
    u.addListener(() => notified++);
    await u.load();
    expect('missing file = empty', u.bindings.length, 0);

    final preset = [
      KeyBinding(chords: parseChords('ctrl+s'), command: 'edit.save'),
      KeyBinding(chords: parseChords('ctrl+d'), command: 'edit.deleteLine'),
    ];
    await u.add(
      KeyBinding(
        chords: parseChords('ctrl+shift+k'),
        command: 'edit.deleteLine',
      ),
    );
    await u.addRemoval(preset[1]);
    var eff = mergeBindings(preset, u.bindings);
    expect(
      'effective bindings after add + remove',
      bindingsFor(
        eff,
        'edit.deleteLine',
        null,
      ).map((x) => x.chordKey).join(','),
      'ctrl+shift+k',
    );
    expect('save writes file', File(path).existsSync(), true);
    expect('notification count', notified, 3);

    final u2 = UserKeymap(pathOverride: path);
    await u2.load();
    expect('reload matches', u2.bindings.length, 2);
    expect('owns its own', u2.owns(u2.bindings.first), true);
    expect('owns excludes removal marker', u2.owns(preset[1]), false);

    expect(
      'conflict query',
      conflictsFor(eff, 'ctrl+s', null).map((x) => x.command).join(','),
      'edit.save',
    );
    await u.resetCommand('edit.deleteLine', null);
    eff = mergeBindings(preset, u.bindings);
    expect(
      'reset returns to preset',
      bindingsFor(
        eff,
        'edit.deleteLine',
        null,
      ).map((x) => x.chordKey).join(','),
      'ctrl+d',
    );
    await u.clear();
    expect('clear', u.bindings.length, 0);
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
