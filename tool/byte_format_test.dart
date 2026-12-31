// ignore_for_file: avoid_print

import 'package:madedit2/editor/byte_format.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual == expected) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label:\n  expected <$expected>\n  got      <$actual>');
  }
}

void main() {
  expect(bytesToCArray(const <int>[]), '', 'C array empty');
  expect(bytesToHexString(const <int>[]), '', 'hex string empty');

  expect(bytesToCArray(const [0x00]), '0x00', 'C array single');
  expect(bytesToCArray(const [0x00, 0x0a, 0xff]), '0x00, 0x0A, 0xFF', 'C array three');
  expect(bytesToHexString(const [0x00, 0x0a, 0xff]), '00 0A FF', 'hex string three');
  expect(
    bytesToHexString(const [0x00, 0x0a, 0xff], separator: ''),
    '000AFF',
    'hex string no separator',
  );

  // 16 per line: the 17th byte starts a new line, no trailing comma.
  final b20 = List<int>.generate(20, (i) => i);
  expect(
    bytesToCArray(b20),
    '0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, '
    '0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F\n'
    '0x10, 0x11, 0x12, 0x13',
    'C array wraps at 16 per line',
  );
  expect(
    bytesToCArray(b20, perLine: 4),
    '0x00, 0x01, 0x02, 0x03\n'
    '0x04, 0x05, 0x06, 0x07\n'
    '0x08, 0x09, 0x0A, 0x0B\n'
    '0x0C, 0x0D, 0x0E, 0x0F\n'
    '0x10, 0x11, 0x12, 0x13',
    'C array custom perLine',
  );

  // Exactly one full line has no trailing newline.
  expect(
    bytesToCArray(List<int>.generate(16, (i) => i)).contains('\n'),
    false,
    'C array exactly 16 has no newline',
  );

  if (failures > 0) {
    print('$failures failure(s)');
    throw StateError('$failures byte_format test(s) failed');
  }
}
