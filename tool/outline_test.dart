// Headless test for the document outline (lib/editor/outline.dart) using
// the shipped assets/outline.json rules:
//   dart run tool/outline_test.dart

import 'dart:io';

import 'package:madedit2/editor/document.dart';
import 'package:madedit2/editor/outline.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final cfg = OutlineConfig.fromJsonString(
    File('assets/outline.json').readAsStringSync(),
  );
  expect('loaded languages > 10', cfg.byName.length > 10, true);
  expect('extension mapping', cfg.forPath('x/y/a.py')?.name, 'python');
  expect('unknown extension', cfg.forPath('a.unknownext'), null);
  expect('no extension', cfg.forPath('Makefile'), null);

  String names(Iterable<OutlineItem> it) =>
      it.map((i) => '${i.kind}:${i.name}@${i.depth}').join(',');

  // python
  final py = cfg.byName['python']!;
  expect(
    'python class/def and indent depth',
    names([
      matchLine(py, 'class Foo(Base):')!,
      matchLine(py, '    def bar(self):')!,
      matchLine(py, '    async def baz():')!,
    ]),
    'class:Foo@0,function:bar@1,function:baz@1',
  );
  expect('python non-definition line', matchLine(py, '    return def_value'), null);

  // markdown: depth from #'s
  final md = cfg.byName['markdown']!;
  expect(
    'markdown heading depth',
    names([matchLine(md, '# Title')!, matchLine(md, '### Sub ###')!]),
    'heading:Title@0,heading:Sub@2',
  );

  // javascript
  final js = cfg.byName['javascript']!;
  expect(
    'js function/class/arrow/method',
    names([
      matchLine(js, 'export function foo(a, b) {')!,
      matchLine(js, 'class Bar extends Baz {')!,
      matchLine(js, 'const add = (a, b) => a + b;')!,
      matchLine(js, '  async render() {')!,
    ]),
    'function:foo@0,class:Bar@0,function:add@0,method:render@0',
  );
  expect('js if is not a method', matchLine(js, '  if (x) {'), null);

  // dart
  final dart = cfg.byName['dart']!;
  expect(
    'dart class/method',
    names([
      matchLine(dart, 'class Foo extends Bar {')!,
      matchLine(dart, '  Future<void> load(String p) async {')!,
      matchLine(dart, '  int get length => _n;') ??
          const OutlineItem(name: '-', kind: '-', depth: 0, offset: 0, line: 0),
    ]),
    'class:Foo@0,function:load@0,-:-@0',
  );
  expect('dart call is not a definition', matchLine(dart, '    foo(bar);'), null);

  // c-like
  final c = cfg.byName['c']!;
  expect(
    'c function/struct',
    names([
      matchLine(c, 'static int parse_line(const char *s, int n)')!,
      matchLine(c, 'struct point {')!,
      matchLine(c, 'void main() {')!,
    ]),
    'function:parse_line@0,class:point@0,function:main@0',
  );
  expect('c if does not count', matchLine(c, '  if (a) {'), null);
  expect(
    'c++ ctor/dtor/multi-line params/return type on previous line',
    names([
      matchLine(
        c,
        'FlutterWindow::FlutterWindow(const flutter::DartProject& p)',
      )!,
      matchLine(c, 'FlutterWindow::~FlutterWindow() {}')!,
      matchLine(
        c,
        'FlutterWindow::MessageHandler(HWND hwnd, UINT const message,',
      )!,
      matchLine(c, 'void foo(int a,')!,
    ]),
    'function:FlutterWindow::FlutterWindow@0,function:FlutterWindow::~FlutterWindow@0,'
        'function:FlutterWindow::MessageHandler@0,function:foo@0',
  );
  expect('c++ static call does not count', matchLine(c, '  Win32Window::OnDestroy();'), null);
  expect(
    'c++ return call does not count',
    matchLine(c, '  return Win32Window::OnCreate();'),
    null,
  );
  expect('c declaration (semicolon) does not count', matchLine(c, 'int parse(const char *s);'), null);

  // rust / go / lua / shell
  expect(
    'rust',
    names([
      matchLine(
        cfg.byName['rust']!,
        'pub async fn run(&self) -> Result<()> {',
      )!,
      matchLine(cfg.byName['rust']!, 'impl<T> Display for Foo<T> {')!,
    ]),
    'function:run@0,class:Foo<T>@0',
  );
  expect(
    'go',
    names([matchLine(cfg.byName['go']!, 'func (s *Srv) Start() error {')!]),
    'function:Start@0',
  );
  expect(
    'lua',
    names([matchLine(cfg.byName['lua']!, 'local function helper(x)')!]),
    'function:helper@0',
  );
  expect(
    'shell',
    names([matchLine(cfg.byName['shell']!, 'my_func() {')!]),
    'function:my_func@0',
  );

  // scan a real document: offsets and line numbers, window boundary
  final dir = await Directory.systemTemp.createTemp('outline_test');
  try {
    final p = '${dir.path}${Platform.pathSeparator}big.py';
    final sb = StringBuffer();
    final expectLines = <int>[];
    var line = 0;
    for (var i = 0; i < 40000; i++) {
      if (i % 1000 == 0) {
        expectLines.add(line);
        sb.write('def f$i():\n');
      } else {
        sb.write('    x = $i  # padding line to push past the 1MB window\n');
      }
      line++;
    }
    File(p).writeAsStringSync(sb.toString());
    final doc = await Document.open(p, scanOriginalLineFeeds: false);
    try {
      final r = await scanOutline(doc, py);
      expect('scanned item count', r.items.length, 40);
      expect('not truncated', r.truncated, false);
      expect(
        'line numbers correct across windows',
        r.items.map((i) => i.line).join(','),
        expectLines.join(','),
      );
      final last = r.items.last;
      final head = (await doc.readRangeDecoded(last.offset, 12)).text;
      expect('offset points to line start', head.startsWith('def f39000'), true);
      final capped = await scanOutline(doc, py, maxBytes: 100000);
      expect('limit truncates', capped.truncated, true);
      expect('items remain after truncation', capped.items.isNotEmpty, true);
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
