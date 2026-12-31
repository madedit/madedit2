// Headless test for word completion (lib/editor/word_index.dart):
//   dart run tool/word_index_test.dart

import 'dart:io';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/word_index.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  // extractWords
  {
    final s = <String>{};
    extractWords('foo_bar baz1 x 12345 名詞 café naïve foo_bar', s);
    expect(
      'word extraction (short/numeric/CJK excluded, deduped)',
      (s.toList()..sort()).join(','),
      'baz1,café,foo_bar,naïve',
    );
  }

  // prefix
  expect('prefix', wordPrefixBefore('int foo = ba', 12), 'ba');
  expect('prefix (none)', wordPrefixBefore('int foo = ', 10), '');
  expect('prefix (whole word)', wordPrefixBefore('hello', 5), 'hello');

  // completions
  {
    final words = {'foobar', 'foo', 'Foobaz', 'food', 'bar', 'fo'};
    final c = completionsFor(words, 'foo', keywords: ['for', 'fooKw']);
    expect(
      'candidates: self excluded, case-insensitive, same case first, shorter first',
      c.map((x) => '${x.word}${x.keyword ? '*' : ''}').join(','),
      'food,fooKw*,foobar,Foobaz',
    );
    expect('empty prefix has no candidates', completionsFor(words, '').length, 0);
    expect('max', completionsFor(words, 'f', max: 2).length, 2);
  }

  // document scan across a chunk boundary
  final dir = await Directory.systemTemp.createTemp('word_index');
  try {
    final p = '${dir.path}${Platform.pathSeparator}w.txt';
    final sb = StringBuffer();
    // Make a word straddle the 1MB boundary: fill to just below 1MB.
    while (sb.length < (1 << 20) - 5) {
      sb.write('alpha beta ');
    }
    sb.write('straddle_word gamma\n');
    File(p).writeAsStringSync(sb.toString());
    final doc = await Document.open(p, scanOriginalLineFeeds: false);
    try {
      final words = await scanDocumentWords(doc);
      expect('word across chunks intact', words.contains('straddle_word'), true);
      expect(
        'no half words',
        words.any((w) => w.startsWith('straddle') && w != 'straddle_word'),
        false,
      );
      expect('normal words', words.containsAll(['alpha', 'beta', 'gamma']), true);
      final capped = await scanDocumentWords(doc, maxBytes: 100);
      expect('maxBytes limit', capped.length <= 3, true);
    } finally {
      await doc.close();
    }
  } finally {
    await dir.delete(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

void expect(String name, Object? actual, Object? expected) {
  final a = actual.toString();
  final e = expected.toString();
  if (a == e) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $e\n      actual $a');
  }
}
