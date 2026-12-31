// Smart Home (indentation edge ↔ column 0) and shift+alt+i (cursor at each
// selected line's end) through the command registry.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('smart Home three-way cycle; shift+alt+i puts a caret at each line end', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_home');
      file = File('${tmp.path}${Platform.pathSeparator}h.txt');
      await file.writeAsString('  ab\ncd\nef\n'); // lines start at 0, 5, 8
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
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    Future<void> run(String cmd) async {
      await tester.runAsync(() async {
        controller.runCommand(cmd);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
    }

    await settle();
    expect(controller.hasDoc, true);

    // Caret at the end of "  ab" (offset 4): Home → 2 (first non-blank),
    // Home → 0, Home → 2 again.
    await tester.runAsync(() async {
      controller.selectRange(4, 4);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.caretOffset, 4);
    await run('caret.lineStart');
    expect(controller.caretOffset, 2);
    await run('caret.lineStart');
    expect(controller.caretOffset, 0);
    await run('caret.lineStart');
    expect(controller.caretOffset, 2);

    // A blank-indentation line ("cd" at 5): Home is plain column 0.
    await tester.runAsync(() async {
      controller.selectRange(7, 7);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await run('caret.lineStart');
    expect(controller.caretOffset, 5);

    // Select from line 0 into line 1 (0..6): cursors at both line ends, the
    // primary on the last touched line ("cd" ends at 7); a selection ending
    // exactly at line 2's start does not touch line 2.
    await tester.runAsync(() async {
      controller.selectRange(0, 6);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await run('cursor.lineEnds');
    expect(controller.caretOffset, 7);
    expect(controller.selection, isNull);
    // Typing goes to every cursor: "  ab!" and "cd!".
    await tester.runAsync(() async {
      controller.insertText('!');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    String? text;
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    expect(text, '  ab!\ncd!\nef\n');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
