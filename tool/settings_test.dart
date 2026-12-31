// Headless test for the user settings (lib/settings/app_settings.dart):
//   dart run tool/settings_test.dart
//
// Covers the JSON round-trip, range clamping / bad-value fallback, color parsing, listeners, and
// load/save against a temporary settings directory (the real `<exe>/settings/` is never touched).

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/settings_paths.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final tmp = await Directory.systemTemp.createTemp('madedit2_settings');
  settingsDirOverride = tmp.path;

  // Defaults are the values the code used to hard-code.
  final d = AppSettings();
  expect('default whole-file highlight cap 4MB', d.wholeFileHlMaxBytes, 4 << 20);
  expect('default auto-index cap 64MB', d.autoIndexMaxBytes, 64 << 20);
  expect('default auto stash cap 32MB', d.autoStashMaxBytes, 32 << 20);
  expect('default debounce 120ms', d.wholeFileHlDebounceMs, 120);
  expect('default font size/line height (140%)', '${d.fontSize}/${d.lineHeight}', '16.0/22.4');
  expect('default keymap', d.keymap, 'default');
  expect('default locale = follow system', d.locale, '');

  // Round-trip: encode → decode → same values.
  final a = AppSettings()
    ..wholeFileHlMaxMB = 16
    ..wholeFileHlDebounceMs = 300
    ..autoIndexMaxMB = 128
    ..autoStashMaxMB = 64
    ..encodingSampleKB = 256
    ..fontFamily = 'Cascadia Mono'
    ..fontSize = 15.5
    ..lineHeightPercent = 150
    ..themeMode = 'light'
    ..keymap = 'vim'
    ..locale = 'ja'
    ..logToFile = true
    ..saveTrimTrailingWhitespace = true
    ..saveEnsureFinalNewline = true;
  a.dark.bg = 0xFF102030;
  a.dark.syntax[Hl.keyword] = 0xFFAABBCC;
  a.light.selection = 0x8800FF00;
  a.light.currentLine = 0x22112233;
  final b = AppSettings()..applyJson(jsonDecode(jsonEncode(a.toJson())) as Map);
  expect(
    'round-trip: thresholds',
    '${b.wholeFileHlMaxMB}/${b.autoIndexMaxMB}/${b.wholeFileHlDebounceMs}',
    '16/128/300',
  );
  expect('round-trip: encoding sample', b.encodingSampleKB, 256);
  expect('round-trip: auto stash cap', b.autoStashMaxMB, 64);
  expect(
    'round-trip: save behavior',
    '${b.saveTrimTrailingWhitespace}/${b.saveEnsureFinalNewline}',
    'true/true',
  );
  expect(
    'save behavior defaults false',
    '${d.saveTrimTrailingWhitespace}/${d.saveEnsureFinalNewline}',
    'false/false',
  );

  // Session (window/tabs) round-trip — note _copyFrom deliberately skips it.
  {
    final sa = AppSettings()
      ..winX = 10
      ..winY = 20
      ..winW = 800
      ..winH = 600
      ..winMaximized = true
      ..sessionLayout = 'R(1;2)'
      ..sessionActiveId = 2
      ..sessionFiles = [
        SessionFile(
          id: 1,
          path: r'C:\a.txt',
          caret: 5,
          anchor: 3,
          bookmarks: [0, 42, 7],
        ),
        SessionFile(id: 2, path: r'C:\b.txt', encoding: 'Big5', wrap: 'off'),
      ];
    final sb = AppSettings()
      ..applyJson(jsonDecode(jsonEncode(sa.toJson())) as Map);
    expect(
      'session round-trip: window',
      '${sb.winX}/${sb.winY}/${sb.winW}/${sb.winH}/${sb.winMaximized}',
      '10.0/20.0/800.0/600.0/true',
    );
    expect(
      'session round-trip: layout/active',
      '${sb.sessionLayout}/${sb.sessionActiveId}',
      'R(1;2)/2',
    );
    expect(
      'session round-trip: files',
      sb.sessionFiles
          .map((f) => '${f.id}:${f.path}:${f.caret}:${f.anchor}:${f.encoding}')
          .join('|'),
      r'1:C:\a.txt:5:3:null|2:C:\b.txt:0:0:Big5',
    );
    // _copyFrom skips session: a settings-page draft can't clobber it.
    final sc = AppSettings.from(sa);
    expect('session is skipped by _copyFrom', sc.sessionFiles.isEmpty, true);
    // Bad entries dropped, not fatal.
    final sd = AppSettings()
      ..applyJson({
        'session': {
          'files': [
            {'path': ''},
            {'id': 3, 'path': r'C:\ok.txt'},
            'junk',
          ],
        },
      });
    expect('bad session entries are skipped', sd.sessionFiles.single.path, r'C:\ok.txt');
    // Editor bookmarks (line-start offsets) ride along; junk is filtered.
    expect(
      'session round-trip: bookmarks',
      sb.sessionFiles.first.bookmarks.join(','),
      '0,42,7',
    );
    expect('no bookmarks = empty list', sb.sessionFiles[1].bookmarks.isEmpty, true);
    expect('per-tab wrap override round-trips', sb.sessionFiles[1].wrap, 'off');
    expect('no override = null (follows global)', sb.sessionFiles[0].wrap, null);
    final se = AppSettings()
      ..applyJson({
        'session': {
          'files': [
            {
              'path': r'C:\x.txt',
              'bookmarks': [3, 'junk', -1, 9],
            },
          ],
        },
      });
    expect('bad bookmark entries are skipped', se.sessionFiles.single.bookmarks.join(','), '3,9');
  }

  // Recent files: round-trip, cap, junk filtering, and (like session) not
  // copied by _copyFrom.
  {
    final ra = AppSettings()
      ..recentFiles = [
        for (var i = 0; i < 15; i++)
          r'C:\r'
              '$i.txt',
      ];
    final rb = AppSettings()
      ..applyJson(jsonDecode(jsonEncode(ra.toJson())) as Map);
    expect(
      'recent round-trip (clamped to 10 on load)',
      rb.recentFiles.length,
      AppSettings.recentFilesMax,
    );
    expect('recent order preserved', rb.recentFiles.first, r'C:\r0.txt');
    expect(
      'recent is skipped by _copyFrom',
      AppSettings.from(ra).recentFiles.isEmpty,
      true,
    );
    final rc = AppSettings()
      ..applyJson({
        'recent': {
          'files': [r'C:\ok.txt', 42, null, r'C:\ok2.txt'],
        },
      });
    expect('bad recent entries are skipped', rc.recentFiles.join('|'), r'C:\ok.txt|C:\ok2.txt');
    expect('missing recent section = empty list', AppSettings().recentFiles.isEmpty, true);
  }

  // Extension → syntax table: round-trip, normalisation, bad entries dropped,
  // and (like session) not copied by _copyFrom.
  {
    final xa = AppSettings()..syntaxByExt = {'vue': 'html', 'nfo': 'plain'};
    final xb = AppSettings()
      ..applyJson(jsonDecode(jsonEncode(xa.toJson())) as Map);
    expect('syntaxByExt round-trip', jsonEncode(xb.syntaxByExt), '{"vue":"html","nfo":"plain"}');
    expect('syntaxByExt default empty', AppSettings().syntaxByExt.isEmpty, true);
    expect('syntaxByExt is skipped by _copyFrom', AppSettings.from(xa).syntaxByExt.isEmpty, true);
    final xc = AppSettings()
      ..applyJson({
        'syntax': {
          'extensions': {' VUE ': ' html ', '': 'x', 'bad': 3, 'nfo': ''},
        },
      });
    expect('syntaxByExt normalized + bad entries skipped', jsonEncode(xc.syntaxByExt), '{"vue":"html"}');
    final xd = AppSettings()..applyJson({'syntax': {'extensions': 'junk'}});
    expect('syntaxByExt non-object = empty', xd.syntaxByExt.isEmpty, true);
  }

  // Donation flag: round-trip, default, and (like session) not copied by _copyFrom.
  {
    final da = AppSettings()..donateHidden = true;
    final db = AppSettings()
      ..applyJson(jsonDecode(jsonEncode(da.toJson())) as Map);
    expect('donation round-trip', db.donateHidden, true);
    expect('donation default false', AppSettings().donateHidden, false);
    expect(
      'donation is skipped by _copyFrom (reset to defaults does not bring the button back)',
      AppSettings.from(da).donateHidden,
      false,
    );
    final dc = AppSettings()
      ..applyJson({
        'donation': {'hideButton': 'junk'},
      });
    expect('bad donation value falls back to false', dc.donateHidden, false);
  }

  // previewThemeMode: live color-mode preview (notify, no save).
  {
    final p = AppSettings();
    var notified = 0;
    p.addListener(() => notified++);
    p.previewThemeMode(
      'dark',
    ); // away from the default, or there is nothing to apply
    expect('previewThemeMode applies and notifies', '${p.themeMode}/$notified', 'dark/1');
    p.previewThemeMode('junk');
    expect('previewThemeMode rejects bad value', p.themeMode, 'dark');
    p.previewThemeMode('dark');
    expect('previewThemeMode same value does not re-notify', notified, 1);
    p.previewUiScale(1.3);
    expect('previewUiScale applies and notifies', '${p.uiScale}/$notified', '1.3/2');
    p.previewUiScale(99);
    expect('previewUiScale clamps to max', p.uiScale, AppSettings.uiScaleMax);
  }

  // Locale: settings written before the zh_TW rename stored 'zh-Hant'.
  {
    final le = AppSettings()
      ..applyJson({
        'startup': {'locale': 'zh-Hant'},
      });
    expect('legacy locale zh-Hant folds into zh_TW', le.locale, 'zh_TW');
    final lf = AppSettings()
      ..applyJson({
        'startup': {'locale': 'zh_TW'},
      });
    expect('new locale zh_TW accepted as is', lf.locale, 'zh_TW');
  }
  expect(
    'round-trip: font',
    '${b.fontFamily}/${b.fontSize}/${b.lineHeightPercent}/${b.lineHeight}',
    'Cascadia Mono/15.5/150/23.25',
  );
  // Quick zoom is per tab (SessionFile.zoom); AppSettings only steps it.
  {
    var z = 1.0;
    z = AppSettings.stepZoom(z, 1);
    expect('zoom in one step = +10%', z, 1.1);
    z = AppSettings.stepZoom(AppSettings.stepZoom(z, 1), 1);
    expect('accumulation has no float drift', z, 1.3);
    expect('reset to 100%', AppSettings.stepZoom(z, 0), 1.0);
    for (var i = 0; i < 100; i++) {
      z = AppSettings.stepZoom(z, -1);
    }
    expect('zoom out clamps to min', z, AppSettings.fontZoomMin);
    for (var i = 0; i < 100; i++) {
      z = AppSettings.stepZoom(z, 1);
    }
    expect('zoom in clamps to max', z, AppSettings.fontZoomMax);

    final sf = SessionFile(id: 1, path: 'a.txt', zoom: 1.3);
    expect('session zoom round-trip',
        SessionFile.fromJson(sf.toJson())!.zoom, 1.3);
    expect('100% zoom not written',
        SessionFile(id: 1, path: 'a.txt').toJson().containsKey('zoom'), false);
    expect('missing session zoom = 1.0',
        SessionFile.fromJson({'path': 'a.txt'})!.zoom, 1.0);
    expect('bad session zoom clamps to max',
        SessionFile.fromJson({'path': 'a.txt', 'zoom': 99})!.zoom,
        AppSettings.fontZoomMax);
    expect('old global font.zoom is ignored',
        (AppSettings()..applyJson({'font': {'zoom': 2}})).toJson()['font']
            is Map &&
            !((AppSettings()..applyJson({'font': {'zoom': 2}})).toJson()['font']
                    as Map)
                .containsKey('zoom'),
        true);
  }
  expect('round-trip: theme mode', b.themeMode, 'light');
  expect('round-trip: dark editor colors', b.dark.bg.toRadixString(16), 'ff102030');
  expect(
    'round-trip: dark syntax colors',
    b.dark.syntax[Hl.keyword]!.toRadixString(16),
    'ffaabbcc',
  );
  expect(
    'round-trip: light selection (with alpha)',
    b.light.selection.toRadixString(16),
    '8800ff00',
  );
  expect(
    'round-trip: light current line (with alpha)',
    b.light.currentLine.toRadixString(16),
    '22112233',
  );
  // Settings written before currentLine existed keep the theme default.
  expect(
    'missing currentLine falls back to default',
    AppSettings().light.currentLine.toRadixString(16),
    'a000000',
  );
  expect(
    'light default selection color',
    AppSettings().light.selection.toRadixString(16),
    '779de6ff',
  );
  // Whitespace-mark color: round-trip, and settings without it keep the
  // theme default (the foreground at 35%).
  {
    final wa = AppSettings();
    wa.light.whitespace = 0x40FF0000;
    final wb = AppSettings()
      ..applyJson(jsonDecode(jsonEncode(wa.toJson())) as Map);
    expect('round-trip: whitespace color', wb.light.whitespace.toRadixString(16), '40ff0000');
    expect(
      'missing whitespace falls back to default',
      '${AppSettings().light.whitespace.toRadixString(16)}/${AppSettings().dark.whitespace.toRadixString(16)}',
      '591f1f1f/59d4d4d4',
    );
  }
  expect(
    'round-trip: startup preferences',
    '${b.keymap}/${b.locale}/${b.logToFile}',
    'vim/ja/true',
  );

  // Out-of-range / wrong-typed / unknown values fall back or clamp, and never throw.
  final c = AppSettings()
    ..applyJson({
      'performance': {'wholeFileHighlightMaxMB': 99999, 'autoIndexMaxMB': -5},
      'backup': {'autoStashMaxMB': -1},
      'font': {'size': 'big', 'lineHeightPercent': 1},
      'appearance': {'themeMode': 'dark', 'uiScale': 9},
      'editing': {
        'tabSize': 99,
        'insertSpaces': 'yes',
        'autoIndent': false,
        'autoHexBinary': false,
        'undoMaxSteps': 5,
      },
      'save': {'trimTrailingWhitespace': 'yes', 'ensureFinalNewline': 1},
      'themes': {
        'dark': {
          'editor': {'background': 'nope', 'foreground': '#00FF00'},
          'syntax': {'keyword': 'bad'},
        },
      },
      'startup': {'keymap': 'emacs', 'locale': 'de', 'logToFile': 'yes'},
      'unknownSection': 42,
    });
  expect('oversized value clamps to max', c.wholeFileHlMaxMB, 512);
  expect('negative value clamps to 0', c.autoIndexMaxMB, 0);
  expect('negative auto stash cap clamps to 0', c.autoStashMaxMB, 0);
  expect('non-numeric font size falls back to default', c.fontSize, 16.0);
  expect('too-small line height percent clamps to min', c.lineHeightPercent, 100);

  // Pre-percentage files carry pixels: converted once, relative to the size
  // they were saved with; an explicit percentage wins over them.
  final lh = AppSettings()
    ..applyJson({
      'font': {'size': 16, 'lineHeight': 24},
    });
  expect('legacy pixel line height converts to percent', lh.lineHeightPercent, 150);
  expect('converted pixel line height', lh.lineHeight, 24.0);
  final lh2 = AppSettings()
    ..applyJson({
      'font': {'size': 10, 'lineHeight': 40},
    });
  expect('conversion above max clamps to 200', lh2.lineHeightPercent, 200);
  final lh3 = AppSettings()
    ..applyJson({
      'font': {'size': 16, 'lineHeight': 24, 'lineHeightPercent': 120},
    });
  expect('new key wins over legacy pixels', lh3.lineHeightPercent, 120);
  expect('oversized UI scale clamps to max', c.uiScale, AppSettings.uiScaleMax);
  expect('oversized tabSize clamps to max', c.tabSize, AppSettings.tabSizeMax);
  expect('non-bool insertSpaces uses default', c.insertSpaces, false);

  // Whitespace marks: the pre-split single showWhitespace seeds all three
  // toggles; explicit new keys win over it; the new keys round-trip.
  final ws = AppSettings()
    ..applyJson({
      'appearance': {'showWhitespace': true},
    });
  expect(
    'legacy showWhitespace seeds all three toggles',
    '${ws.showSpaces}/${ws.showTabs}/${ws.showNewlines}',
    'true/true/true',
  );
  final ws2 = AppSettings()
    ..applyJson({
      'appearance': {'showWhitespace': true, 'showTabs': false},
    });
  expect(
    'new keys win over legacy showWhitespace',
    '${ws2.showSpaces}/${ws2.showTabs}/${ws2.showNewlines}',
    'true/false/true',
  );
  final ws3 = AppSettings()..applyJson(ws2.toJson());
  expect(
    'three toggles round-trip',
    '${ws3.showSpaces}/${ws3.showTabs}/${ws3.showNewlines}',
    'true/false/true',
  );
  expect('any toggle on = showWhitespace', ws3.showWhitespace, true);
  expect('all off = showWhitespace false', AppSettings().showWhitespace, false);
  expect('autoIndent reads false', c.autoIndent, false);
  expect('autoHexBinary reads false', c.autoHexBinary, false);
  expect('autoHexBinary default true', d.autoHexBinary, true);
  expect('too-small undoMaxSteps clamps to min', c.undoMaxSteps, AppSettings.undoMaxStepsMin);
  expect('undoMaxSteps default 1000', d.undoMaxSteps, 1000);
  expect(
    'non-bool save flags use defaults',
    '${c.saveTrimTrailingWhitespace}/${c.saveEnsureFinalNewline}',
    'false/false',
  );
  expect(
    'editing defaults',
    '${d.tabSize}/${d.insertSpaces}/${d.autoIndent}',
    '4/false/true',
  );
  expect('theme mode in appearance section still read', c.themeMode, 'dark');
  expect('bad color falls back to default', c.dark.bg, d.dark.bg);
  expect('#RRGGBB gets opaque alpha', c.dark.fg.toRadixString(16), 'ff00ff00');
  expect('bad syntax color falls back to default', c.dark.syntax[Hl.keyword], defaultHlTheme[Hl.keyword]);

  // Interface background: split from the gutter background. A file from
  // before the split follows its gutter color; an explicit value stands alone.
  final legacyChrome = AppSettings()
    ..applyJson({
      'themes': {
        'dark': {
          'editor': {'gutterBackground': '#FF112233'},
        },
      },
    });
  expect('legacy file without chrome bg -> follows gutter', colorToHex(legacyChrome.dark.chromeBg), '#FF112233');
  final chromeBoth = AppSettings()
    ..applyJson({
      'themes': {
        'dark': {
          'editor': {
            'gutterBackground': '#FF112233',
            'chromeBackground': '#FF445566',
          },
        },
      },
    });
  expect('chrome bg independent of gutter', colorToHex(chromeBoth.dark.chromeBg), '#FF445566');
  expect('gutter unaffected by chrome bg', colorToHex(chromeBoth.dark.gutterBg), '#FF112233');
  expect('new file with untouched gutter -> chrome bg is default', colorToHex(AppSettings().dark.chromeBg), '#FF252526');
  expect('unspecified syntax colors use defaults', c.dark.syntax[Hl.string], defaultHlTheme[Hl.string]);
  expect('unknown keymap falls back to default', c.keymap, 'default');
  // The language list is discovered from .arb files at startup, so settings
  // keep any well-formed tag (an unknown one resolves to "follow the system"
  // in the app) and reject only garbage.
  expect('well-formed locale tag kept (list known only at startup)', c.locale, 'de');
  expect(
    'garbage locale tag falls back to follow-system',
    (AppSettings()..applyJson({
          'startup': {'locale': 'zh-TW!'},
        }))
        .locale,
    '',
  );
  expect('isLocaleTag empty string', AppSettings.isLocaleTag(''), true);
  expect('isLocaleTag zh_TW', AppSettings.isLocaleTag('zh_TW'), true);
  expect('isLocaleTag pt_BR', AppSettings.isLocaleTag('pt_BR'), true);
  expect('isLocaleTag rejects uppercase language code', AppSettings.isLocaleTag('ZH'), false);
  expect('non-bool logToFile falls back to default', c.logToFile, false);

  // Soft wrap: legacy files without softWrapMode infer it from the column count.
  final legacyWrapOff = AppSettings()
    ..applyJson({
      'font': {'softWrapColumns': 0},
    });
  expect('legacy columns=0 -> off', legacyWrapOff.softWrapMode, 'off');
  final legacyWrapCols = AppSettings()
    ..applyJson({
      'font': {'softWrapColumns': 200},
    });
  expect('legacy columns>0 -> columns', legacyWrapCols.softWrapMode, 'columns');
  expect('legacy keeps column count', legacyWrapCols.softWrapColumns, 200);
  final wrapWin = AppSettings()
    ..applyJson({
      'font': {'softWrapMode': 'window', 'softWrapColumns': 80},
    });
  expect('new setting: window width', wrapWin.softWrapMode, 'window');
  final badMode = AppSettings()
    ..applyJson({
      'font': {'softWrapMode': 'x'},
    });
  expect('unknown mode falls back to default', badMode.softWrapMode, 'window');
  expect(
    'default: window width, 80 columns',
    '${AppSettings().softWrapMode}/${AppSettings().softWrapColumns}',
    'window/80',
  );

  // Whole sections missing → all defaults.
  final empty = AppSettings()..applyJson({});
  expect('empty object = all defaults', jsonEncode(empty.toJson()), jsonEncode(d.toJson()));

  expect('parseColor(#AARRGGBB)', parseColor('#8000FF00'), 0x8000FF00);
  expect('parseColor without #', parseColor('00FF00'), 0xFF00FF00);
  expect('parseColor invalid', parseColor('#12345'), null);

  // Which theme is active follows themeMode (+ the platform brightness in 'system' mode).
  final t = AppSettings();
  expect('default = light', t.isDark, false);
  expect('light editor background', t.bgArgb, ThemeColors.light().bg);
  expect('light syntax: keyword', t.hlColor(Hl.keyword), defaultHlThemeLight[Hl.keyword]);
  t.themeMode = 'dark';
  expect('switch to dark: isDark', t.isDark, true);
  expect('switch to dark: background follows', t.bgArgb, ThemeColors.dark().bg);
  expect('switch to dark: syntax follows', t.hlColor(Hl.keyword), defaultHlTheme[Hl.keyword]);
  t.themeMode = 'system';
  t.setSystemBrightness(isDark: false);
  expect('follow system (light)', t.isDark, false);
  t.setSystemBrightness(isDark: true);
  expect('follow system (dark)', t.isDark, true);
  expect('unset style returns null (uses foreground)', t.hlColor(Hl.none), null);

  // Editing one theme must not touch the other.
  t.dark.bg = 0xFF010203;
  expect('editing dark does not affect light', t.light.bg, ThemeColors.light().bg);
  expect(
    'reset to defaults does not misjudge system brightness',
    (AppSettings()
          ..setSystemBrightness(isDark: false)
          ..resetToDefaults())
        .systemIsDark,
    false,
  );

  // A settings.json written before light/dark existed: its flat `colors` were the dark set.
  final legacy = AppSettings()
    ..applyJson({
      'colors': {'background': '#FF010101', 'caret': '#FF020202'},
      'startup': {'keymap': 'vim'},
    });
  expect('legacy colors merge into dark theme', legacy.dark.bg.toRadixString(16), 'ff010101');
  expect('legacy colors: caret', legacy.dark.caret.toRadixString(16), 'ff020202');
  expect('legacy other fields as usual', legacy.keymap, 'vim');
  expect(
    'legacy format still gets default syntax colors',
    legacy.dark.syntax[Hl.string],
    defaultHlTheme[Hl.string],
  );

  // save() writes the file; load() reads it back.
  await a.save();
  final file = File(AppSettings.filePath);
  expect('save writes settings.json', file.existsSync(), true);
  expect('file lives under settings/', file.parent.path, tmp.path);
  final loaded = AppSettings();
  await loaded.load();
  expect('load reads back the same values', jsonEncode(loaded.toJson()), jsonEncode(a.toJson()));

  // A corrupt file must not throw and must leave the defaults in place.
  await file.writeAsString('{ this is not json');
  final broken = AppSettings()..wholeFileHlMaxMB = 7;
  await broken.load();
  expect('corrupt file does not throw, keeps current values', broken.wholeFileHlMaxMB, 7);
  // …and the unreadable file is kept aside (the next save writes defaults
  // over the path, which used to erase the session/recent files for good).
  final kept = file.parent
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('settings.json.corrupt-'))
      .toList();
  expect('corrupt file renamed and kept', kept.length, 1);
  expect('kept corrupt content is verbatim', kept.single.readAsStringSync(), '{ this is not json');
  expect('original path freed', file.existsSync(), false);
  kept.single.deleteSync();

  // Missing file → defaults written out, so the user has something to edit.
  await AppSettings().load();
  expect('missing file writes defaults', file.existsSync(), true);

  // Concurrent saves are serialized through a temp file + rename: the
  // result must always be a complete, parseable JSON (three files dropped
  // at once used to fire three interleaved writeAsString calls).
  {
    final s = AppSettings();
    await Future.wait([
      for (var i = 0; i < 8; i++) (s..fontSize = 10.0 + i).save(),
    ]);
    final back = AppSettings();
    await back.load();
    expect('file intact and readable after concurrent saves', back.fontSize, 17.0);
    expect('no leftover temp file', File('${file.path}.tmp').existsSync(), false);
  }

  // adopt() copies into the live instance and notifies listeners.
  var notified = 0;
  void listener() => notified++;
  final live = AppSettings()..addListener(listener);
  await live.adopt(AppSettings()..fontSize = 20);
  expect('adopt applies values', live.fontSize, 20.0);
  expect('adopt notifies listeners', notified, 1);
  live.removeListener(listener);
  await live.adopt(AppSettings()..fontSize = 21);
  expect('no notification after removeListener', notified, 1);

  await tmp.delete(recursive: true);
  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}
