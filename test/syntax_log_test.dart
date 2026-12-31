// The log line that says which syntax a file uses is built from [Highlighter.description] — check
// each backend describes itself, and that the file log actually reaches disk without waiting for
// the app to exit.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/editor/rust_highlight.dart';
import 'package:madedit2/editor/wasm_grammar.dart';
import 'package:madedit2/util/log.dart';

void main() {
  test('every backend can describe itself (for the log)', () {
    expect(const NoHighlighter().description, contains('no highlighting'));

    final simple = SimpleHighlighter.forExtension('py');
    expect(simple.description, contains('pure-Dart lexical'));
    expect(simple.description, contains('.py'));

    expect(RustHighlighter('json').description, contains('built-in tree-sitter'));
    expect(RustHighlighter('json').description, contains('json'));

    final wasm = RustHighlighter.wasm(
      WasmGrammar('python', Uint8List(0), ''),
    );
    expect(wasm.description, contains('WASM grammar'));
    expect(wasm.description, contains('python'));
  });

  test('the log auto-flushes to the file (no need to wait for app exit)', () async {
    final tmp = await Directory.systemTemp.createTemp('madedit2_log');
    try {
      await Log.instance.init(fileDir: tmp.path);
      Log.instance.i('hello from the test');
      await Future.delayed(const Duration(milliseconds: 500)); // the auto-flush debounce
      final f = Directory(tmp.path).listSync().whereType<File>().single;
      expect(await f.readAsString(), contains('hello from the test'));
    } finally {
      await Log.instance.close();
      await tmp.delete(recursive: true);
    }
  });
}
