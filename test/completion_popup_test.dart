// The word-completion popup must sit right below the caret's visual row.
// Regression: _caretScreenPos used _rows, which is only rebuilt at build
// time; run straight after an edit (before the next frame) the stale rows
// resolved a caret at the old line end to the *next* row's start, so typing
// two characters at a line end put the popup at the start of the line two
// rows down.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('the completion popup after typing two characters at line end sits right below the caret row', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_completion');
      file = File('${tmp.path}${Platform.pathSeparator}c.txt');
      // Caret goes to the end of line 0 (offset 12, after the space); typing
      // "he" there completes to hello / helium.
      await file.writeAsString('hello world \nhelium\n');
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

    await tester.runAsync(() async {
      controller.selectRange(12, 12);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.caretOffset, 12);

    // Plain (non-composing) typing, one character per delta like a Latin
    // keyboard; the editor resets its IME baseline after each commit.
    final client =
        tester.state(find.byType(EditorView)) as DeltaTextInputClient;
    Future<void> type(String ch) => tester.runAsync(() async {
      client.updateEditingValueWithDeltas([
        TextEditingDeltaInsertion(
          oldText: '',
          textInserted: ch,
          insertionOffset: 0,
          selection: TextSelection.collapsed(offset: ch.length),
          composing: TextRange.empty,
        ),
      ]);
      await Future.delayed(const Duration(milliseconds: 250));
    });
    await type('h');
    await settle();
    await type('e');
    await settle();
    String? text;
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    expect(text, 'hello world he\nhelium\n');

    final popup = find.byKey(const ValueKey('completion-popup'));
    expect(popup, findsOneWidget, reason: 'two chars reach autoCompleteMinChars');
    final viewport = tester.getTopLeft(find.byType(TextViewport));
    final at = tester.getTopLeft(popup);
    final lineH = AppSettings.instance.lineHeight;
    // Row 0 holds the caret → the popup's top is one row below the viewport
    // top (the bug put it at two rows), and its left is out at the caret's
    // x, not at the row start (gutter width + padding only).
    expect(at.dy - viewport.dy, closeTo(lineH, 0.5));
    expect(at.dx - viewport.dx, greaterThan(80));

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
