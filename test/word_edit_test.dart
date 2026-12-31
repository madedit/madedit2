// Word delete, select-line and open-line, driven through the command registry
// (the same path the keybindings take). These live in editor_view rather than
// a pure-Dart helper, so a widget test is the only place they can be checked.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('delete a word / select the whole line / insert a new line', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    // Real I/O only inside runAsync — the fake async zone never completes it.
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_wordedit');
      file = File('${tmp.path}${Platform.pathSeparator}w.txt');
      await file.writeAsString('alpha beta gamma\n    indented line\n');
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
    await settle();
    expect(controller.hasDoc, true);

    Future<void> run(void Function() act) async {
      await tester.runAsync(() async {
        act();
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await settle();
    }

    Future<String> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t!;
    }

    // ── ctrl+l: the whole line, newline included; again takes one more.
    await run(() => controller.selectRange(3, 3));
    await run(() => controller.runCommand('edit.selectLine'));
    expect(controller.selection, (0, 17));
    await run(() => controller.runCommand('edit.selectLine'));
    expect(controller.selection, (0, 35));

    // ── ctrl+backspace from the end of "gamma" eats exactly that word.
    await run(() => controller.selectRange(16, 16));
    await run(() => controller.runCommand('edit.deleteWordLeft'));
    expect(await text(), 'alpha beta \n    indented line\n');
    expect(controller.caretOffset, 11);

    // ── ctrl+delete from the start of the line eats "alpha".
    await run(() => controller.selectRange(0, 0));
    await run(() => controller.runCommand('edit.deleteWordRight'));
    expect(await text(), ' beta \n    indented line\n');

    // ── ctrl+enter opens a line below, keeping the indentation, and the
    //    caret lands on it (after the indent, not past the terminator).
    await run(() => controller.selectRange(12, 12));
    await run(() => controller.runCommand('edit.insertLineBelow'));
    expect(await text(), ' beta \n    indented line\n    \n');
    expect(controller.caretOffset, 29);

    // ── ctrl+shift+enter opens one above the caret's line.
    await run(() => controller.runCommand('edit.insertLineAbove'));
    expect(await text(), ' beta \n    indented line\n    \n    \n');
    expect(controller.caretOffset, 29);

    // ── one undo step per command.
    await run(() => controller.runCommand('edit.undo'));
    expect(await text(), ' beta \n    indented line\n    \n');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
