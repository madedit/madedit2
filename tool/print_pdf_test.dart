// Headless test for the vector-text PDF: dart run tool/print_pdf_test.dart
// Uses the fonts installed on this machine (print_fonts.dart), builds a
// mixed-script PDF and checks embedding, subsetting, coverage and paging.
// Skips the PDF part with a note when no embeddable font is found here.

import 'dart:io';

import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/print_fonts.dart';
import 'package:madedit2/editor/print_pdf.dart';
import 'package:pdf/pdf.dart';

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

int pageCount(List<int> pdf) =>
    RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(pdf)).length;

Future<void> main() async {
  printFontLog = (m) => print('    log: $m');
  final bytes = await resolvePrintFonts(
    editorFamily: Platform.isWindows
        ? 'Consolas'
        : (Platform.isMacOS ? 'Menlo' : 'DejaVu Sans Mono'),
    cjkOrder: const ['tc', 'sc', 'j'],
  );
  if (bytes == null) {
    print('  - no embeddable fonts here; nothing to test (raster path)');
    return;
  }
  final fonts = PrintFonts.fromBytes(bytes);
  print('  fonts: ${bytes.length}, line height ${fonts.lineHeightEm.toStringAsFixed(2)} em');
  check('primary paints ASCII', fonts.fontFor(0x41) == 0);
  check('digit advance sane', fonts.advanceEm(0x30) > 0.3 && fonts.advanceEm(0x30) < 0.8, '(${fonts.advanceEm(0x30)})');
  final hasCjk = fonts.covers(0x4E2D); // 中
  if (hasCjk) {
    check('CJK comes from a fallback font', fonts.fontFor(0x4E2D) > 0);
    check('CJK advance wider than a digit', fonts.advanceEm(0x4E2D) > fonts.advanceEm(0x30));
  } else {
    print('  - no CJK font resolved on this machine');
  }
  check('emoji reported as uncovered', fonts.uncovered(['😀']).isNotEmpty);
  check('ascii/tab covered', fonts.uncovered(['a\tb']).isEmpty);

  // 300 lines of mixed content; twenty 3000-char lines; tabs; syntax spans.
  final lines = <String>[
    for (var i = 0; i < 300; i++)
      i % 3 == 0
          ? '\tint value_$i = $i; // ${hasCjk ? '中文註解，日本語のコメント' : 'comment'}'
          : (i % 3 == 1 ? 'print("hello $i")' : ''),
    for (var i = 0; i < 20; i++) 'x' * 3000,
  ];
  final spans = [
    for (var i = 0; i < lines.length; i++)
      [if (lines[i].startsWith('\t')) const HlSpan(1, 4, 1)],
  ];
  final src = PrintSource(
    title: '${hasCjk ? '測試 ' : ''}test.c',
    lines: lines,
    firstLine: 0,
    spans: spans,
  );
  final o = PrintOptions();
  final sw = Stopwatch()..start();
  final pdf = await buildPrintPdf(
    src,
    o,
    PdfPageFormat.a4,
    fonts: fonts,
    syntax: {1: 0xFF0000FF},
    tabSize: 4,
  );
  sw.stop();
  print('  pdf: ${pdf.length} bytes in ${sw.elapsedMilliseconds} ms');
  final s = String.fromCharCodes(pdf);
  check('has embedded TrueType font streams', s.contains('/FontFile2'));
  check('subsetted (far smaller than the fonts)', pdf.length < 2 << 20, '(${pdf.length} bytes)');
  final pages = pageCount(pdf);
  check('multiple pages', pages >= 4, '($pages)');
  check('has text operators', s.contains('Tj') || s.contains('TJ'));
  File('build/print_pdf_test.pdf')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(pdf);
  print('  written build/print_pdf_test.pdf ($pages pages)');

  // Wrap off: the long lines stay one row each, page count drops.
  final o2 = PrintOptions()..wrap = false;
  final pdf2 = await buildPrintPdf(
    src,
    o2,
    PdfPageFormat.a4,
    fonts: fonts,
    syntax: const {},
    tabSize: 4,
  );
  check('no-wrap has fewer pages', pageCount(pdf2) < pages, '(${pageCount(pdf2)} < $pages)');

  // Empty selection → one blank page, no crash.
  final pdf3 = await buildPrintPdf(
    const PrintSource(title: 'x', lines: [], firstLine: 0),
    o,
    PdfPageFormat.a4,
    fonts: fonts,
    syntax: const {},
    tabSize: 4,
  );
  check('empty source still yields a PDF', pdf3.isNotEmpty);

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
