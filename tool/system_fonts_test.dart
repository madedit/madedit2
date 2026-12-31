// Headless test for the system-font enumeration parsers
// (lib/settings/system_fonts.dart):
//   dart run tool/system_fonts_test.dart

import 'dart:io';

import 'package:madedit2/settings/system_fonts.dart';
import 'package:madedit2/util/mac_fonts.dart';

var _pass = 0, _fail = 0;

void expect(String name, Object? actual, Object? want) {
  if ('$actual' == '$want') {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name — got $actual, want $want');
  }
}

Future<void> main() async {
  expect('strips (TrueType) suffix', stripFontSuffix('Consolas (TrueType)'), 'Consolas');
  expect('strips (OpenType) suffix', stripFontSuffix('Foo Bar (OpenType)'), 'Foo Bar');
  expect('no suffix unchanged', stripFontSuffix('Cascadia Mono'), 'Cascadia Mono');

  expect('Bold is a style variant', isFontStyleVariant('Arial Bold'), true);
  expect('Bold Italic is a style variant', isFontStyleVariant('Arial Bold Italic'), true);
  expect('SemiBold is a style variant', isFontStyleVariant('Cascadia Code SemiBold'), true);
  expect('plain family is not a variant', isFontStyleVariant('Cascadia Code'), false);
  expect('Light inside a family word does not count (only as a separate token)',
      isFontStyleVariant('Lighthouse Sans'), false);

  const lines = '''
Arial (TrueType)
Arial Bold (TrueType)
Cascadia Code Regular (TrueType)
Cascadia Mono (TrueType)
MS Gothic & MS UI Gothic & MS PGothic (TrueType)
微軟正黑體 (TrueType)
PSPath
PSParentPath
PSChildName
PSDrive
PSProvider
''';
  final families = parseFontNameLines(lines);
  expect(
      'name-per-line parse (strip style/Regular, split &, filter PS metadata, sort)',
      families.join('|'),
      'Arial|Cascadia Code|Cascadia Mono|MS Gothic|MS PGothic|MS UI Gothic|微軟正黑體');

  const fc = '''
DejaVu Sans Mono
Noto Sans CJK TC,Noto Sans CJK TC Medium
DejaVu Sans Mono
''';
  expect('fc-list parse (first name, dedupe)', parseFcList(fc).join('|'),
      'DejaVu Sans Mono|Noto Sans CJK TC');

  expect('macOS hidden family (.SF NS Mono) filtered',
      isHiddenMacFamily('.SF NS Mono'), true);
  expect('normal macOS family kept', isHiddenMacFamily('Menlo'), false);

  // Live smoke test — CoreText only exists on macOS.
  if (Platform.isMacOS) {
    final families = await listSystemFontFamilies();
    expect('macOS lists fonts', families.length > 20, true);
    expect('macOS list contains Menlo', families.contains('Menlo'), true);
    expect('macOS list sorted',
        families.join('|') == sortedFontList(families.toSet()).join('|'), true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exitCode = 1;
}
