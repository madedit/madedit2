// Hex mode: a selection can include the LAST byte. The selection is
// [anchor, caret), and in overwrite mode the caret used to be pinned to the
// last byte, so shift+End / shift+→ at the end never covered it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('hex: shift+End / shift+→ select the last byte; moving without shift clamps back to the last byte', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_hexsel');
      final file = File('${tmp.path}${Platform.pathSeparator}b.bin');
      await file.writeAsBytes([1, 2, 3, 4]);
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
      controller.setViewMode(ViewMode.hex);
      await Future.delayed(const Duration(milliseconds: 200));
      controller.focusEditor();
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await settle();
    expect(controller.viewMode, ViewMode.hex);
    expect(controller.caretOffset, 0);

    Future<void> key(LogicalKeyboardKey k, {bool shift = false}) async {
      await tester.runAsync(() async {
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(k);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await Future.delayed(const Duration(milliseconds: 150));
      });
      await settle();
    }

    // shift+End from byte 0: all four bytes.
    await key(LogicalKeyboardKey.end, shift: true);
    expect(controller.selection, (0, 4));
    expect(controller.caretOffset, 4);

    // A plain move drops the selection; the caret stays after the last byte
    // (a valid position in every mode, like a text editor's).
    await key(LogicalKeyboardKey.arrowRight);
    expect(controller.selection, isNull);
    expect(controller.caretOffset, 4);

    // shift+← (one nibble) from after the end selects the last byte.
    await key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(controller.selection, (3, 4));

    // Home, then shift+→ across the whole file. The hex column moves by
    // NIBBLE, so four bytes take eight presses; the last one lands after
    // the last byte and completes the selection.
    await key(LogicalKeyboardKey.home);
    for (var i = 0; i < 7; i++) {
      await key(LogicalKeyboardKey.arrowRight, shift: true);
    }
    expect(controller.selection, (0, 3), reason: 'on the last byte, not past it');
    await key(LogicalKeyboardKey.arrowRight, shift: true);
    expect(controller.selection, (0, 4));

    // Backwards: End (plain) parks AFTER the last byte (4); shift+Home then
    // covers everything, and shift+← nibble by nibble walks back over byte
    // 3 (low nibble, then high nibble) and on to byte 2.
    await key(LogicalKeyboardKey.end);
    expect(controller.selection, isNull);
    expect(controller.caretOffset, 4);
    await key(LogicalKeyboardKey.home, shift: true);
    expect(controller.selection, (0, 4));
    await key(LogicalKeyboardKey.end);
    await key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(controller.selection, (3, 4));
    await key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(controller.selection, (3, 4));
    await key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(controller.selection, (2, 4));

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
