// Delete-line / move-line in a file with MIXED line endings: the line's own
// terminator must be used, not the style detected from the file head
// (_newline). With a CRLF head and a lone-LF line, deleteLine used to eat
// the next line's first byte and moveLine swapped with a phantom line.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

Future<(EditorController, Directory)> _open(
  WidgetTester tester,
  String content,
) async {
  final controller = EditorController();
  late Directory tmp;
  await tester.runAsync(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_mixed_nl');
    final file = File('${tmp.path}${Platform.pathSeparator}m.txt');
    await file.writeAsString(content);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh', 'TW'),
        home: Scaffold(
          body: EditorView(controller: controller, initialPath: file.path),
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 600));
  });
  await _settle(tester);
  expect(controller.hasDoc, true);
  return (controller, tmp);
}

Future<void> _settle(WidgetTester tester) => tester.runAsync(() async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 100));
  }
});

Future<void> _at(WidgetTester tester, EditorController c, int off) async {
  await tester.runAsync(() async {
    c.selectRange(off, off);
    await Future.delayed(const Duration(milliseconds: 200));
  });
  await _settle(tester);
}

Future<void> _run(WidgetTester tester, EditorController c, String cmd) async {
  await tester.runAsync(() async {
    c.runCommand(cmd);
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await _settle(tester);
}

Future<String> _text(WidgetTester tester, EditorController c) async {
  String? t;
  await tester.runAsync(() async {
    t = await c.readDecoded(0, c.documentLength);
  });
  return t!;
}

Future<void> _teardown(WidgetTester tester, Directory tmp) =>
    tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

void main() {
  testWidgets('a bare LF line in a CRLF file: delete line eats only its own terminator', (tester) async {
    // "a\r\n" "b\n" "c\r\n" "d" — head says CRLF, line 1 ends with LF.
    final (c, tmp) = await _open(tester, 'a\r\nb\nc\r\nd');
    await _at(tester, c, 3); // on "b"
    await _run(tester, c, 'edit.deleteLine');
    expect(await _text(tester, c), 'a\r\nc\r\nd');
    await _teardown(tester, tmp);
  });

  testWidgets('deleting the last line absorbs the previous line\'s actual terminator (LF head, CRLF previous line)', (tester) async {
    final (c, tmp) = await _open(tester, 'x\ny\r\nz');
    await _at(tester, c, 5); // on "z"
    await _run(tester, c, 'edit.deleteLine');
    expect(await _text(tester, c), 'x\ny');
    await _teardown(tester, tmp);
  });

  testWidgets('move line: line contents swap, each terminator stays in place', (tester) async {
    final (c, tmp) = await _open(tester, 'a\r\nb\nc\r\nd');
    await _at(tester, c, 3); // on "b"
    await _run(tester, c, 'edit.moveLineDown');
    expect(await _text(tester, c), 'a\r\nc\nb\r\nd');
    // Caret followed the line: now on "b", which starts at 5
    // ('a' 0, CR 1, LF 2, 'c' 3, LF 4, 'b' 5).
    expect(c.caretOffset, 5);
    await _run(tester, c, 'edit.moveLineUp');
    expect(await _text(tester, c), 'a\r\nb\nc\r\nd');
    expect(c.caretOffset, 3);
    await _teardown(tester, tmp);
  });
}
