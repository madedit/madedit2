// Headless test for the word-count accumulator (lib/editor/text_stats.dart):
//   dart run tool/text_stats_test.dart

import 'dart:io';

import 'package:madedit2/editor/text_stats.dart';

var _pass = 0, _fail = 0;

TextStats count(List<String> feeds) {
  final a = StatsAccumulator();
  for (final f in feeds) {
    a.feed(f);
  }
  return a.finish(feeds.join().length); // bytes irrelevant for these checks
}

void main() {
  // ── ASCII words ──
  {
    final s = count(['hello world  foo_bar 42\n']);
    expect('ASCII word count', s.words, 4);
    expect('line count', s.lines, 2); // one empty line after the newline
    expect('char count', s.chars, 24);
    expect('chars excluding whitespace', s.charsNoWs, 19);
    expect('CJK 0', s.cjk, 0);
  }

  // ── CJK: one word per character, mixed script ──
  {
    final s = count(['中文字abc測試 ひらがな 한글\n']);
    // 中文字(3) + abc(1) + 測試(2) + ひらがな(4) + 한글(2) = 12 words
    expect('CJK mixed word count', s.words, 12);
    expect('CJK char count', s.cjk, 11);
  }

  // ── a word spanning chunks counts once ──
  {
    final s = count(['hel', 'lo world']);
    expect('word across feeds not double counted', s.words, 2);
    final s2 = count(['hello ', 'world']);
    expect('feed boundary on whitespace', s2.words, 2);
    final s3 = count(['中', '文']);
    expect('CJK across feeds are separate words', s3.words, 2);
  }

  // ── punctuation separates ──
  {
    final s = count(['a,b.c;d']);
    expect('punctuation splits words', s.words, 4);
    expect('punctuation is not whitespace', s.charsNoWs, 7);
  }

  // ── surrogate pair (emoji) counts as 1 char, not a word ──
  {
    final s = count(['a🎉b']);
    expect('emoji is 1 char', s.chars, 3);
    expect('emoji splits words', s.words, 2);
  }

  // ── fullwidth / miscellaneous whitespace ──
  {
    final s = count(['a　b c d']);
    expect('Unicode whitespace splits words', s.words, 4);
    expect('Unicode whitespace not counted', s.charsNoWs, 4);
  }

  // ── CRLF: \r is whitespace, lines counted by \n ──
  {
    final s = count(['a\r\nb\r\nc']);
    expect('CRLF line count', s.lines, 3);
    expect('CRLF chars excluding whitespace', s.charsNoWs, 3);
  }

  // ── empty string ──
  expect('empty string has 0 lines', count(['']).lines, 0);

  // ── extension-area CJK (astral ideograph) ──
  {
    final s = count(['\u{20000}']); // CJK extension B
    expect('astral ideograph counts as CJK', '${s.cjk}/${s.words}/${s.chars}', '1/1/1');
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
