// shift+enter (edit.newlinePlain) inserts a bare newline: unlike a typed
// Enter it does not carry the current line's indentation down.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('Enter indents, shift+enter (edit.newlinePlain) does not', (tester) async {
    AppSettings.instance.autoIndent = true;
    final controller = EditorController();
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_newline');
      file = File('${tmp.path}${Platform.pathSeparator}n.txt');
      await file.writeAsString('  ab\n');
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
    Future<String> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t!;
    }

    await settle();
    expect(controller.hasDoc, true);

    // Caret at the end of "  ab" (offset 4).
    await tester.runAsync(() async {
      controller.selectRange(4, 4);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();

    // A typed Enter (the IME's "\n") carries the two leading spaces down.
    await tester.runAsync(() async {
      controller.insertText('\n');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(await text(), '  ab\n  \n');
    expect(controller.caretOffset, 7);

    await tester.runAsync(() async {
      controller.runCommand('edit.undo');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(await text(), '  ab\n');

    // shift+enter: just the newline.
    await tester.runAsync(() async {
      controller.runCommand('edit.newlinePlain');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(await text(), '  ab\n\n');
    expect(controller.caretOffset, 5);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
