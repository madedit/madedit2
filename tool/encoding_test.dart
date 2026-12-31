// Headless tests for the text encoding layer:
//   dart run tool/encoding_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/encoding/codecs.dart';
import 'package:madedit2/editor/encoding/detector.dart';

var _pass = 0, _fail = 0;

void main() {
  // ── UTF-8 decode: byte<->code unit map (incl. emoji surrogate pair) ──
  {
    // "A中😀" = 41 | E4 B8 AD | F0 9F 98 80
    final b = Uint8List.fromList([
      0x41,
      0xE4,
      0xB8,
      0xAD,
      0xF0,
      0x9F,
      0x98,
      0x80,
    ]);
    final d = utf8TextCodec.decode(b);
    expect('UTF-8 decoded text', d.text, 'A中😀');
    expect(
      'UTF-8 offsets (both emoji code units map to its first byte)',
      d.byteOffsets.join(','),
      '0,1,4,4',
    );
    expect('UTF-8 byteForCodeUnit(3)', d.byteForCodeUnit(3), 4);
    expect('UTF-8 byteForCodeUnit(4)=end', d.byteForCodeUnit(4), 8);
    expect('UTF-8 codeUnitForByte(2)=middle of CJK char', d.codeUnitForByte(2), 1);
    expect('UTF-8 codeUnitForByte(5)=first CU of emoji', d.codeUnitForByte(5), 2);
    expect('UTF-8 codeUnitForByte(8)=end', d.codeUnitForByte(8), 4);
  }

  // ── UTF-8 invalid/truncated -> one U+FFFD per byte ──
  {
    final d = utf8TextCodec.decode(Uint8List.fromList([0x41, 0xFF, 0x42]));
    expect('UTF-8 invalid byte -> FFFD', d.text, 'A�B');
    final t = utf8TextCodec.decode(Uint8List.fromList([0xE4, 0xB8]));
    expect('UTF-8 truncated sequence -> FFFD per byte', t.text, '��');
    expect('UTF-8 truncated offsets', t.byteOffsets.join(','), '0,1');
  }

  // ── UTF-8 encode round-trip ──
  {
    final e = utf8TextCodec.encode('A中😀');
    expect('UTF-8 encode round-trip', _hex(e.bytes), '41 e4 b8 ad f0 9f 98 80');
    expect('UTF-8 no fallback', e.fallbackCount, 0);
  }

  // ── UTF-16 LE: decode/encode/surrogate pairs ──
  {
    // "A中😀" LE = 41 00 | 2D 4E | 3D D8 00 DE
    final b = Uint8List.fromList([
      0x41,
      0x00,
      0x2D,
      0x4E,
      0x3D,
      0xD8,
      0x00,
      0xDE,
    ]);
    final d = utf16LeTextCodec.decode(b);
    expect('UTF-16LE decode', d.text, 'A中😀');
    // 😀 is one character: both of its code units map to its first byte (4),
    // per the DecodedText contract — the old '0,2,4,6' encoded the bug that
    // made Backspace delete half a surrogate pair.
    expect('UTF-16LE offsets', d.byteOffsets.join(','), '0,2,4,4');
    final e = utf16LeTextCodec.encode('A中😀');
    expect('UTF-16LE encode round-trip', _hex(e.bytes), _hex(b));
  }
  {
    final d = utf16BeTextCodec.decode(
      Uint8List.fromList([0x00, 0x41, 0x4E, 0x2D]),
    );
    expect('UTF-16BE decode', d.text, 'A中');
  }
  {
    // Lone surrogate -> FFFD; trailing odd byte -> FFFD
    final d = utf16LeTextCodec.decode(
      Uint8List.fromList([0x3D, 0xD8, 0x41, 0x00, 0x0A]),
    );
    expect('UTF-16LE lone surrogate + trailing odd byte', d.text, '�A�');
    expect('UTF-16LE lone surrogate offsets', d.byteOffsets.join(','), '0,2,4');
  }

  // ── UTF-32 LE round-trip ──
  {
    final e = utf32LeTextCodec.encode('A😀');
    expect('UTF-32LE encode', _hex(e.bytes), '41 00 00 00 00 f6 01 00');
    final d = utf32LeTextCodec.decode(e.bytes);
    expect('UTF-32LE decode round-trip', d.text, 'A😀');
    expect(
      'UTF-32LE offsets (surrogate pair shares one 4-byte unit)',
      d.byteOffsets.join(','),
      '0,4,4',
    );
  }

  // ── Latin-1 + U+XXXX fallback ──
  {
    final d = latin1TextCodec.decode(Uint8List.fromList([0x41, 0xE9]));
    expect('Latin-1 decode', d.text, 'Aé');
    final e1 = latin1TextCodec.encode('Aé');
    expect('Latin-1 encode', _hex(e1.bytes), '41 e9');
    final e2 = latin1TextCodec.encode('€x');
    expect(
      'Latin-1 unencodable -> literal U+20AC text',
      String.fromCharCodes(e2.bytes),
      'U+20ACx',
    );
    expect('Latin-1 fallbackCount', e2.fallbackCount, 1);
    expect('Latin-1 canEncode(é)', latin1TextCodec.canEncode(0xE9), true);
    expect('Latin-1 canEncode(€)', latin1TextCodec.canEncode(0x20AC), false);
  }

  // ── U+XXXX notation ──
  {
    expect('code point notation 4 digits', codePointNotation(0x41), 'U+0041');
    expect('code point notation 5 digits', codePointNotation(0x1F600), 'U+1F600');
  }

  // ── registry ──
  {
    expect('registry lookup UTF-16 LE', textCodecByName('UTF-16 LE')?.unitSize, 2);
    expect('registry unknown name -> null', textCodecByName('NoSuch'), null);
    expect(
      'registry total (5 Unicode + 6 CJK + Latin-1 + 27 single-byte)',
      allTextCodecs.length,
      39,
    );
    expect('UTF-16 cannot scan lines by 0x0A', utf16LeTextCodec.newlineByteScanSafe, false);
    expect('UTF-8 can scan lines by 0x0A', utf8TextCodec.newlineByteScanSafe, true);
    expect(
      'Big5 can scan lines by 0x0A (trail never 0x0A)',
      textCodecByName('Big5')!.newlineByteScanSafe,
      true,
    );
  }

  // ── Big5 ──
  {
    final big5 = textCodecByName('Big5')!;
    final d = big5.decode(Uint8List.fromList([0xA4, 0xA4, 0xA4, 0xE5]));
    expect('Big5 decode CJK', d.text, '中文');
    expect('Big5 offsets (2 bytes per char)', d.byteOffsets.join(','), '0,2');
    expect(
      'Big5 decode char with trail 0x5C',
      big5.decode(Uint8List.fromList([0xB3, 0x5C])).text,
      '許',
    );
    expect(
      'Big5 encode round-trip',
      _hex(big5.encode('中文abc').bytes),
      'a4 a4 a4 e5 61 62 63',
    );
    final emoji = big5.encode('中😀');
    expect(
      'Big5 emoji -> literal U+1F600 text',
      big5.decode(emoji.bytes).text,
      '中U+1F600',
    );
    expect('Big5 emoji fallbackCount', emoji.fallbackCount, 1);
  }

  // ── GBK / GB18030 ──
  {
    expect(
      'GBK decode CJK',
      gbkTextCodec.decode(Uint8List.fromList([0xD6, 0xD0, 0xCE, 0xC4])).text,
      '中文',
    );
    expect(
      'GBK encode round-trip',
      _hex(gbkTextCodec.encode('中文').bytes),
      'd6 d0 ce c4',
    );
    // Four-byte: pointer 0 = U+0080 -> 81 30 81 30
    expect(
      'GB18030 four-byte decode',
      gb18030TextCodec
          .decode(Uint8List.fromList([0x81, 0x30, 0x81, 0x30]))
          .text,
      '\u0080',
    );
    expect(
      'GB18030 four-byte encode',
      _hex(gb18030TextCodec.encode('\u0080').bytes),
      '81 30 81 30',
    );
    final rt = gb18030TextCodec.encode('😀');
    expect(
      'GB18030 emoji round-trip (all of Unicode encodable)',
      gb18030TextCodec.decode(rt.bytes).text,
      '😀',
    );
    expect('GB18030 emoji no fallback', rt.fallbackCount, 0);
    expect('GBK emoji has fallback', gbkTextCodec.encode('😀').fallbackCount, 1);
  }

  // ── Shift-JIS ──
  {
    final sjis = textCodecByName('Shift-JIS')!;
    expect(
      'SJIS decode Japanese',
      sjis
          .decode(Uint8List.fromList([0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA]))
          .text,
      '日本語',
    );
    expect(
      'SJIS encode round-trip',
      _hex(sjis.encode('日本語').bytes),
      '93 fa 96 7b 8c ea',
    );
    expect('SJIS half-width katakana', sjis.decode(Uint8List.fromList([0xB1])).text, 'ｱ');
    expect('SJIS ¥ -> 0x5C', _hex(sjis.encode('¥').bytes), '5c');
  }

  // ── EUC-JP / EUC-KR ──
  {
    final eucjp = textCodecByName('EUC-JP')!;
    expect(
      'EUC-JP decode kanji',
      eucjp.decode(Uint8List.fromList([0xC6, 0xFC])).text,
      '日',
    );
    expect(
      'EUC-JP half-width katakana (8E prefix)',
      eucjp.decode(Uint8List.fromList([0x8E, 0xB1])).text,
      'ｱ',
    );
    expect('EUC-JP encode round-trip', _hex(eucjp.encode('日').bytes), 'c6 fc');
    final euckr = textCodecByName('EUC-KR')!;
    expect(
      'EUC-KR decode hangul',
      euckr.decode(Uint8List.fromList([0xB0, 0xA1])).text,
      '가',
    );
    expect('EUC-KR encode round-trip', _hex(euckr.encode('가').bytes), 'b0 a1');
  }

  // ── Single-byte code pages (spot checks of generated tables) ──
  {
    final w1252 = textCodecByName('Windows-1252')!;
    expect(
      'CP1252 0x80 → €',
      w1252.decode(Uint8List.fromList([0x80])).text,
      '€',
    );
    expect('CP1252 € encode', _hex(w1252.encode('€').bytes), '80');
    final koi = textCodecByName('KOI8-R')!;
    final rt = koi.encode('Привет');
    expect('KOI8-R round-trip', koi.decode(rt.bytes).text, 'Привет');
    expect('KOI8-R no fallback', rt.fallbackCount, 0);
  }

  // ── All codecs: ASCII round-trip + every detector name resolves to a codec ──
  {
    String? bad;
    for (final c in allTextCodecs) {
      final e = c.encode('Test 123\n');
      if (e.fallbackCount != 0 || c.decode(e.bytes).text != 'Test 123\n') {
        bad = c.name;
        break;
      }
    }
    expect('all 39 codecs ASCII round-trip', bad ?? 'ok', 'ok');
    var missing = '';
    for (final n in ['Big5', 'GBK', 'Shift-JIS', 'EUC-KR', 'EUC-JP']) {
      if (textCodecByName(n) == null) missing += ' $n';
    }
    expect('every name the detector reports is registered', missing, '');
  }

  // ── Detection: BOM ──
  {
    expect('detect UTF-8 BOM', _det([0xEF, 0xBB, 0xBF, 0x41]), 'UTF-8/3/true');
    expect(
      'detect UTF-16LE BOM',
      _det([0xFF, 0xFE, 0x41, 0x00]),
      'UTF-16 LE/2/true',
    );
    expect(
      'detect UTF-16BE BOM',
      _det([0xFE, 0xFF, 0x00, 0x41]),
      'UTF-16 BE/2/true',
    );
    expect(
      'detect UTF-32LE BOM (wins over UTF-16LE)',
      _det([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00]),
      'UTF-32 LE/4/true',
    );
    expect(
      'detect UTF-32BE BOM',
      _det([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x41]),
      'UTF-32 BE/4/true',
    );
  }

  // ── Detection: BOM-less Unicode (NUL distribution) ──
  {
    expect(
      'detect BOM-less UTF-16LE (ASCII content)',
      _det('hello world\n'.codeUnits.expand((c) => [c, 0]).toList()),
      'UTF-16 LE/0/true',
    );
    expect(
      'detect BOM-less UTF-16BE',
      _det('hello world\n'.codeUnits.expand((c) => [0, c]).toList()),
      'UTF-16 BE/0/true',
    );
    expect(
      'detect BOM-less UTF-32LE',
      _det('hi\n'.codeUnits.expand((c) => [c, 0, 0, 0]).toList()),
      'UTF-32 LE/0/true',
    );
  }

  // ── Detection: UTF-8 ──
  {
    expect('detect pure ASCII -> UTF-8', _det('hello\n'.codeUnits), 'UTF-8/0/true');
    expect(
      'detect valid multi-byte UTF-8',
      _det([0x41, 0xE4, 0xB8, 0xAD, 0x0A]),
      'UTF-8/0/true',
    );
    expect(
      'detect UTF-8 despite truncation at sample edge',
      _det([0xE4, 0xB8, 0xAD, 0xE4, 0xB8]),
      'UTF-8/0/true',
    );
  }

  // ── Detection: DBCS ──
  {
    // Big5 "許功蓋中文" (許功蓋 have trail=0x5C, the classic distinguishing feature)
    final big5 = [
      0xB3,
      0x5C,
      0xA5,
      0x5C,
      0xBB,
      0x5C,
      0xA4,
      0xA4,
      0xA4,
      0xE5,
      0x0A,
    ];
    expect('detect Big5', _det(big5), 'Big5/0/true');
    // GBK "中文" = D6D0 CEC4 (GB2312 common area)
    expect('detect GBK', _det([0xD6, 0xD0, 0xCE, 0xC4, 0x0A]), 'GBK/0/true');
    // Shift-JIS "日本語" = 93FA 967B 8CEA (level-1 kanji area)
    expect(
      'detect Shift-JIS',
      _det([0x93, 0xFA, 0x96, 0x7B, 0x8C, 0xEA, 0x0A]),
      'Shift-JIS/0/true',
    );
    // Big5 mixed into ASCII must also be detected.
    final mixed = <int>[
      ...'x = "'.codeUnits,
      ...big5.sublist(0, 10),
      ...'";\n'.codeUnits,
    ];
    expect('detect Big5 mixed with ASCII', _det(mixed), 'Big5/0/true');
  }

  // ── Detection: BOM-less multi-line CJK UTF-16 (few NULs, only from newlines) ──
  {
    List<int> le(String s) =>
        s.codeUnits.expand((c) => [c & 0xFF, c >> 8]).toList();
    List<int> be(String s) =>
        s.codeUnits.expand((c) => [c >> 8, c & 0xFF]).toList();
    expect(
      'detect BOM-less CJK UTF-16LE',
      _det(le('中文字組\n中文字組\n')),
      'UTF-16 LE/0/true',
    );
    expect(
      'detect BOM-less CJK UTF-16BE',
      _det(be('中文字組\n中文字組\n')),
      'UTF-16 BE/0/true',
    );
    // Mixed with ASCII must also hit (higher NUL ratio, but below the parity threshold).
    expect('detect BOM-less mixed UTF-16LE', _det(le('x=中文\ny=文\n')), 'UTF-16 LE/0/true');
  }

  // ── Detection: undecidable -> fall back to UTF-8 (not confident) ──
  {
    expect('detect empty sample -> fallback', _det([]), 'UTF-8/0/false');
    expect('detect all-invalid -> fallback', _det([0x41, 0xFF, 0x41]), 'UTF-8/0/false');
    // NULs without any unit pattern (binary-like) -> fallback
    expect(
      'detect scattered NULs -> fallback',
      _det([0x4D, 0x5A, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 0x04]),
      'UTF-8/0/false',
    );
  }

  // ── binary sniffing (auto hex mode) ──
  {
    bool bin(List<int> b) => looksBinary(Uint8List.fromList(b));
    expect('binary: empty', bin([]), false);
    expect('binary: ASCII text', bin('hello\nworld\r\n'.codeUnits), false);
    expect('binary: UTF-8 CJK', bin(utf8.encode('中文\n')), false);
    expect('binary: contains NUL', bin([0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00]), true);
    expect(
      'binary: UTF-16 LE text (with NULs) is not binary',
      bin([0x68, 0, 0x69, 0, 0x0A, 0, 0x68, 0, 0x69, 0, 0x0A, 0]),
      false,
    );
    expect(
      'binary: UTF-16 BOM is not binary',
      bin([0xFF, 0xFE, 0x00, 0x00, 0x68, 0]),
      false,
    );
    expect(
      'binary: many control chars',
      bin(List<int>.generate(64, (i) => i % 3 == 0 ? 0x01 : 0x41)),
      true,
    );
    expect(
      'binary: few control chars / ANSI color codes is text',
      bin('\x1b[31mred\x1b[0m\n\x1b[32mgreen\x1b[0m\n'.codeUnits),
      false,
    );
    expect('binary: fewer than 8 control chars', bin([0x01, 0x02, 0x03, 0x41]), false);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');

String _det(List<int> bytes) {
  final g = detectEncoding(Uint8List.fromList(bytes));
  return '${g.codecName}/${g.bomLength}/${g.confident}';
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
