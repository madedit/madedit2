// Headless test for the localized font display names
// (settings/font_display_names.dart + print_fonts.nameTableFamilies /
// readFontNameTables):
//   dart run tool/font_display_names_test.dart
// Synthetic `name` tables / fonts everywhere; on Windows a live check against
// the installed fonts follows (skipped with a note when MingLiU is absent).

import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/print_fonts.dart';
import 'package:madedit2/settings/font_display_names.dart';

var _pass = 0, _fail = 0;

void expect(String name, Object? actual, Object? expected) {
  if (actual.toString() == expected.toString()) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $expected\n      actual $actual');
  }
}

// A `name` table with Windows-platform records (lang, nameID, text).
Uint8List nameTable(List<(int, int, String)> recs) {
  final strings = <int>[];
  final header = ByteData(6 + 12 * recs.length);
  header.setUint16(0, 0);
  header.setUint16(2, recs.length);
  header.setUint16(4, 6 + 12 * recs.length);
  for (var i = 0; i < recs.length; i++) {
    final (lang, id, text) = recs[i];
    final o = 6 + i * 12;
    final off = strings.length;
    for (final u in text.codeUnits) {
      strings.addAll([u >> 8, u & 0xff]);
    }
    header.setUint16(o, 3); // Windows
    header.setUint16(o + 2, 1); // Unicode BMP
    header.setUint16(o + 4, lang);
    header.setUint16(o + 6, id);
    header.setUint16(o + 8, strings.length - off);
    header.setUint16(o + 10, off);
  }
  return Uint8List.fromList([...header.buffer.asUint8List(), ...strings]);
}

// A minimal standalone sfnt with the given tables.
Uint8List sfnt(Map<String, List<int>> tables) {
  final n = tables.length;
  final header = 12 + 16 * n;
  var total = header;
  for (final t in tables.values) {
    total += (t.length + 3) & ~3;
  }
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x00010000);
  bd.setUint16(4, n);
  var pos = header, i = 0;
  for (final e in tables.entries) {
    final o = 12 + i * 16;
    out.setRange(o, o + 4, e.key.codeUnits);
    bd.setUint32(o + 8, pos);
    bd.setUint32(o + 12, e.value.length);
    out.setRange(pos, pos + e.value.length, e.value);
    pos += (e.value.length + 3) & ~3;
    i++;
  }
  return out;
}

// Pack standalone fonts into a TTC.
Uint8List ttc(List<Uint8List> fonts) {
  final n = fonts.length;
  var pos = 12 + 4 * n;
  final dirs = <int>[];
  final chunks = <Uint8List>[];
  for (final f in fonts) {
    dirs.add(pos);
    final copy = Uint8List.fromList(f);
    final bd = ByteData.sublistView(copy);
    final nt = bd.getUint16(4);
    for (var i = 0; i < nt; i++) {
      final o = 12 + i * 16 + 8;
      bd.setUint32(o, bd.getUint32(o) + pos);
    }
    chunks.add(copy);
    pos += copy.length;
  }
  final out = Uint8List(pos);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x74746366);
  bd.setUint16(4, 1);
  bd.setUint32(8, n);
  for (var i = 0; i < n; i++) {
    bd.setUint32(12 + i * 4, dirs[i]);
  }
  var p = 12 + 4 * n;
  for (final c in chunks) {
    out.setRange(p, p + c.length, c);
    p += c.length;
  }
  return out;
}

Future<void> main() async {
  // ── name table parsing ──
  final ming = nameTable([
    (0x0409, 1, 'MingLiU'),
    (0x0404, 1, '細明體'),
    (0x0409, 16, 'MingLiU'),
    (0x0404, 16, '細明體'),
    (0x0409, 2, 'Regular'), // subfamily: ignored
  ]);
  final parsed = nameTableFamilies(ming);
  expect('en-US family name', parsed[0x0409]?.family, 'MingLiU');
  expect('zh-TW family name', parsed[0x0404]?.family, '細明體');
  expect('zh-TW typographic family name', parsed[0x0404]?.typographic, '細明體');
  expect('subfamily not in table', parsed.length, 2);

  // ── mapping ──
  final zhTw = windowsFontLangIds('zh', 'TW');
  expect('zh_TW tries 0x0404 first', zhTw.first, 0x0404);
  expect('zh_CN tries 0x0804 first', windowsFontLangIds('zh', 'CN').first, 0x0804);
  expect('ja', windowsFontLangIds('ja', null), [0x0411]);
  expect('en not localized', windowsFontLangIds('en', 'US'), []);
  expect('fc zh_TW', fcFontLangs('zh', 'TW').first, 'zh-tw');
  expect('fc en empty', fcFontLangs('en', null), []);

  final enOnly = nameTableFamilies(
    nameTable([(0x0409, 1, 'Consolas'), (0x0409, 16, 'Consolas')]),
  );
  final sameName = nameTableFamilies(
    nameTable([(0x0409, 1, 'Arial'), (0x0404, 1, 'Arial')]),
  );
  final jheng = nameTableFamilies(
    nameTable([
      (0x0409, 1, 'Microsoft JhengHei Bold'),
      (0x0404, 1, '微軟正黑體 Bold'),
      (0x0409, 16, 'Microsoft JhengHei'),
      (0x0404, 16, '微軟正黑體'),
    ]),
  );
  final map = localizedFamiliesFromNameTables(
    [parsed, enOnly, sameName, jheng],
    zhTw,
  );
  expect('MingLiU -> 細明體', map['mingliu'], '細明體');
  expect('font with English name only not in table', map.containsKey('consolas'), false);
  expect('localized name equal to English not in table', map.containsKey('arial'), false);
  expect('ID1 and ID16 are separate keys', map['microsoft jhenghei'], '微軟正黑體');
  expect('ID1 style name also maps', map['microsoft jhenghei bold'], '微軟正黑體 Bold');
  expect('lookup is case-insensitive', fontDisplayName(map, 'MINGLIU'), '細明體');
  expect('miss falls back to original name', fontDisplayName(map, 'Consolas'), 'Consolas');
  // Simplified-Chinese UI falls back to the traditional name when that is
  // the only Chinese one the font carries.
  final zhCn = localizedFamiliesFromNameTables([parsed], windowsFontLangIds('zh', 'CN'));
  expect('zh_CN falls back to Traditional name', zhCn['mingliu'], '細明體');

  // ── fc-list ──
  const fc = 'MingLiU,細明體|en,zh-tw\n'
      'DejaVu Sans Mono|en\n'
      'Noto Sans CJK TC,Noto Sans CJK TC,思源黑體|en,ja,zh-tw\n'
      'broken line without bar\n'
      'A,B|en\n';
  final fcMap = parseFcListLocalized(fc, fcFontLangs('zh', 'TW'));
  expect('fc MingLiU -> 細明體', fcMap['mingliu'], '細明體');
  expect('fc en-only not in table', fcMap.containsKey('dejavu sans mono'), false);
  expect('fc multi-language picks zh-tw', fcMap['noto sans cjk tc'], '思源黑體');
  expect('fc wrong column count skipped', fcMap.containsKey('a'), false);
  // The ja entry equals the English name → nothing to localize.
  expect(
    'fc Japanese UI: ja name equal to English not in table',
    parseFcListLocalized(fc, fcFontLangs('ja', null)).containsKey('noto sans cjk tc'),
    false,
  );

  // ── partial file reads: standalone + TTC ──
  final dir = await Directory.systemTemp.createTemp('madedit2_fontnames');
  try {
    final single = File('${dir.path}/single.ttf');
    await single.writeAsBytes(sfnt({'head': [1, 2, 3, 4], 'name': ming}));
    final t1 = await readFontNameTables(single.path);
    expect('single font reads one name table', t1.length, 1);
    expect('single font name table content', nameTableFamilies(t1[0])[0x0404]?.family, '細明體');

    final pming = nameTable([(0x0409, 1, 'PMingLiU'), (0x0404, 1, '新細明體')]);
    final coll = File('${dir.path}/mingliu.ttc');
    await coll.writeAsBytes(
      ttc([
        sfnt({'name': ming, 'glyf': [9]}),
        sfnt({'glyf': [9], 'name': pming}),
      ]),
    );
    final t2 = await readFontNameTables(coll.path);
    expect('TTC reads two name tables', t2.length, 2);
    final m2 = localizedFamiliesFromNameTables(t2.map(nameTableFamilies), zhTw);
    expect('TTC subfonts map separately', '${m2['mingliu']}/${m2['pmingliu']}', '細明體/新細明體');

    final junk = File('${dir.path}/junk.ttf');
    await junk.writeAsBytes([1, 2, 3]);
    expect('corrupt file returns empty', (await readFontNameTables(junk.path)).length, 0);
    expect('missing file returns empty', (await readFontNameTables('${dir.path}/nope.ttf')).length, 0);
  } finally {
    await dir.delete(recursive: true);
  }

  // ── live (Windows): the installed MingLiU really maps to 細明體 ──
  if (Platform.isWindows) {
    final sw = Stopwatch()..start();
    final live = await localizedFontFamilyNames('zh', 'TW');
    stdout.writeln('  · live: ${live.length} localized families in ${sw.elapsedMilliseconds} ms');
    if (live.containsKey('mingliu')) {
      expect('local MingLiU -> 細明體', live['mingliu'], '細明體');
    } else {
      stdout.writeln('  · MingLiU not installed here, live check skipped');
    }
    expect('English UI not localized', (await localizedFontFamilyNames('en', 'US')).isEmpty, true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}
