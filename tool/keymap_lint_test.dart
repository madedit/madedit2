// Keymap lint: checks every shipped preset on every platform for the
// mistakes that are silent at runtime — a typo'd command name, a chord bound
// twice (the first one is dead), a command that lost its binding on one
// platform when a `when: platform …` pair was edited.
//   dart run tool/keymap_lint_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/keybinding/commands.dart';
import 'package:madedit2/editor/keybinding/key_chord.dart';
import 'package:madedit2/editor/keybinding/keymap.dart';

const _presets = ['default', 'vim'];
const _platforms = ['windows', 'linux', 'macos'];

// Commands a preset may bind on one platform only: the chord is taken by the
// OS elsewhere, or the command has a platform-specific counterpart.
const _platformOnly = <String>{};

var _pass = 0, _fail = 0;

void _ok(String what) {
  _pass++;
  print('  ✓ $what');
}

void _bad(String what, List<String> details) {
  _fail++;
  print('  ✗ $what');
  for (final d in details) {
    print('      $d');
  }
}

Future<Map<String, Object?>> _fetch(String name) async =>
    (jsonDecode(await File('assets/keymaps/$name.json').readAsString()) as Map)
        .cast<String, Object?>();

void main() async {
  final known = CommandRegistry.defaults().names.toSet();

  for (final preset in _presets) {
    print('── $preset ──');
    final km = await loadKeymapByName(preset, _fetch);
    final macKm = await loadKeymapByName(preset, _fetch, isMac: true);

    // 1. Every command name is registered (a typo binds a key to nothing).
    {
      final unknown = <String>{
        for (final b in km.bindings)
          if (!b.isRemoval && !known.contains(b.command)) b.command,
      };
      unknown.isEmpty
          ? _ok('all command names registered')
          : _bad('command names without a registered command', unknown.toList()..sort());
    }

    // 2. No chord is bound twice with the same reach (same mode, same
    //    `when`): the resolver keeps the last one, so the first is dead code.
    for (final platform in _platforms) {
      final bindings = activeOnPlatform(
        platform == 'macos' ? macKm.bindings : km.bindings,
        platform,
      ).where((b) => !b.isRemoval);
      final seen = <String, KeyBinding>{};
      final dead = <String>[];
      for (final b in bindings) {
        final key = '${b.mode}|${b.when}|${b.chordKey}';
        final prev = seen[key];
        if (prev != null && prev.command != b.command) {
          dead.add(
            '${chordsLabel(b.chords)} '
            '[${b.mode ?? 'global'}${b.when == null ? '' : ', ${b.when}'}]: '
            '${prev.command} shadowed by ${b.command}',
          );
        }
        seen[key] = b;
      }
      dead.isEmpty
          ? _ok('$platform: no silently shadowed bindings')
          : _bad('$platform: bindings silently shadowed', dead);
    }

    // 3. A command bound on one platform is bound on all of them — catches
    //    "edited the non-macOS half of a `when: platform` pair only".
    {
      final byPlatform = <String, Set<String>>{};
      for (final platform in _platforms) {
        byPlatform[platform] = {
          for (final b in activeOnPlatform(
            platform == 'macos' ? macKm.bindings : km.bindings,
            platform,
          ))
            if (!b.isRemoval) b.command,
        };
      }
      final all = byPlatform.values.expand((s) => s).toSet();
      final gaps = <String>[];
      for (final cmd in all) {
        if (_platformOnly.contains(cmd)) continue;
        final missing = _platforms.where((p) => !byPlatform[p]!.contains(cmd));
        if (missing.isNotEmpty) {
          gaps.add('$cmd: no binding on ${missing.join('/')}');
        }
      }
      gaps.isEmpty
          ? _ok('every command bound on all three platforms')
          : _bad('some commands unbound on some platforms', gaps..sort());
    }

    // 4. Modal presets: report where a mode binding shadows a global one, so
    //    the intent is visible (mode-specific wins — see Resolver).
    if (km.defaultMode != null) {
      final globals = <String, KeyBinding>{};
      for (final b in km.bindings) {
        if (b.mode == null && !b.isRemoval) globals[b.chordKey] = b;
      }
      final shadows = <String>[];
      for (final b in km.bindings) {
        if (b.mode == null || b.isRemoval) continue;
        final g = globals[b.chordKey];
        if (g != null && g.command != b.command) {
          shadows.add(
            '${chordsLabel(b.chords)}: ${b.mode} = ${b.command}, '
            'other modes = ${g.command}',
          );
        }
      }
      print(
        shadows.isEmpty
            ? '  · no mode-specific binding shadows a global one'
            : '  · mode-specific shadows global (expected, listed only):',
      );
      for (final s in shadows) {
        print('      $s');
      }
    }
  }

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) exitCode = 1;
}
