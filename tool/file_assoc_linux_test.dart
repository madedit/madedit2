// Headless test for the Linux file-association writer
// (lib/settings/file_assoc_linux.dart) — runs on any platform: the external
// commands are captured, only files are written (to a temp XDG_DATA_HOME).
//   dart run tool/file_assoc_linux_test.dart

import 'dart:io';

import 'package:madedit2/settings/file_assoc_linux.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  expect('known extension MIME', linuxMimeFor('py'), 'text/x-python');
  expect('unknown extension custom MIME', linuxMimeFor('nfo'), 'application/x-madedit2-nfo');
  expect('custom detection', linuxIsCustomMime('nfo') && !linuxIsCustomMime('txt'), true);
  {
    final t = Directory.systemTemp.createTempSync('madedit2_fp');
    final info = File('${t.path}/.flatpak-info');
    expect('no .flatpak-info = not sandboxed', isFlatpakSandbox(infoPath: info.path), false);
    info.writeAsStringSync('[Application]\nname=com.madedit.madedit2\n');
    expect('.flatpak-info present = sandboxed', isFlatpakSandbox(infoPath: info.path), true);
    t.deleteSync(recursive: true);
  }

  final dir = await Directory.systemTemp.createTemp('assoc_linux');
  try {
    final cmds = <String>[];
    final a = LinuxAssoc(
      dataHome: dir.path,
      run: (exe, args) async {
        cmds.add('$exe ${args.join(' ')}');
        return (0, '');
      },
    );
    expect('no registrations initially', (await a.query()).length, 0);

    final err = await a.apply(
      {'txt', 'py', 'nfo'},
      exe: '/opt/madedit2/madedit2 app',
      iconPng: [1, 2, 3],
    );
    expect('apply no error', err, null);
    final desktop = await File(a.desktopPath).readAsString();
    expect(
      'desktop Exec quoted + %F',
      desktop.contains('Exec="/opt/madedit2/madedit2 app" %F'),
      true,
    );
    expect(
      'desktop MimeType',
      desktop.contains(
        'MimeType=application/x-madedit2-nfo;text/plain;text/x-python;',
      ),
      true,
    );
    final xml = await File(a.mimeXmlPath).readAsString();
    expect('custom MIME XML glob', xml.contains('<glob pattern="*.nfo"/>'), true);
    expect('custom MIME XML only unknown ones', xml.contains('x-python'), false);
    expect('icon written', await File(a.iconPath).length(), 3);
    expect(
      'query remembers',
      ((await a.query()).toList()..sort()).join(','),
      'nfo,py,txt',
    );
    expect(
      'ran update-mime-database',
      cmds.any((c) => c.startsWith('update-mime-database')),
      true,
    );
    expect(
      'ran update-desktop-database',
      cmds.any((c) => c.startsWith('update-desktop-database')),
      true,
    );
    expect(
      'xdg-mime default per MIME',
      cmds
          .where((c) => c.startsWith('xdg-mime default madedit2.desktop'))
          .length,
      3,
    );

    // Removing the custom one drops the XML.
    cmds.clear();
    final err2 = await a.apply({'txt'}, exe: '/opt/madedit2/madedit2');
    expect('second apply no error', err2, null);
    expect('no custom extension = XML deleted', await File(a.mimeXmlPath).exists(), false);
    expect('query updated', (await a.query()).join(','), 'txt');

    // Command failure surfaces as an error text but files are still written.
    final b = LinuxAssoc(
      dataHome: dir.path,
      run: (exe, args) async => exe == 'xdg-mime' ? (1, 'nope') : (0, ''),
    );
    final err3 = await b.apply({'md'}, exe: '/x');
    expect('command failure reported', err3?.contains('xdg-mime') ?? false, true);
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
