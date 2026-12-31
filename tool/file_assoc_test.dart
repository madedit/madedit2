// Headless test for the file-association helpers:
//   dart run tool/file_assoc_test.dart
//
// normalizeExt is pure; the registry wrapper (util/win_registry.dart, ffi)
// is exercised for real against a scratch key HKCU\Software\madedit2_test_*
// — never the real Classes tree — and cleans up after itself. The
// query/apply flows on Classes stay manual (via the dialog).

import 'dart:io';

import 'package:madedit2/settings/file_assoc.dart';
import 'package:madedit2/util/win_registry.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── normalizeExt (pure function) ──
  expect('lowercase + strip dot', normalizeExt('.TXT'), 'txt');
  expect('trim whitespace', normalizeExt('  md '), 'md');
  expect('valid chars', normalizeExt('c++x'), 'c++x');
  expect('empty rejected', normalizeExt(''), null);
  expect('dot only rejected', normalizeExt('.'), null);
  expect('path chars rejected', normalizeExt(r'a\b'), null);
  expect('inner whitespace rejected', normalizeExt('a b'), null);
  expect('too long rejected', normalizeExt('x' * 20), null);
  expect('quote rejected', normalizeExt("a'b"), null);

  // ── win_registry round trip (real registry, scratch key, self-cleaning) ──
  if (!Platform.isWindows) {
    stdout.writeln('(not Windows: registry round-trip test skipped)');
  } else {
    final scratch = 'Software\\madedit2_test_$pid';
    try {
      expect('scratch absent initially', regKeyExists(hkeyCurrentUser, scratch), false);
      expect(
        'write default value (creates key)',
        regSetString(hkeyCurrentUser, '$scratch\\sub', null, 'dv'),
        true,
      );
      expect(
        'write named value',
        regSetString(hkeyCurrentUser, '$scratch\\sub', 'name1', 'v1'),
        true,
      );
      expect('key exists', regKeyExists(hkeyCurrentUser, '$scratch\\sub'), true);
      expect(
        'named value exists',
        regValueExists(hkeyCurrentUser, '$scratch\\sub', 'name1'),
        true,
      );
      expect(
        'missing value not found',
        regValueExists(hkeyCurrentUser, '$scratch\\sub', 'nope'),
        false,
      );
      // `*` is a literal key name (no glob issue via ffi) — the association verb lives under Classes\*\shell.
      expect(
        'literal * subkey can be created',
        regSetString(hkeyCurrentUser, '$scratch\\*\\shell', null, 'star'),
        true,
      );
      final subs = regEnumSubKeys(hkeyCurrentUser, scratch)..sort();
      expect('enumerate subkeys', subs.join(','), '*,sub');
      expect(
        'delete named value',
        regDeleteValue(hkeyCurrentUser, '$scratch\\sub', 'name1'),
        true,
      );
      expect(
        'not found after delete',
        regValueExists(hkeyCurrentUser, '$scratch\\sub', 'name1'),
        false,
      );
      expect(
        'deleting a missing value succeeds',
        regDeleteValue(hkeyCurrentUser, '$scratch\\sub', 'name1'),
        true,
      );
      expect('delete tree recursively', regDeleteTree(hkeyCurrentUser, scratch), true);
      expect('absent after delete', regKeyExists(hkeyCurrentUser, scratch), false);
      expect('deleting a missing tree succeeds', regDeleteTree(hkeyCurrentUser, scratch), true);
    } finally {
      regDeleteTree(hkeyCurrentUser, scratch); // safety net on failures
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
