// Data-style config files in the external settings/ are layered item by item on the
// bundled defaults: languages/rules added by a new version show up, and the user's
// edits still apply. (settings/ is never overwritten after seeding, so a whole-file
// replacement would mean new content never reaches existing users.)

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/outline.dart';
import 'package:madedit2/settings/config_loader.dart';
import 'package:madedit2/settings/settings_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('madedit2_cfg');
    settingsDirOverride = tmp.path;
  });
  tearDown(() {
    settingsDirOverride = null;
    tmp.deleteSync(recursive: true);
  });

  test('highlight.json: new languages filled in, user-edited languages kept', () async {
    // The user's old file: only dart (with lineComment edited), none of the newer languages.
    File('${tmp.path}/highlight.json').writeAsStringSync(
      jsonEncode({
        'languages': [
          {
            'name': 'dart',
            'extensions': ['dart'],
            'keywords': ['var'],
            'lineComment': '##',
          },
        ],
      }),
    );
    final merged = await loadConfigJsonMerged(
      'highlight.json',
      listById: const {'languages': 'name'},
      mapKeys: const {'default'},
    );
    final cfg = HighlightConfig.fromJson(merged);
    expect(cfg.forExt('dart').lineComment, '##', reason: 'the user edit wins');
    expect(cfg.forExt('py').keywords, contains('def'), reason: 'new bundled language filled in');
    expect(cfg.forExt('json').lineComment, isNotNull);
  });

  test('outline.json: new languages filled in, user edits kept', () async {
    File('${tmp.path}/outline.json').writeAsStringSync(
      jsonEncode({
        'languages': {
          'python': {
            'extensions': ['py'],
            'patterns': [
              {'regex': r'^\s*XXX (\w+)', 'kind': 'function'},
            ],
          },
        },
      }),
    );
    final merged = await loadConfigJsonMerged(
      'outline.json',
      mapKeys: const {'languages'},
    );
    final cfg = OutlineConfig.fromJson(merged);
    // The user's python rules replace the whole set (their regex only matches XXX).
    expect(cfg.forExtension('py')?.patterns.first.regex.pattern, contains('XXX'));
    // The other bundled languages are still there.
    expect(cfg.forExtension('dart'), isNotNull);
    expect(cfg.forExtension('go'), isNotNull);
  });

  test('no external file means the bundled version', () async {
    final merged = await loadConfigJsonMerged(
      'outline.json',
      mapKeys: const {'languages'},
    );
    final cfg = OutlineConfig.fromJson(merged);
    expect(cfg.forExtension('py'), isNotNull);
    expect(cfg.forExtension('dart'), isNotNull);
  });

  test('broken external file → falls back to the bundled version instead of failing entirely', () async {
    File('${tmp.path}/highlight.json').writeAsStringSync('{ not json');
    final merged = await loadConfigJsonMerged(
      'highlight.json',
      listById: const {'languages': 'name'},
    );
    final cfg = HighlightConfig.fromJson(merged);
    expect(cfg.forExt('py').keywords, contains('def'));
  });

  test('with a base snapshot: untouched stale values yield to the new version, edits are kept', () async {
    // The user's external file is a snapshot of an old bundled file: python has the old
    // rules, dart was edited by the user.
    final stale = {
      'languages': {
        'python': {
          'extensions': ['py'],
          'patterns': [
            {'regex': r'^OLD (\w+)', 'kind': 'function'},
          ],
        },
        'dart': {
          'extensions': ['dart'],
          'patterns': [
            {'regex': r'^MINE (\w+)', 'kind': 'function'},
          ],
        },
      },
    };
    File('${tmp.path}/outline.json').writeAsStringSync(jsonEncode(stale));
    // base records the bundled version at that time: python equals the external file
    // (= untouched), dart is different (= edited).
    File('${tmp.path}/outline.base.json').writeAsStringSync(
      jsonEncode({
        'languages': {
          'python': stale['languages']!['python'],
          'dart': {
            'extensions': ['dart'],
            'patterns': [
              {'regex': r'^SHIPPED (\w+)', 'kind': 'function'},
            ],
          },
        },
      }),
    );
    final cfg = OutlineConfig.fromJson(
      await loadConfigJsonMerged('outline.json', mapKeys: const {'languages'}),
    );
    // python untouched → takes the current bundled rules (no longer OLD)
    expect(
      cfg.forExtension('py')?.patterns.first.regex.pattern,
      isNot(contains('OLD')),
    );
    // dart edited → keeps the user's version
    expect(
      cfg.forExtension('dart')?.patterns.first.regex.pattern,
      contains('MINE'),
    );
  });

  test('loading writes a base snapshot for the next version to compare against', () async {
    File('${tmp.path}/outline.json').writeAsStringSync(
      jsonEncode({'languages': <String, Object?>{}}),
    );
    await loadConfigJsonMerged('outline.json', mapKeys: const {'languages'});
    final base = File('${tmp.path}/outline.base.json');
    expect(base.existsSync(), true);
    final j = jsonDecode(base.readAsStringSync()) as Map;
    expect((j['languages'] as Map).containsKey('python'), true);
  });
}
