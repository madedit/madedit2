// The hex view's column math is what the caret, selection and click hit-test all use, so check it
// against the row text that actually gets drawn.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/hex_view.dart';

Uint8List _bytes(List<int> b) => Uint8List.fromList(b);

void main() {
  const digits = 8;

  test('what one row looks like (16 bytes)', () {
    final b = _bytes([
      for (final c in 'Hello world'.codeUnits) c,
      0x0A, 0x00, 0xFF, 0x41, 0x42,
    ]);
    final line = hexRowLine(b, 0, 16, 0, digits);
    expect(
      line,
      '00000000  48 65 6C 6C 6F 20 77 6F  72 6C 64 0A 00 FF 41 42  '
      '|Hello world...AB|',
    );
  });

  test('each byte\'s hex column lands where hexCharCol says', () {
    final b = _bytes(List.generate(16, (i) => i * 16 + i)); // 00,11,22,…,FF
    final line = hexRowLine(b, 0, 16, 0x1000, digits);
    for (var i = 0; i < hexBytesPerRow; i++) {
      final col = hexCharCol(i, digits);
      final v = (i * 16 + i).toRadixString(16).toUpperCase().padLeft(2, '0');
      expect(line.substring(col, col + 2), v, reason: 'byte $i');
    }
  });

  test('each byte\'s ascii column lands where asciiCharCol says', () {
    final text = 'ABCDEFGHIJKLMNOP';
    final b = _bytes(text.codeUnits);
    final line = hexRowLine(b, 0, 16, 0, digits);
    for (var i = 0; i < hexBytesPerRow; i++) {
      expect(line[asciiCharCol(i, digits)], text[i], reason: 'byte $i');
    }
  });

  test('non-printable bytes show as dots in the ascii column', () {
    final b = _bytes([0x00, 0x1F, 0x20, 0x7E, 0x7F, 0x80, 0xFF]);
    final line = hexRowLine(b, 0, 7, 0, digits);
    expect(line[asciiCharCol(0, digits)], '.'); // 0x00
    expect(line[asciiCharCol(1, digits)], '.'); // 0x1F
    expect(line[asciiCharCol(2, digits)], ' '); // 0x20 space is printable
    expect(line[asciiCharCol(3, digits)], '~'); // 0x7E
    expect(line[asciiCharCol(4, digits)], '.'); // 0x7F
    expect(line[asciiCharCol(6, digits)], '.'); // 0xFF
  });

  test('a last row shorter than 16 bytes keeps the columns aligned', () {
    final b = _bytes([0x41, 0x42, 0x43]);
    final full = hexRowLine(_bytes(List.filled(16, 0x41)), 0, 16, 0, digits);
    final partial = hexRowLine(b, 0, 3, 0, digits);
    expect(partial.length, full.length);
    expect(partial.substring(hexCharCol(0, digits), hexCharCol(0, digits) + 2), '41');
    // Empty slots are padded with spaces; the ascii column start does not shift.
    expect(partial[asciiCharCol(0, digits)], 'A');
    expect(partial[asciiCharCol(15, digits)], ' ');
  });

  test('extra gap in the middle (before the 8th byte)', () {
    expect(hexCharCol(8, digits) - hexCharCol(7, digits), 4); // normally 3
    expect(hexCharCol(1, digits) - hexCharCol(0, digits), 3);
  });

  test('offset column width grows with file size', () {
    expect(hexOffsetDigits(0), 8);
    expect(hexOffsetDigits(0xFFFFFFFF), 8); // 4GB is still 8 digits
    expect(hexOffsetDigits(0x1FFFFFFFF), 9); // beyond that → wider
  });

  group('nibble caret position (left/right move by half a byte)', () {
    // position = offset * 2 + nibble; 0 = high nibble, 1 = low nibble
    int pos(int offset, int nibble) => offset * 2 + nibble;

    test('right: high → low → next byte\'s high nibble', () {
      const len = 4;
      var p = pos(0, 0);
      p = hexClampNibblePos(p + 1, len);
      expect(p, pos(0, 1), reason: 'low nibble of the same byte');
      p = hexClampNibblePos(p + 1, len);
      expect(p, pos(1, 0), reason: 'high nibble of the next byte');
    });

    test('left: low → high → previous byte\'s low nibble', () {
      const len = 4;
      var p = pos(2, 1);
      p = hexClampNibblePos(p - 1, len);
      expect(p, pos(2, 0));
      p = hexClampNibblePos(p - 1, len);
      expect(p, pos(1, 1));
    });

    test('clamped to the document range', () {
      expect(hexClampNibblePos(-5, 4), pos(0, 0)); // before the start
      expect(hexClampNibblePos(999, 4), pos(3, 1)); // past the end = low nibble of the last byte
      expect(hexClampNibblePos(3, 0), 0); // empty file
    });

    test('insert mode may stop after the last byte (append position)', () {
      // Overwrite mode: at most the low nibble of the last byte.
      expect(hexClampNibblePos(999, 4), pos(3, 1));
      // Insert mode: may stop at offset == length (EOF), ready to append.
      expect(hexClampNibblePos(999, 4, allowEnd: true), pos(4, 0));
      expect(hexClampNibblePos(pos(3, 1) + 1, 4, allowEnd: true), pos(4, 0));
      // The start side is unaffected.
      expect(hexClampNibblePos(-1, 4, allowEnd: true), pos(0, 0));
    });
  });

  test('total row length agrees with asciiCharCol', () {
    final line = hexRowLine(_bytes(List.filled(16, 0)), 0, 16, 0, digits);
    expect(line.length, hexRowChars(digits));
    expect(line[hexRowChars(digits) - 1], '|'); // the closing |
  });
}
