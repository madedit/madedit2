// Copy / cut / paste round-trip through the system clipboard channel.
// Guards the _setClipboard funnel (every copy/cut goes through it so the
// clipboard history sees it): a regression once made it call itself.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/clipboard_history.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('copy → system clipboard and history; paste replaces the selection; cut deletes it', (tester) async {
    // Mock the platform clipboard: remember what setData wrote and hand it
    // back from getData.
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clip = (call.arguments as Map)['text'] as String?;
            return null;
          case 'Clipboard.getData':
            return clip == null ? null : {'text': clip};
          case 'Clipboard.hasStrings':
            return {'value': clip != null && clip!.isNotEmpty};
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    ClipboardHistory.instance.clear();

    final controller = EditorController();
    late Directory tmp;
    late File file;

    // All real I/O inside runAsync (fake async never completes dart:io futures).
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_clip');
      file = File('${tmp.path}${Platform.pathSeparator}clip.txt');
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
    // Every pump happens inside runAsync: a pump in the fake-async zone can
    // kick off a document read whose future never completes there, and
    // LargeFile serialises reads behind a lock — one stuck read hangs every
    // caret op after it.
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });

    await settle();
    expect(controller.hasDoc, true);

    // Copy "hello". Everything on the caret queue (selectRange included)
    // reads the document, so dispatch inside runAsync (real I/O).
    await tester.runAsync(() async {
      controller.selectRange(0, 5);
      await Future.delayed(const Duration(milliseconds: 200));
      controller.runCommand('edit.copy');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(controller.selection, (0, 5));
    expect(clip, 'hello');
    expect(ClipboardHistory.instance.items, ['hello']);

    // Paste replaces the (still selected) "hello" with the clipboard text.
    clip = 'HEY';
    await tester.runAsync(() async {
      controller.runCommand('edit.paste');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    String? text;
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    expect(text, 'HEY world\n');

    // Cut " world" → clipboard has it, buffer loses it.
    await tester.runAsync(() async {
      controller.selectRange(3, 9);
      await Future.delayed(const Duration(milliseconds: 200));
      controller.runCommand('edit.cut');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(clip, ' world');
    expect(ClipboardHistory.instance.items.first, ' world');
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    expect(text, 'HEY\n');

    // Select all keeps the caret where it was (offset 3 after the cut), the
    // selection covers the document, and copy takes all of it; typing then
    // replaces everything as with any selection.
    await tester.runAsync(() async {
      controller.runCommand('edit.selectAll');
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.caretOffset, 3);
    expect(controller.selection, (0, 4));
    await tester.runAsync(() async {
      controller.runCommand('edit.copy');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(clip, 'HEY\n');
    await tester.runAsync(() async {
      controller.insertText('Z');
      await Future.delayed(const Duration(milliseconds: 300));
      text = await controller.readDecoded(0, controller.documentLength);
    });
    await settle();
    expect(text, 'Z');
    expect(controller.selection, isNull);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
