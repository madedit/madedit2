// ignore_for_file: avoid_print

// Headless tests for the highlighted-HTML export builder:
//   dart run tool/export_html_test.dart

import 'package:madedit2/editor/export_html.dart';
import 'package:madedit2/editor/highlight.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual == expected) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label:\n  expected <$expected>\n  got      <$actual>');
  }
}

void expectTrue(bool cond, String label) =>
    expect(cond ? true : false, true, label);

void main() {
  // Escaping.
  expect(escapeHtml('a & b < c > d'), 'a &amp; b &lt; c &gt; d', 'escape &<>');
  expect(escapeHtml('plain "quoted" \'x\''), 'plain "quoted" \'x\'',
      'quotes are not escaped in text nodes');

  // cssColor.
  expect(cssColor(0xFF1E1E1E), '#1e1e1e', 'opaque -> hex');
  expect(cssColor(0x80FF0000), 'rgba(255,0,0,0.502)', 'alpha -> rgba');

  // Plain document: structure + escaping + line numbers.
  final plain = buildHtmlDocument(
    title: 'a<b',
    lines: ['x < y', '', 'z'],
    bg: 0xFFFFFFFF,
    fg: 0xFF000000,
    firstLine: 1,
    lineNumbers: true,
  );
  expectTrue(plain.contains('<!DOCTYPE html>'), 'doctype');
  expectTrue(plain.contains('<meta charset="utf-8">'), 'charset');
  expectTrue(plain.contains('<title>a&lt;b</title>'), 'title escaped');
  expectTrue(plain.contains('<span class="ln">1</span>x &lt; y'), 'line 1');
  expectTrue(plain.contains('<span class="ln">2</span>\n'), 'empty line kept');
  expectTrue(plain.contains('<span class="ln">3</span>z'), 'line 3');
  expectTrue(plain.contains('user-select:none'), 'line numbers not copied');
  expectTrue(!plain.contains('dir="rtl"'), 'default LTR');

  // Selection export: line numbers continue from firstLine.
  final sel = buildHtmlDocument(
    title: 't',
    lines: ['one', 'two'],
    firstLine: 42,
    lineNumbers: true,
  );
  expectTrue(sel.contains('<span class="ln">42</span>one'), 'selection firstLine');
  expectTrue(sel.contains('<span class="ln">43</span>two'), 'selection +1');

  // No line numbers: no gutter CSS, no spans.
  final bare = buildHtmlDocument(
    title: 't',
    lines: ['only'],
    lineNumbers: false,
  );
  expectTrue(!bare.contains('span.ln'), 'no line numbers: no gutter css');
  expectTrue(bare.contains('>only</pre>'), 'bare line inline');

  // Highlight spans: only used classes are emitted, spans wrap runs,
  // text between and around spans stays plain.
  final hl = buildHtmlDocument(
    title: 't',
    lines: ['int x = 1;'],
    spans: [
      [
        const HlSpan(0, 3, Hl.keyword),
        const HlSpan(8, 9, Hl.number),
      ],
    ],
    syntax: {Hl.keyword: 0xFF0000FF, Hl.number: 0xFF008000, Hl.comment: 0xFF808080},
    lineNumbers: false,
  );
  expectTrue(
    hl.contains('<span class="kw">int</span> x = <span class="num">1</span>;'),
    'span runs interleaved',
  );
  expectTrue(hl.contains('.kw{color:#0000ff}'), 'used class emitted');
  expectTrue(hl.contains('.num{color:#008000}'), 'second used class emitted');
  expectTrue(!hl.contains('.cmt'), 'unused class not emitted');

  // Span clamping and the sorted-forward contract (stale spans are skipped,
  // text is never duplicated).
  final clamp = buildHtmlDocument(
    title: 't',
    lines: ['ab'],
    spans: [
      [const HlSpan(0, 1, Hl.keyword), const HlSpan(1, 99, Hl.string)],
    ],
    syntax: {Hl.string: 0xFF00FF00, Hl.keyword: 0xFF0000FF},
    lineNumbers: false,
  );
  expectTrue(
    clamp.contains('<span class="kw">a</span><span class="str">b</span>'),
    'clamped forward span',
  );

  // Unknown style id renders as plain text (no crash, no class).
  final unk = buildHtmlDocument(
    title: 't',
    lines: ['zz'],
    spans: [[const HlSpan(0, 2, 99)]],
    syntax: {99: 0xFF112233},
    lineNumbers: false,
  );
  expectTrue(unk.contains('>zz</pre>'), 'unknown style -> plain');
  expectTrue(!unk.contains('{color:#112233}'), 'unknown style emits no rule');

  // RTL.
  final rtl = buildHtmlDocument(
    title: 't',
    lines: ['x'],
    lineNumbers: false,
    rtl: true,
  );
  expectTrue(rtl.contains('<pre class="code" dir="rtl">'), 'rtl dir attr');

  // Tabs survive literally; CSS carries tab-size.
  final tab = buildHtmlDocument(
    title: 't',
    lines: ['\tone'],
    lineNumbers: false,
    tabSize: 8,
  );
  expectTrue(tab.contains('\tone'), 'tab kept literally');
  expectTrue(tab.contains('tab-size:8'), 'tab-size css');

  // Empty document is still a valid page.
  final empty = buildHtmlDocument(title: 't', lines: []);
  expectTrue(empty.contains('<pre class="code">'), 'empty doc has pre');
  expectTrue(empty.trimRight().endsWith('</html>'), 'empty doc closes html');

  print(failures == 0 ? 'ALL OK' : '$failures FAILURES');
}
