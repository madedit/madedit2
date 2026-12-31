// Upgrading bundled scripts: untouched ones are updated in place, edited ones are
// kept and the new version is parked as .new. (A plain "copy only if missing"
// would mean fixed scripts never reach existing users.)

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/settings/config_loader.dart';
import 'package:madedit2/settings/settings_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('madedit2_scripts');
    settingsDirOverride = tmp.path;
    scriptsWithNewVersion = const [];
  });
  tearDown(() {
    settingsDirOverride = null;
    tmp.deleteSync(recursive: true);
  });

  File local(String name) => File('${tmp.path}/scripts/$name');
  Future<String> bundled(String name) =>
      rootBundle.loadString('assets/scripts/$name');

  test('first run: scripts are seeded and a seed copy is kept', () async {
    await seedConfigFiles();
    expect(local('to_upper.js').existsSync(), true);
    expect(File('${tmp.path}/scripts/.seeded/to_upper.js').existsSync(), true);
    expect(scriptsWithNewVersion, isEmpty);
  });

  test('untouched → updated to the new version without bothering the user', () async {
    await seedConfigFiles();
    // Simulate an old version: both the user's file and the seed copy hold old content.
    local('to_upper.js').writeAsStringSync('// old version\n');
    File('${tmp.path}/scripts/.seeded/to_upper.js')
        .writeAsStringSync('// old version\n');

    await seedConfigFiles();
    expect(local('to_upper.js').readAsStringSync(), await bundled('to_upper.js'),
        reason: 'an untouched script should be updated');
    expect(local('to_upper.js.new').existsSync(), false);
    expect(scriptsWithNewVersion, isEmpty);
  });

  test('edited → the user\'s copy is kept, the new version is parked as .new and reported', () async {
    await seedConfigFiles();
    // The user edited it (differs from the seed copy) and the bundled version moved
    // on too (the seed copy is old).
    local('to_upper.js').writeAsStringSync('// MY OWN EDIT\n');
    File('${tmp.path}/scripts/.seeded/to_upper.js')
        .writeAsStringSync('// old version\n');

    await seedConfigFiles();
    expect(local('to_upper.js').readAsStringSync(), contains('MY OWN EDIT'),
        reason: 'the user\'s version must stay untouched');
    expect(local('to_upper.js.new').readAsStringSync(),
        await bundled('to_upper.js'));
    expect(scriptsWithNewVersion, contains('to_upper.js'));
  });

  test('"keep mine" records this version → the next start neither parks .new nor reports it', () async {
    await seedConfigFiles();
    local('to_upper.js').writeAsStringSync('// MY OWN EDIT\n');
    File('${tmp.path}/scripts/.seeded/to_upper.js')
        .writeAsStringSync('// old version\n');
    await seedConfigFiles();
    expect(local('to_upper.js.new').existsSync(), true);

    // What the shell's "keep mine" does: record the dismissed bundled bytes
    // next to the seed copies and drop the .new.
    local('to_upper.js.new')
        .copySync('${tmp.path}/scripts/.seeded/to_upper.js.dismissed');
    local('to_upper.js.new').deleteSync();
    scriptsWithNewVersion = const [];

    await seedConfigFiles();
    expect(local('to_upper.js.new').existsSync(), false,
        reason: 'the same bundled version must not be parked again');
    expect(scriptsWithNewVersion, isEmpty);
    expect(local('to_upper.js').readAsStringSync(), contains('MY OWN EDIT'));

    // A newer bundled version (≠ the dismissed bytes) asks again.
    File('${tmp.path}/scripts/.seeded/to_upper.js.dismissed')
        .writeAsStringSync('// some even older dismissed version\n');
    await seedConfigFiles();
    expect(local('to_upper.js.new').existsSync(), true);
    expect(scriptsWithNewVersion, contains('to_upper.js'));
  });

  test('an unhandled .new is still reported on the next start', () async {
    await seedConfigFiles();
    local('to_upper.js').writeAsStringSync('// MY OWN EDIT\n');
    local('to_upper.js.new').writeAsStringSync('// pending\n');

    await seedConfigFiles();
    expect(scriptsWithNewVersion, contains('to_upper.js'));
  });

  test('the user\'s own scripts are completely unaffected', () async {
    await seedConfigFiles();
    local('my_own.js').writeAsStringSync('// mine\n');
    await seedConfigFiles();
    expect(local('my_own.js').readAsStringSync(), '// mine\n');
    expect(local('my_own.js.new').existsSync(), false);
  });
}
