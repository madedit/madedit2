// Headless test for the system print-font layer:
//   dart run tool/print_fonts_test.dart
// Pure-Dart parts (TTC splitting, embeddability, name table) run on a
// synthetic collection everywhere; the platform lookup runs against the
// fonts actually installed here (skipped with a note when absent).

import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/print_fonts.dart';

var _pass = 0, _fail = 0;

void check(String name, bool ok, [String detail = '']) {
  if (ok) {
    _pass++;
    print('  ✓ $name');
  } else {
    _fail++;
    print('  ✗ $name $detail');
  }
}

// A minimal standalone sfnt with the given tables (contents arbitrary).
Uint8List sfnt(int version, Map<String, List<int>> tables) {
  final n = tables.length;
  final header = 12 + 16 * n;
  var total = header;
  for (final t in tables.values) {
    total += (t.length + 3) & ~3;
  }
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, version);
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

// A `name` table with one Windows-platform family record.
List<int> nameTable(String family) {
  final str = <int>[];
  for (final u in family.codeUnits) {
    str.addAll([u >> 8, u & 0xff]);
  }
  final b = ByteData(6 + 12);
  b.setUint16(0, 0); // format
  b.setUint16(2, 1); // count
  b.setUint16(4, 18); // string offset
  b.setUint16(6, 3); // platform Windows
  b.setUint16(8, 1); // encoding Unicode BMP
  b.setUint16(10, 0x409); // en-US
  b.setUint16(12, 1); // nameID family
  b.setUint16(14, str.length);
  b.setUint16(16, 0);
  return [...b.buffer.asUint8List(), ...str];
}

// Pack standalone fonts into a TTC (tables copied in, one directory each).
Uint8List ttc(List<Uint8List> fonts) {
  final n = fonts.length;
  var pos = 12 + 4 * n;
  final dirs = <int>[];
  final chunks = <Uint8List>[];
  for (final f in fonts) {
    dirs.add(pos);
    // Copy the whole font after the TTC header and shift its table offsets.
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
  bd.setUint32(0, 0x74746366); // 'ttcf'
  bd.setUint16(4, 1);
  bd.setUint16(6, 0);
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
  const required = ['glyf', 'loca', 'cmap', 'hmtx', 'hhea', 'head', 'maxp'];
  final full = {for (final t in required) t: [1, 2, 3]};

  // Embeddability.
  check('TrueType with all tables', ttfEmbeddable(sfnt(0x00010000, full)));
  check("'true' tag accepted", ttfEmbeddable(sfnt(0x74727565, full)));
  check('OTTO (CFF) rejected', !ttfEmbeddable(sfnt(0x4F54544F, full)));
  check(
    'missing glyf rejected',
    !ttfEmbeddable(sfnt(0x00010000, {...full}..remove('glyf'))),
  );
  check('junk rejected', !ttfEmbeddable(Uint8List.fromList([1, 2, 3])));

  // TTC splitting + name table.
  final a = sfnt(0x00010000, {...full, 'name': nameTable('Alpha Mono')});
  final b = sfnt(0x00010000, {...full, 'name': nameTable('Beta Mono')});
  final coll = ttc([a, b]);
  check('isTtc', isTtc(coll) && ttcFontCount(coll) == 2);
  check('plain font is not a TTC', !isTtc(a) && ttcFontCount(a) == 1);
  final a2 = extractTtcFont(coll, 0), b2 = extractTtcFont(coll, 1);
  check('extracted fonts are embeddable', ttfEmbeddable(a2) && ttfEmbeddable(b2));
  check('sub-font 0 name', ttfFamilyName(a2) == 'Alpha Mono', '(${ttfFamilyName(a2)})');
  check('sub-font 1 name', ttfFamilyName(b2) == 'Beta Mono', '(${ttfFamilyName(b2)})');
  check('extract is idempotent on a plain font', identical(extractTtcFont(a, 0), a));
  var threw = false;
  try {
    extractTtcFont(coll, 5);
  } catch (_) {
    threw = true;
  }
  check('out-of-range index throws', threw);

  // loadEmbeddableFont picks the sub-font by family.
  final tmp = Directory.systemTemp.createTempSync('madedit2_pf');
  final f = File('${tmp.path}/x.ttc')..writeAsBytesSync(coll);
  final byFam = await loadEmbeddableFont(f.path, family: 'beta mono');
  check('load by family (case-insensitive)', ttfFamilyName(byFam!) == 'Beta Mono');
  final byIdx = await loadEmbeddableFont(f.path, index: 0);
  check('load by index', ttfFamilyName(byIdx!) == 'Alpha Mono');
  check('missing file → null', await loadEmbeddableFont('${tmp.path}/nope.ttf') == null);
  tmp.deleteSync(recursive: true);

  // Registry value-name parsing (Windows naming, platform-independent code).
  check(
    'registry name splits on & and drops (TrueType)',
    windowsRegistryFamilies('Microsoft JhengHei & Microsoft JhengHei UI (TrueType)').join('/') ==
        'Microsoft JhengHei/Microsoft JhengHei UI',
  );
  final reg = {
    'Consolas (TrueType)': r'C:\W\Fonts\consola.ttf',
    'Consolas Bold (TrueType)': r'C:\W\Fonts\consolab.ttf',
    'Foo Regular (TrueType)': r'C:\W\Fonts\foo.ttf',
  };
  check('exact family wins over Bold', windowsFontFileFor(reg, 'consolas') == r'C:\W\Fonts\consola.ttf');
  check('"Family Regular" accepted', windowsFontFileFor(reg, 'Foo') == r'C:\W\Fonts\foo.ttf');
  check('unknown family → null', windowsFontFileFor(reg, 'Nope') == null);

  // Live lookup on this machine.
  printFontLog = (m) => print('    log: $m');
  final fonts = await resolvePrintFonts(
    editorFamily: Platform.isWindows ? 'Consolas' : (Platform.isMacOS ? 'Menlo' : 'DejaVu Sans Mono'),
    cjkOrder: const ['tc', 'sc', 'j'],
  );
  if (fonts == null) {
    print('  - no embeddable fonts on this machine (raster fallback would be used)');
  } else {
    check('resolved at least the Latin font', fonts.isNotEmpty);
    check('every resolved font is embeddable', fonts.every(ttfEmbeddable));
    print('  resolved ${fonts.length} font(s): ${fonts.map((b) => ttfFamilyName(b)).join(', ')}');
    if (Platform.isWindows) {
      check('Windows: a CJK .ttc was split and accepted', fonts.length >= 2, '(${fonts.length})');
    }
  }

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
