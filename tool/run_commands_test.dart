// Headless test for external commands (lib/editor/run_commands.dart):
//   dart run tool/run_commands_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:madedit2/editor/run_commands.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  // Document-derived values that could escape the user's command once
  // pasted in unquoted → the shell asks first. Plain words/paths do not.
  expect('risky: quotes', shellRiskyValue('x"; rm -rf ~; echo "'), true);
  expect('risky: newline', shellRiskyValue('a\nb'), true);
  expect('risky: pipe', shellRiskyValue('a | b'), true);
  expect('risky: \$()', shellRiskyValue(r'$(id)'), true);
  expect('risky: backticks', shellRiskyValue('`id`'), true);
  expect('plain word not risky', shellRiskyValue('hello_world'), false);
  expect('backslash path is risky', shellRiskyValue(r'C:\dir\file.txt'), true); // backslash
  expect('POSIX path not risky', shellRiskyValue('/usr/bin/grep'), false);
  expect('CJK not risky', shellRiskyValue('測試 文字'), false);
  expect('only used placeholders are read', usesRunPlaceholder(r'echo $(FILE_NAME)', r'$(CURRENT_LINE)'), false);
  expect('used placeholder is read', usesRunPlaceholder(r'grep "$(CURRENT_LINE)" *', r'$(CURRENT_LINE)'), true);

  const ctx = RunContext(
    path: r'C:\work\src\main.dart',
    currentWord: 'foo',
    currentLine: 'void foo() {}',
    selection: '',
    lineNumber: 12,
  );
  expect(
    'placeholder expansion',
    expandRunPlaceholders(
      r'x "$(FULL_CURRENT_PATH)" $(CURRENT_DIRECTORY) $(FILE_NAME) $(NAME_PART) $(EXT_PART) $(CURRENT_WORD) $(CURRENT_LINE_NUMBER)',
      ctx,
    ),
    r'x "C:\work\src\main.dart" C:\work\src main.dart main dart foo 12',
  );
  expect(
    'selection beats word at caret',
    expandRunPlaceholders(
      r'$(CURRENT_WORD)',
      const RunContext(currentWord: 'a', selection: 'sel'),
    ),
    'sel',
  );
  expect(
    'untitled',
    expandRunPlaceholders(
      r'[$(FILE_NAME)][$(CURRENT_DIRECTORY)]',
      const RunContext(),
    ),
    '[][]',
  );
  expect(
    'posix path',
    expandRunPlaceholders(
      r'$(CURRENT_DIRECTORY)|$(NAME_PART)',
      const RunContext(path: '/home/u/a.b.txt'),
    ),
    '/home/u|a.b',
  );

  // store round trip
  final dir = await Directory.systemTemp.createTemp('run_cmds');
  try {
    final s = RunStore('${dir.path}${Platform.pathSeparator}run.json');
    expect('missing file = empty', (await s.load()).length, 0);
    await s.save([
      const RunCommand('build', 'make all'),
      const RunCommand('open', 'explorer .', capture: false),
    ]);
    final back = await s.load();
    expect(
      'load back',
      back.map((c) => '${c.name}:${c.capture}').join(','),
      'build:true,open:false',
    );
  } finally {
    await dir.delete(recursive: true);
  }

  // Console decoding: strict UTF-8 wins; otherwise the OEM code page codec.
  {
    final big5 = Uint8List.fromList([0xA4, 0xA4, 0xA4, 0xE5]); // 中文 in Big5
    expect('OEM 950 -> Big5', decodeConsoleOutput(big5, codePage: 950), '中文');
    final u = Uint8List.fromList(utf8.encode('中文'));
    expect('valid UTF-8 skips OEM', decodeConsoleOutput(u, codePage: 950), '中文');
    expect(
      'unknown code page -> lenient UTF-8',
      decodeConsoleOutput(big5, codePage: 0).length,
      utf8.decode(big5, allowMalformed: true).length,
    );
    expect('code page name', codePageCodecName(932), 'Shift-JIS');
  }
  // Windows: `dir` writes the OEM code page — a CJK file name must decode.
  if (Platform.isWindows && codePageCodecName(windowsOemCodePage()) != null) {
    final d = await Directory.systemTemp.createTemp('run_cp');
    try {
      await File('${d.path}\\中文檔名.txt').writeAsString('x');
      final r = await runExternalCommand(
        'dir',
        capture: true,
        workingDirectory: d.path,
      );
      expect('dir output decoded as UTF-8', r.output.contains('中文檔名.txt'), true);
    } finally {
      await d.delete(recursive: true);
    }
  }

  // run + capture (a shell builtin that exists everywhere)
  final r = await runExternalCommand(
    Platform.isWindows ? 'echo hello' : 'echo hello',
    capture: true,
  );
  expect('captured output', r.output.trim(), 'hello');
  expect('exit code', r.exitCode, 0);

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
