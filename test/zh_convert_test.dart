// Tests for Simplified/Traditional Chinese conversion (zh_convert.dart):
// dictionary behavior of each profile (word-level, not glyph-level) and the
// Document pipeline (whole-file run as one undo step, selection range,
// over-long line skip, unencodable fallback under a legacy codec).
//
// dataDir points at the package's source-tree dictionaries, resolved via
// package_config.json — deterministic, and independent of the app-only
// asset-extraction path (which needs path_provider, unavailable under
// `flutter test`). The native OpenCC library itself does load here, which
// the whole-file tests exercise for real.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/encoding/codecs.dart';
import 'package:madedit2/editor/zh_convert.dart';

String? _dataDir;

String zhDataDir() {
  if (_dataDir != null) return _dataDir!;
  final cfg = Platform.packageConfig != null
      ? File.fromUri(Uri.parse(Platform.packageConfig!))
      : File('.dart_tool/package_config.json');
  final pkgs = (jsonDecode(cfg.readAsStringSync())['packages'] as List)
      .cast<Map<String, dynamic>>();
  final root =
      pkgs.firstWhere((p) => p['name'] == 'flutter_opencc_plus')['rootUri']
          as String;
  var dir = Uri.parse(root).toFilePath();
  while (dir.endsWith('/') || dir.endsWith(r'\')) {
    dir = dir.substring(0, dir.length - 1);
  }
  dir = '$dir${Platform.pathSeparator}assets${Platform.pathSeparator}opencc';
  expect(File('$dir${Platform.pathSeparator}s2t.json').existsSync(), isTrue);
  return _dataDir = dir;
}

var _n = 0;

Future<Document> _open(List<int> bytes) async {
  final dir = Directory.systemTemp.createTempSync('zh_convert_test');
  addTearDown(() => dir.deleteSync(recursive: true));
  final path = '${dir.path}${Platform.pathSeparator}t${_n++}.txt';
  File(path).writeAsBytesSync(bytes);
  return Document.open(path);
}

Future<String> _all(Document doc) async =>
    utf8.decode(await doc.readAllBytes());

/// Convert [text] (UTF-8 doc, whole file) and return the resulting text.
Future<String> _convert(String text, String op) async {
  final doc = await _open(utf8.encode(text));
  try {
    final r = await applyZhConvert(doc, op, dataDir: zhDataDir());
    expect(r.error, isNull);
    return await _all(doc);
  } finally {
    await doc.close();
  }
}

void main() {
  test('profiles convert words, not just glyphs', () async {
    // t2s: one-to-many collapses (hair 髮 → 发), glyph pairs (電 → 电).
    expect(await _convert('電腦', 'zhToSimplified'), '电脑');
    expect(await _convert('頭髮', 'zhToSimplified'), '头发');
    // s2t: context picks 發 vs 髮, 里 vs 裡.
    expect(await _convert('发行', 'zhToTraditional'), '發行');
    expect(await _convert('头发', 'zhToTraditional'), '頭髮');
    expect(await _convert('里面', 'zhToTraditional'), '裏面');
    // HK vs TW glyph conventions: the generic s2t upgrades 台→臺 while the
    // HK profile deliberately keeps HK convention 台 (OpenCC excludes the
    // upgrade from s2hk); hk2s maps Traditional glyphs back to Simplified.
    expect(await _convert('台北', 'zhToTraditionalHk'), '台北');
    expect(await _convert('台北', 'zhToTraditional'), '臺北');
    expect(await _convert('台灣', 'zhToTraditionalHk'), '台灣');
    expect(await _convert('頭髮', 'zhHkToSimplified'), '头发');
    expect(await _convert('头发', 'zhToTraditionalHk'), '頭髮');
    // Regional-wording variants: TW terms → Mainland terms...
    expect(await _convert('軟體', 'zhToSimplifiedTerms'), '软件');
    expect(await _convert('伺服器', 'zhToSimplifiedTerms'), '服务器');
    // ...and Mainland terms → TW terms (plain s2t would keep 软件 as 軟件).
    expect(await _convert('软件', 'zhToTraditionalTerms'), '軟體');
    expect(await _convert('服务器', 'zhToTraditionalTerms'), '伺服器');
    // The plain pair does NOT swap terms: that's the default the user gets.
    expect(await _convert('软件', 'zhToTraditional'), '軟件');
    expect(await _convert('網路', 'zhToSimplified'), '网路'); // tw2sp would give 网络
  });

  test(
    'whole-file run changes only CJK lines and undoes in one step',
    () async {
      const src = '頭髮医生\n发行商\nEnglish line\n最後一行的';
      final doc = await _open(utf8.encode(src));
      try {
        final r = await applyZhConvert(
          doc,
          'zhToSimplified',
          dataDir: zhDataDir(),
        );
        expect(await _all(doc), '头发医生\n发行商\nEnglish line\n最后一行的');
        expect(
          r.changedLines,
          2,
        ); // line 2 is already simplified; line 3 is English
        expect(r.scannedLines, 4);
        expect(r.error, isNull);
        expect(r.reverses, isNotEmpty);
        // One group = one undo step back to the original bytes.
        await doc.apply(ReverseEdit.group(r.reverses.reversed.toList()));
        expect(await _all(doc), src);
      } finally {
        await doc.close();
      }
    },
  );

  test('a limited range touches only the lines it covers', () async {
    const src = '頭髮医生\n发行商\n';
    final doc = await _open(utf8.encode(src));
    try {
      final e = await doc.nextLineStart(
        await doc.lineStartOf(0),
      ); // after line 1
      final r = await applyZhConvert(
        doc,
        'zhToSimplified',
        start: 0,
        end: e,
        dataDir: zhDataDir(),
      );
      expect(await _all(doc), '头发医生\n发行商\n');
      expect(r.changedLines, 1);
      expect(r.scannedLines, 1);
    } finally {
      await doc.close();
    }
  });

  test('over-long lines pass through untouched and are counted', () async {
    // One line beyond the streaming window (searchChunk = 1 MiB): converting
    // it would mean unbounded memory, so it stays as-is.
    final huge = '汉' * 400000; // 1.2 MB UTF-8
    final doc = await _open(utf8.encode('头发\n$huge'));
    try {
      final r = await applyZhConvert(
        doc,
        'zhToTraditional',
        dataDir: zhDataDir(),
      );
      expect(r.skippedLong, 1);
      expect(r.changedLines, 1);
      final out = await _all(doc);
      expect(out.startsWith('頭髮\n'), isTrue);
      expect(out.substring(3), huge); // unchanged
    } finally {
      await doc.close();
    }
  });

  test('output the file codec cannot encode falls back with a count', () async {
    // 發 exists in Big5; its simplified 发 does not. The rune-codec fallback
    // writes the ASCII "U+XXXX" literal and reports the count (same contract
    // the user-script transform uses, surfaced by the same toast).
    final big5 = allTextCodecs.firstWhere((c) => c.name == 'Big5');
    final doc = await _open(big5.encode('發動').bytes);
    try {
      doc.codec = big5;
      final r = await applyZhConvert(
        doc,
        'zhToSimplified',
        dataDir: zhDataDir(),
      );
      expect(r.changedLines, 1);
      expect(r.fallbackCount, greaterThan(0));
      final out = String.fromCharCodes(await doc.readAllBytes());
      expect(out.toLowerCase(), contains('u+53d1'));
    } finally {
      await doc.close();
    }
  });
}
