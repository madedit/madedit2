// Headless test for the single-instance guard (lib/util/single_instance.dart):
//   dart run tool/single_instance_test.dart
//
// Covers claim/handoff/buffering, absolutized forwarded paths, and the stale
// lock paths (closed instance, corrupt file, wrong token).

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/util/single_instance.dart';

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

// Let the server's async accept/handle run.
Future<void> _settle() => Future.delayed(const Duration(milliseconds: 200));

Future<void> main() async {
  final tmp = await Directory.systemTemp.createTemp('madedit2_si');
  final dir = tmp.path;
  final lockPath = '$dir${Platform.pathSeparator}instance.lock';

  // First claim succeeds and writes the lock.
  final first = await SingleInstance.claim(dir, []);
  expect('first instance claims', first != null, true);
  expect('lock file written', File(lockPath).existsSync(), true);

  // A second launch hands its args off and gets null back.
  final got = <List<String>>[];
  first!.onArgs = got.add;
  final second = await SingleInstance.claim(dir, ['a.txt']);
  expect('second instance returns null after forwarding', second, null);
  await _settle();
  expect('first instance receives forwarded args', got.length, 1);
  expect('forwarded path made absolute', got.single.single, File('a.txt').absolute.path);

  // Args arriving before a handler is attached are buffered, then flushed.
  first.onArgs = null;
  final third = await SingleInstance.claim(dir, ['b.txt']);
  expect('forwarding works without handler', third, null);
  await _settle();
  final buffered = <List<String>>[];
  first.onArgs = buffered.add;
  expect('late handler receives buffered args', buffered.length, 1);

  // A bare relaunch (no files) still hands off — "come to front".
  final bare = <List<String>>[];
  first.onArgs = bare.add;
  expect('relaunch without args also forwards', await SingleInstance.claim(dir, []), null);
  await _settle();
  expect('receives empty arg list', '${bare.length}/${bare.single.length}', '1/0');

  // Closed instance: lock gone, the next launch claims.
  await first.close();
  expect('close removes lock file', File(lockPath).existsSync(), false);
  final fourth = await SingleInstance.claim(dir, []);
  expect('can claim again after original closes', fourth != null, true);

  // Corrupt lock file → handshake fails → claim.
  await fourth!.close();
  await File(lockPath).writeAsString('not json at all');
  final fifth = await SingleInstance.claim(dir, []);
  expect('corrupt lock file still claims', fifth != null, true);

  // Right port, wrong token (foreign/overwritten lock) → rejected → the
  // newcomer claims for itself instead of handing off.
  final lockJson = jsonDecode(await File(lockPath).readAsString()) as Map;
  await File(lockPath).writeAsString(
    jsonEncode({'port': lockJson['port'], 'token': 'deadbeef'}),
  );
  final sixth = await SingleInstance.claim(dir, []);
  expect('token mismatch -> new instance claims itself', sixth != null, true);

  await sixth!.close();
  await fifth!.close();
  try {
    await tmp.delete(recursive: true);
  } catch (_) {}

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exitCode = 1;
}
