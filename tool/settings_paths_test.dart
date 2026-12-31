// Headless test for the settings-directory resolution (lib/settings/settings_paths.dart):
//   dart run tool/settings_paths_test.dart

import 'dart:io';

import 'package:madedit2/settings/settings_paths.dart';

var _pass = 0, _fail = 0;

void main() {
  String r({
    required String exe,
    bool mac = false,
    bool linux = false,
    Map<String, String> env = const {},
    Set<String> existing = const {},
    String sep = '/',
  }) => resolveSettingsDir(
    exeDir: exe,
    isMacOS: mac,
    isLinux: linux,
    env: env,
    dirExists: existing.contains,
    sep: sep,
  );

  // Portable mode wins everywhere.
  expect(
    'settings/ next to exe is used (Linux)',
    r(
      exe: '/opt/madedit2',
      linux: true,
      env: {'HOME': '/home/u'},
      existing: {'/opt/madedit2/settings'},
    ),
    '/opt/madedit2/settings',
  );
  expect(
    'settings/ next to exe is used (mac bundle)',
    r(
      exe: '/Applications/madedit2.app/Contents/MacOS',
      mac: true,
      env: {'HOME': '/Users/u'},
      existing: {'/Applications/madedit2.app/Contents/MacOS/settings'},
    ),
    '/Applications/madedit2.app/Contents/MacOS/settings',
  );

  // Linux: XDG, then ~/.config, then beside the exe.
  expect(
    'Linux XDG_CONFIG_HOME',
    r(
      exe: '/opt/madedit2',
      linux: true,
      env: {'HOME': '/home/u', 'XDG_CONFIG_HOME': '/home/u/cfg'},
    ),
    '/home/u/cfg/madedit2/settings',
  );
  expect(
    'Linux without XDG -> ~/.config',
    r(exe: '/opt/madedit2', linux: true, env: {'HOME': '/home/u'}),
    '/home/u/.config/madedit2/settings',
  );
  expect(
    'Linux without HOME -> next to exe',
    r(exe: '/opt/madedit2', linux: true),
    '/opt/madedit2/settings',
  );

  // macOS: bundle → Application Support; bare dev run → beside the exe.
  expect(
    'mac bundle → Application Support',
    r(
      exe: '/Applications/madedit2.app/Contents/MacOS',
      mac: true,
      env: {'HOME': '/Users/u'},
    ),
    '/Users/u/Library/Application Support/madedit2/settings',
  );
  expect(
    'mac non-bundle -> next to exe',
    r(
      exe: '/Users/u/dev/build/macos/Debug',
      mac: true,
      env: {'HOME': '/Users/u'},
    ),
    '/Users/u/dev/build/macos/Debug/settings',
  );

  // Windows: always beside the exe.
  expect(
    'Windows -> next to exe',
    r(
      exe: r'C:\Program Files\madedit2',
      env: {'HOME': r'C:\Users\u', 'XDG_CONFIG_HOME': '/nope'},
      sep: r'\',
    ),
    r'C:\Program Files\madedit2\settings',
  );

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
