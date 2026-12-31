// UTF-16/32 files in hex mode: insert and delete work in whole code units,
// so the bytes behind the edit keep their unit alignment (a 1-byte edit used
// to shift every following code unit and garble the rest of the file).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

// 'AB\n' as UTF-16 LE with BOM: 8 bytes, four whole code units.
const List<int> utf16LeAbc = [
  0xFF, 0xFE, // BOM
  0x41, 0x00, // A
  0x42, 0x00, // B
  0x0A, 0x00, // \n
];

void main() {
  var fileNo = 0;

  // Pumps a fresh UTF-16 LE file, opens it and switches to hex mode, then
  // returns the controller. Each test gets its own file. All real I/O is
  // *Sync or inside runAsync: plain async I/O in the fake-async zone never
  // completes.
  Future<EditorController> openHexFile(WidgetTester tester, Directory tmp) async {
    final file = File('${tmp.path}${Platform.pathSeparator}u${++fileNo}.txt');
    file.writeAsBytesSync(utf16LeAbc);
    final controller = EditorController();
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditorView(controller: controller, initialPath: file.path),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 150));
      }
    });
    expect(controller.hasDoc, true);
    expect(controller.encodingName, 'UTF-16 LE'); // detected from the BOM
    await tester.runAsync(() async {
      controller.setViewMode(ViewMode.hex);
      await Future.delayed(const Duration(milliseconds: 300));
      controller.focusEditor();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 100));
    });
    expect(controller.viewMode, ViewMode.hex);
    return controller;
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.runAsync(() async {
      await tester.sendKeyEvent(k);
      await Future.delayed(const Duration(milliseconds: 150));
      await tester.pump();
    });
  }

  Future<Uint8List> docBytes(
    WidgetTester tester,
    EditorController controller,
    Directory tmp,
  ) async {
    late Uint8List bytes;
    await tester.runAsync(() async {
      final out = File('${tmp.path}${Platform.pathSeparator}out.bin');
      await controller.stashTo(out.path);
      await Future.delayed(const Duration(milliseconds: 200));
      bytes = out.readAsBytesSync();
    });
    return bytes;
  }

  // Unmount first (closes the document's file handle), then delete the dir;
  // on Windows the handle can linger for a moment after the close.
  Future<void> closeAndClean(WidgetTester tester, Directory tmp) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      for (var i = 0; i < 10; i++) {
        try {
          tmp.deleteSync(recursive: true);
          return;
        } catch (_) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
      }
    });
  }

  testWidgets('INS-mode hex digits insert a whole code unit at an aligned offset',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('madedit2_hexalign');
    final controller = await openHexFile(tester, tmp);
    final orig = List<int>.of(utf16LeAbc);

    // Caret to byte 2 (four nibbles), then INS mode.
    for (var i = 0; i < 4; i++) {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    await key(tester, LogicalKeyboardKey.insert);

    // Typing "41" inserts 41 00 (one UTF-16 LE unit), not a single byte.
    await key(tester, LogicalKeyboardKey.digit4);
    expect(controller.documentLength, orig.length + 2);
    await key(tester, LogicalKeyboardKey.digit1);
    expect(controller.documentLength, orig.length + 2);

    var bytes = await docBytes(tester, controller, tmp);
    expect(bytes, [0xFF, 0xFE, 0x41, 0x00, 0x41, 0x00, 0x42, 0x00, 0x0A, 0x00]);

    // Undo the low-nibble overwrite and the unit insert: back to the original
    // bytes, still unit-aligned.
    await tester.runAsync(() async {
      controller.undo();
      await Future.delayed(const Duration(milliseconds: 200));
      controller.undo();
      await Future.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    });
    expect(controller.documentLength, orig.length);
    bytes = await docBytes(tester, controller, tmp);
    expect(bytes, orig);

    await closeAndClean(tester, tmp);
  });

  testWidgets('Delete removes the whole unit at the caret (even unaligned)',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('madedit2_hexalign');
    final controller = await openHexFile(tester, tmp);

    // Three nibbles right = byte 1, an odd (unaligned) offset. Delete still
    // removes the unit containing it: [0, 2).
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(controller.caretOffset, 1);
    await key(tester, LogicalKeyboardKey.delete);

    expect(controller.documentLength, utf16LeAbc.length - 2);
    final bytes = await docBytes(tester, controller, tmp);
    expect(bytes, [0x41, 0x00, 0x42, 0x00, 0x0A, 0x00]);

    await closeAndClean(tester, tmp);
  });

  testWidgets('Backspace removes the unit before the caret', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('madedit2_hexalign');
    final controller = await openHexFile(tester, tmp);

    // Caret to byte 2 (four nibbles): backspace removes the unit [0, 2),
    // the BOM unit, not a single byte.
    for (var i = 0; i < 4; i++) {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    await key(tester, LogicalKeyboardKey.backspace);

    expect(controller.documentLength, utf16LeAbc.length - 2);
    final bytes = await docBytes(tester, controller, tmp);
    expect(bytes, [0x41, 0x00, 0x42, 0x00, 0x0A, 0x00]);

    await closeAndClean(tester, tmp);
  });
}
