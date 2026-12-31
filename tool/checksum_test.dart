// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:madedit2/editor/checksum.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual == expected) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label: expected $expected, got $actual');
  }
}

void main() {
  expect(
    utf8Checksum('MD5', ''),
    'd41d8cd98f00b204e9800998ecf8427e',
    'MD5 empty',
  );
  expect(
    utf8Checksum('MD5', 'abc'),
    '900150983cd24fb0d6963f7d28e17f72',
    'MD5 abc',
  );

  expect(
    utf8Checksum('SHA-1', ''),
    'da39a3ee5e6b4b0d3255bfef95601890afd80709',
    'SHA-1 empty',
  );
  expect(
    utf8Checksum('SHA-1', 'abc'),
    'a9993e364706816aba3e25717850c26c9cd0d89d',
    'SHA-1 abc',
  );

  expect(
    utf8Checksum('SHA-224', ''),
    'd14a028c2a3a2bc9476102bb288234c415a2b01f828ea62ac5b3e42f',
    'SHA-224 empty',
  );
  expect(
    utf8Checksum('SHA-256', ''),
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'SHA-256 empty',
  );
  expect(
    utf8Checksum('SHA-256', 'abc'),
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'SHA-256 abc',
  );
  expect(
    utf8Checksum('SHA-384', ''),
    '38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b',
    'SHA-384 empty',
  );
  expect(
    utf8Checksum('SHA-512', ''),
    'cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e',
    'SHA-512 empty',
  );

  expect(
    utf8Checksum('SHA-512/224', ''),
    '6ed0dd02806fa89e25de060c19d3ac86cabb87d6a0ddd05c333b84f4',
    'SHA-512/224 empty',
  );
  expect(
    utf8Checksum('SHA-512/256', ''),
    'c672b8d1ef56ed28ab87c3622c5114069bdd3ad7b8f9737498d0c01ecef0967a',
    'SHA-512/256 empty',
  );

  for (final alg in checksumAlgorithms) {
    final bytes = utf8.encode('madedit2 checksum test');
    final oneShot = computeChecksum(alg, bytes);
    final acc = ChecksumAccumulator(alg);
    for (var i = 0; i < bytes.length; i += 3) {
      acc.add(bytes.sublist(i, i + 3 > bytes.length ? bytes.length : i + 3));
    }
    expect(acc.close().hex, oneShot?.hex, '$alg chunked matches one-shot');
  }

  expect(
    computeChecksum('CRC32', utf8.encode('abc')),
    null,
    'unsupported algorithm returns null',
  );
  expect(formatByteSize(0), '0 B', 'format bytes');
  expect(formatByteSize(1023), '1023 B', 'format bytes below KB');
  expect(formatByteSize(1024), '1.00 KB', 'format KB');
  expect(formatByteSize(1536), '1.50 KB', 'format fractional KB');
  expect(formatByteSize(1 << 20), '1.00 MB', 'format MB');
  expect(formatByteSize(1 << 30), '1.00 GB', 'format GB');

  if (failures > 0) {
    print('$failures failure(s)');
    throw StateError('$failures checksum test(s) failed');
  }
}
