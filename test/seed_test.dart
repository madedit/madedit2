// l10n and keymaps are no longer seeded: a seeded copy is a snapshot of one version's
// content, and from then on it overrides every item changed later (the loader prefers
// the external file). Translations ship with the app and keymap presets are read-only
// shipped content (the override mechanism is settings/keymaps/user.json); neither needs
// a local copy to run.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/settings/config_loader.dart';
import 'package:madedit2/settings/settings_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('madedit2_seed');
    settingsDirOverride = tmp.path;
  });
  tearDown(() {
    settingsDirOverride = null;
    tmp.deleteSync(recursive: true);
  });

  test('seeding does not create l10n or keymaps, but the other configs as before', () async {
    await seedConfigFiles();
    expect(Directory('${tmp.path}/l10n').existsSync(), false);
    expect(Directory('${tmp.path}/keymaps').existsSync(), false);
    expect(File('${tmp.path}/highlight.json').existsSync(), true);
    expect(File('${tmp.path}/menus/main_menu.json').existsSync(), true);
    expect(Directory('${tmp.path}/scripts').existsSync(), true);
  });

  test('a stale keymap identical to the bundled one is cleaned up', () async {
    final dir = Directory('${tmp.path}/keymaps')..createSync(recursive: true);
    final f = File('${dir.path}/default.json');
    f.writeAsBytesSync(
      (await rootBundle.load('assets/keymaps/default.json')).buffer
          .asUint8List(),
    );
    // The user's own override file is not a bundled asset and is never cleaned up.
    final user = File('${dir.path}/user.json')..writeAsStringSync('{}');
    await seedConfigFiles();
    expect(f.existsSync(), false, reason: 'a pure leftover should be removed');
    expect(user.existsSync(), true, reason: 'user.json must not be touched');
  });

  test('a stale l10n file identical to the bundled one is cleaned up', () async {
    final dir = Directory('${tmp.path}/l10n')..createSync(recursive: true);
    final f = File('${dir.path}/app_en.arb');
    f.writeAsBytesSync(
      (await rootBundle.load('assets/l10n/app_en.arb')).buffer.asUint8List(),
    );
    await seedConfigFiles();
    expect(f.existsSync(), false, reason: 'a pure leftover should be removed');
  });

  test('a user-edited l10n file is not touched', () async {
    final dir = Directory('${tmp.path}/l10n')..createSync(recursive: true);
    final f = File('${dir.path}/app_en.arb')
      ..writeAsStringSync('{ "item_new": "My Own Wording" }');
    await seedConfigFiles();
    expect(f.existsSync(), true);
    expect(f.readAsStringSync(), contains('My Own Wording'));
  });
}
