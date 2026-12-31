// Hex mode, text column: IME-committed text (CJK included) is encoded with
// the document's codec and overwrites that many bytes — the same route a
// composed character takes in the text view. The hex column keeps typing
// nibbles through key events and has no IME connection.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('hex mode text column takes IME input: Chinese is codec-encoded and overwrites bytes', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_hexime');
      file = File('${tmp.path}${Platform.pathSeparator}h.txt');
      await file.writeAsString('hello world\n');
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

    // Hex mode, focus, Tab → text column (that is where the IME attaches).
    await tester.runAsync(() async {
      controller.setViewMode(ViewMode.hex);
      await Future.delayed(const Duration(milliseconds: 300));
      controller.focusEditor();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.viewMode, ViewMode.hex);

    // What the platform IME delivers after the user commits "中文".
    final client =
        tester.state(find.byType(EditorView)) as DeltaTextInputClient;
    await tester.runAsync(() async {
      client.updateEditingValueWithDeltas([
        const TextEditingDeltaInsertion(
          oldText: '',
          textInserted: '中文',
          insertionOffset: 0,
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        ),
      ]);
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();

    String? text;
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    // UTF-8 "中文" is 6 bytes: overwrite mode replaces "hello " with them.
    expect(text, '中文world\n');
    expect(controller.caretOffset, 6);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      await tmp.delete(recursive: true);
    });
  });
}
