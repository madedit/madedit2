// Generates Dart lookup tables from the WHATWG encoding indexes:
//   dart run tool/gen_encoding_tables.dart
//
// Input:  third-party/whatwg-encoding/index-*.txt
//         (downloaded from https://encoding.spec.whatwg.org/index-<name>.txt)
// Output: lib/editor/encoding/tables/*.dart  (generated, do not edit)
//
// Table format: each index becomes a String literal whose rune at position
// `pointer` is the mapped code point; U+FFFD marks a hole (unmapped
// pointer). Runes rather than code units keep pointers aligned even for
// non-BMP mappings (Big5/GB18030 reach CJK extension planes). A string of
// raw characters is far smaller than an int-list literal and much lighter
// on the analyzer.

import 'dart:io';

const _srcDir = 'third-party/whatwg-encoding';
const _outDir = 'lib/editor/encoding/tables';

// Single-byte codepages: (display name, index file basename), in the order
// the encoding menu will list them.
const List<(String, String)> _singleByte = [
  ('Windows-1250', 'windows-1250'),
  ('Windows-1251', 'windows-1251'),
  ('Windows-1252', 'windows-1252'),
  ('Windows-1253', 'windows-1253'),
  ('Windows-1254', 'windows-1254'),
  ('Windows-1255', 'windows-1255'),
  ('Windows-1256', 'windows-1256'),
  ('Windows-1257', 'windows-1257'),
  ('Windows-1258', 'windows-1258'),
  ('ISO-8859-2', 'iso-8859-2'),
  ('ISO-8859-3', 'iso-8859-3'),
  ('ISO-8859-4', 'iso-8859-4'),
  ('ISO-8859-5', 'iso-8859-5'),
  ('ISO-8859-6', 'iso-8859-6'),
  ('ISO-8859-7', 'iso-8859-7'),
  ('ISO-8859-8', 'iso-8859-8'),
  ('ISO-8859-10', 'iso-8859-10'),
  ('ISO-8859-13', 'iso-8859-13'),
  ('ISO-8859-14', 'iso-8859-14'),
  ('ISO-8859-15', 'iso-8859-15'),
  ('ISO-8859-16', 'iso-8859-16'),
  ('KOI8-R', 'koi8-r'),
  ('KOI8-U', 'koi8-u'),
  ('IBM866', 'ibm866'),
  ('x-mac-cyrillic', 'x-mac-cyrillic'),
  ('Macintosh', 'macintosh'),
  ('Windows-874', 'windows-874'),
];

void main() {
  Directory(_outDir).createSync(recursive: true);

  // ── single-byte codepages ──
  final sb = StringBuffer(_header('single_byte_data'))
    ..writeln('/// One single-byte codepage: [high] holds the 128 characters')
    ..writeln('/// for bytes 0x80..0xFF (bytes 0x00..0x7F are ASCII).')
    ..writeln('class SingleByteTableDef {')
    ..writeln('  final String name;')
    ..writeln('  final String high;')
    ..writeln('  const SingleByteTableDef(this.name, this.high);')
    ..writeln('}')
    ..writeln()
    ..writeln('const List<SingleByteTableDef> singleByteTableDefs = [');
  for (final (name, file) in _singleByte) {
    final idx = _parseIndex('$_srcDir/index-$file.txt');
    final cps = List<int>.generate(128, (i) => idx[i] ?? 0xFFFD);
    sb
      ..writeln('  SingleByteTableDef(')
      ..writeln("    '$name',")
      ..write(_literal(cps, indent: '    '))
      ..writeln('  ),');
  }
  sb.writeln('];');
  _write('single_byte_data.dart', sb.toString());

  // ── DBCS indexes ──
  _writeIndex('big5_data', 'big5Data', 'index-big5.txt');
  _writeIndex('euc_kr_data', 'eucKrData', 'index-euc-kr.txt');
  _writeIndex('jis0208_data', 'jis0208Data', 'index-jis0208.txt');
  _writeIndex('jis0212_data', 'jis0212Data', 'index-jis0212.txt');

  // gb18030: two-byte index + four-byte ranges (flattened pointer/cp pairs).
  final gbBuf = StringBuffer(_header('gb18030_data'));
  _appendIndexLiteral(gbBuf, 'gb18030Data', 'index-gb18030.txt');
  final ranges = _parseIndex('$_srcDir/index-gb18030-ranges.txt');
  final keys = ranges.keys.toList()..sort();
  gbBuf
    ..writeln()
    ..writeln('/// Flattened (pointerOffset, codePointOffset) pairs, sorted.')
    ..writeln('const List<int> gb18030Ranges = [');
  for (final k in keys) {
    gbBuf.writeln('  $k, 0x${ranges[k]!.toRadixString(16).toUpperCase()},');
  }
  gbBuf.writeln('];');
  _write('gb18030_data.dart', gbBuf.toString());

  stdout.writeln('done.');
}

Map<int, int> _parseIndex(String path) {
  final map = <int, int>{};
  for (final line in File(path).readAsLinesSync()) {
    final t = line.trim();
    if (t.isEmpty || t.startsWith('#')) continue;
    final parts = t.split(RegExp(r'\s+'));
    if (parts.length < 2 || !parts[1].startsWith('0x')) continue;
    final p = int.tryParse(parts[0]);
    if (p == null) continue;
    map[p] = int.parse(parts[1].substring(2), radix: 16);
  }
  if (map.isEmpty) throw StateError('no entries parsed from $path');
  return map;
}

void _writeIndex(String fileBase, String constName, String indexFile) {
  final buf = StringBuffer(_header(fileBase));
  _appendIndexLiteral(buf, constName, indexFile);
  _write('$fileBase.dart', buf.toString());
}

void _appendIndexLiteral(StringBuffer buf, String constName, String indexFile) {
  final idx = _parseIndex('$_srcDir/$indexFile');
  final len = idx.keys.reduce((a, b) => a > b ? a : b) + 1;
  final cps = List<int>.generate(len, (i) => idx[i] ?? 0xFFFD);
  buf
    ..writeln('/// Rune at position `pointer` = mapped code point; U+FFFD = hole.')
    ..writeln('const String $constName =')
    ..write(_literal(cps, indent: '    ', terminate: ';'));
}

/// Emit [cps] as adjacent single-quoted string literals, ~64 chars per line.
String _literal(List<int> cps, {required String indent, String terminate = ','}) {
  final buf = StringBuffer();
  final line = StringBuffer();
  var count = 0;
  void flush(bool last) {
    buf.write("$indent'$line'");
    buf.writeln(last ? terminate : '');
    line.clear();
    count = 0;
  }

  for (var i = 0; i < cps.length; i++) {
    line.write(_esc(cps[i]));
    count++;
    if (count == 64 && i != cps.length - 1) flush(false);
  }
  flush(true);
  return buf.toString();
}

String _esc(int cp) {
  if (cp == 0x5C) return r'\\';
  if (cp == 0x27) return r"\'";
  if (cp == 0x24) return r'\$';
  // Escape controls, invisibles and holes so the file stays inspectable.
  if (cp < 0x20 ||
      (cp >= 0x7F && cp <= 0xA0) ||
      cp == 0xAD ||
      (cp >= 0x2000 && cp <= 0x20FF) ||
      cp == 0xFEFF ||
      cp == 0xFFFD) {
    return '\\u{${cp.toRadixString(16).toUpperCase()}}';
  }
  return String.fromCharCode(cp);
}

String _header(String base) => '''
// GENERATED by tool/gen_encoding_tables.dart from the WHATWG encoding
// indexes (third-party/whatwg-encoding/). Do not edit by hand.

''';

void _write(String name, String content) {
  final f = File('$_outDir/$name');
  f.writeAsStringSync(content);
  stdout.writeln('  wrote $_outDir/$name (${content.length} chars)');
}
