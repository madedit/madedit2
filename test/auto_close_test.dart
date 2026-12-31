// Auto-close brackets/quotes through the typed-text funnel: a pair is
// inserted with the caret between, typing the closer steps over it, a
// selection gets wrapped, and an apostrophe inside a word is left alone.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('auto-close brackets: pair inserted, closing half skipped, selection wrapped, apostrophe not paired', (tester) async {
    AppSettings.instance.autoCloseBrackets = true;
    final controller = EditorController();
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_ac');
      file = File('${tmp.path}${Platform.pathSeparator}a.txt');
      await file.writeAsString('word\n');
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
    Future<void> type(String s) async {
      await tester.runAsync(() async {
        controller.insertText(s);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
    }

    Future<String?> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t;
    }

    await settle();
    expect(controller.hasDoc, true);

    // Caret at the end of "word" (4): "(" → "word()" with the caret between.
    await tester.runAsync(() async {
      controller.selectRange(4, 4);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await type('(');
    expect(await text(), 'word()\n');
    expect(controller.caretOffset, 5);
    // Typing inside, then ")" steps over the auto-inserted closer.
    await type('x');
    await type(')');
    expect(await text(), 'word(x)\n');
    expect(controller.caretOffset, 7);

    // A selection gets wrapped and stays selected inside the pair.
    await tester.runAsync(() async {
      controller.selectRange(0, 4);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await type('"');
    expect(await text(), '"word"(x)\n');
    expect(controller.selection, (1, 5));

    // An apostrophe right after a word character is not paired.
    await tester.runAsync(() async {
      controller.selectRange(5, 5); // after "word", before the closing quote
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await type("'");
    expect(await text(), '"word\'"(x)\n');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
