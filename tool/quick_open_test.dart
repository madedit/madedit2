// dart run tool/quick_open_test.dart

import 'dart:io';

import 'package:madedit2/editor/quick_open.dart';

var _pass = 0, _fail = 0;

void check(String name, Object? got, Object? want) {
  if (got.toString() == want.toString()) {
    _pass++;
    print('  ✓ $name');
  } else {
    _fail++;
    print('  ✗ $name: got $got, want $want');
  }
}

Future<void> main() async {
  check('empty query matches with 0', fuzzyScore('', 'anything'), 0);
  check('no match → null', fuzzyScore('xyz', 'abc'), null);
  check('subsequence matches', fuzzyScore('mde', 'main_dart_editor') != null, true);
  check('case-insensitive', fuzzyScore('MAIN', 'main.dart') != null, true);
  final wordStart = fuzzyScore('ev', 'editor_view.dart')!;
  final inside = fuzzyScore('ev', 'never.dart')!;
  check('word-start matches beat mid-word', wordStart > inside, true);
  final consecutive = fuzzyScore('abc', 'abc.txt')!;
  final scattered = fuzzyScore('abc', 'a1b2c3.txt')!;
  check('consecutive beats scattered', consecutive > scattered, true);
  final short = fuzzyScore('ab', 'ab.txt')!;
  final long = fuzzyScore('ab', 'ab_very_long_name.txt')!;
  check('shorter target wins ties', short > long, true);

  final items = [
    const QuickItem('editor_view.dart', 'lib/editor', 'a', group: 2),
    const QuickItem('README.md', '', 'b', group: 1),
    const QuickItem('view.dart', 'lib/other', 'c', group: 0),
    const QuickItem('notes.txt', 'docs', 'd', group: 2),
  ];
  check(
    'empty query: grouped order',
    rankQuickItems('', items).map((i) => i.value).toList(),
    ['c', 'b', 'a', 'd'],
  );
  check(
    'ranked by file name first',
    rankQuickItems('view', items).map((i) => i.value).toList(),
    ['c', 'a'],
  );
  check(
    'path part also matches',
    rankQuickItems('editor', items).map((i) => i.value).toList(),
    ['a'],
  );
  check('unmatched drop out', rankQuickItems('zzz', items).length, 0);

  // Directory walk: caps, skips dot/build dirs, batches, cancels.
  final tmp = Directory.systemTemp.createTempSync('madedit2_qo');
  for (final p in [
    'a.txt',
    'src/b.txt',
    'src/deep/c.txt',
    '.hidden/d.txt',
    'build/e.txt',
    'src/.dotfile',
  ]) {
    File('${tmp.path}/$p')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x');
  }
  final found = <String>[];
  await for (final b in scanFilesUnder(tmp.path, batch: 2)) {
    found.addAll(b);
  }
  final names = found.map((p) => p.substring(tmp.path.length + 1).replaceAll('\\', '/')).toList()..sort();
  check('walk skips dot entries and build/', names, ['a.txt', 'src/b.txt', 'src/deep/c.txt']);
  final capped = <String>[];
  await for (final b in scanFilesUnder(tmp.path, maxFiles: 2, batch: 1)) {
    capped.addAll(b);
  }
  check('maxFiles caps the walk', capped.length, 2);
  final shallow = <String>[];
  await for (final b in scanFilesUnder(tmp.path, maxDepth: 1)) {
    shallow.addAll(b);
  }
  check('maxDepth 1 excludes src/deep', shallow.length, 2);
  var n = 0;
  await for (final b in scanFilesUnder(tmp.path, batch: 1, cancelled: () => n >= 1)) {
    n += b.length;
  }
  check('cancel stops after the first batch', n, 1);
  tmp.deleteSync(recursive: true);

  print('\npassed $_pass / failed $_fail');
  if (_fail > 0) throw StateError('failures');
}
