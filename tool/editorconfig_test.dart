// ignore_for_file: avoid_print

import 'dart:io';

import 'package:madedit2/editor/editorconfig.dart';

int failures = 0;

void expect(Object? actual, Object? expected, String label) {
  if (actual.toString() == expected.toString()) {
    print('ok   $label');
  } else {
    failures++;
    print('FAIL $label: expected $expected, got $actual');
  }
}

Future<void> main() async {
  final parsed = parseEditorConfig('''
# comment
; comment
root = true

[*]
indent_style = space
indent_size = 2

[*.py]
indent_size = 4
''');
  expect(parsed.root, true, 'parse root');
  expect(parsed.sections.length, 2, 'parse sections');
  expect(parsed.sections.first.pattern, '*', 'parse first pattern');
  expect(parsed.sections.last.props['indent_size'], '4', 'parse last prop');

  final cfg = editorConfigFromProps({
    'indent_style': 'tab',
    'indent_size': '2',
    'tab_width': '8',
    'trim_trailing_whitespace': 'true',
    'insert_final_newline': 'false',
    'end_of_line': 'CRLF',
    'max_line_length': '100',
  });
  expect(cfg.insertSpaces, false, 'indent_style tab');
  expect(cfg.tabWidth, 8, 'tab_width wins over indent_size');
  expect(cfg.trimTrailingWhitespace, true, 'trim trailing whitespace');
  expect(cfg.insertFinalNewline, false, 'insert final newline');
  expect(cfg.endOfLine, 'crlf', 'end of line lower-cased');
  expect(cfg.maxLineLength, 100, 'max line length');

  expect(editorConfigGlobMatches('*.txt', 'a/b/c.txt'), true, 'basename glob');
  expect(editorConfigGlobMatches('src/*.js', 'src/a.js'), true, 'path glob');
  expect(
    editorConfigGlobMatches('src/*.js', 'src/deep/a.js'),
    false,
    'single star does not cross slash',
  );
  expect(editorConfigGlobMatches('**/*.js', 'a/b.js'), true, 'double star');
  expect(editorConfigGlobMatches('{*.js,*.ts}', 'a.ts'), true, 'brace alternation');
  expect(editorConfigGlobMatches('[abc].txt', 'b.txt'), true, 'character class');
  expect(editorConfigGlobMatches('[abc].txt', 'd.txt'), false, 'character class miss');

  final dir = Directory.systemTemp.createTempSync('madedit2_editorconfig_');
  try {
    File('${dir.path}${Platform.pathSeparator}.editorconfig').writeAsStringSync('''
root = true
[*]
indent_style = space
indent_size = 2
''');
    final sub = Directory('${dir.path}${Platform.pathSeparator}sub')..createSync();
    File('${sub.path}${Platform.pathSeparator}.editorconfig').writeAsStringSync('''
[*.txt]
indent_size = 4
indent_style = tab
''');
    final file = File('${sub.path}${Platform.pathSeparator}a.txt')
      ..writeAsStringSync('x\n');

    final txt = await loadEditorConfig(file.path);
    expect(txt.insertSpaces, false, 'nearest section wins');
    expect(txt.tabWidth, 4, 'nearest indent size wins');

    final py = File('${sub.path}${Platform.pathSeparator}a.py')
      ..writeAsStringSync('x\n');
    final pyCfg = await loadEditorConfig(py.path);
    expect(pyCfg.insertSpaces, true, 'parent section applies');
    expect(pyCfg.tabWidth, 2, 'parent indent size applies');
  } finally {
    dir.deleteSync(recursive: true);
  }

  if (failures > 0) {
    print('$failures failure(s)');
    exitCode = 1;
  } else {
    print('all editorconfig tests passed');
  }
}
