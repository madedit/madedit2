// macOS routes the standard editing key equivalents (⌘X/⌘C/⌘V/⌘A, ⌥arrows)
// through NSTextInputContext while a text input connection is open: AppKit
// turns them into NSStandardKeyBindingResponding selectors handed to the text
// input client, so the raw key event never reaches the editor's key handler.
// This drives the same platform message the engine sends and asserts the editor
// acts on it (regression: performSelector was an empty stub, so on macOS ⌘X /
// ⌘C / ⌘V / ⌘A and every ⌥ chord silently did nothing).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

/// The engine's "the user pressed a key macOS maps to this selector" message.
/// Client id -1 is the framework's documented test escape hatch.
Future<void> sendSelector(WidgetTester tester, String selector) async {
  const codec = JSONMethodCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/textinput',
    codec.encodeMethodCall(
      MethodCall('TextInputClient.performSelectors', <dynamic>[
        -1,
        <String>[selector],
      ]),
    ),
    (_) {},
  );
}

/// Editor work runs on an async queue fed by real file I/O, so let both the
/// real and the fake clock advance until [done] (or give up).
Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 25 && !done(); i++) {
    await tester.runAsync(
      () => Future.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('the macOS cut: selector triggers cut through the keymap', (tester) async {
    final controller = EditorController();
    // cutSelection() awaits Clipboard.setData before deleting — without a mock
    // that call never completes and the delete never runs.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );

    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_sel');
      file = File('${tmp.path}${Platform.pathSeparator}a.txt');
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
      // Localizations defers the child until the .arb loads; then give the
      // document load (real I/O) time to finish.
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 600));
    });
    // Bounded pumps (the caret-blink timer schedules frames forever).
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controller.hasDoc, true);
    final length = controller.documentLength;
    expect(length, greaterThan(0));

    controller.focusEditor();
    await tester.pump(const Duration(milliseconds: 50));
    controller.selectAllText();
    await settleUntil(tester, () => controller.selection != null);
    final sel = controller.selection;
    expect(sel != null && sel.$2 - sel.$1 == length, true, reason: 'precondition: everything selected');

    // "Press ⌘X" the way macOS actually delivers it.
    await sendSelector(tester, 'cut:');
    await settleUntil(tester, () => controller.documentLength == 0);
    expect(controller.documentLength, 0, reason: 'cut: should remove the whole content');
    expect(controller.modified, true);

    // Unmount first so the document releases its file handle (Windows refuses
    // to delete a file another handle still holds), then delete.
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 300));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('an unmapped selector does not trigger a command', (tester) async {
    final controller = EditorController();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_sel2');
      file = File('${tmp.path}${Platform.pathSeparator}b.txt');
      await file.writeAsString('keep me\n');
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
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final length = controller.documentLength;
    controller.focusEditor();
    controller.selectAllText();
    await settleUntil(tester, () => controller.selection != null);

    // A selector we deliberately do not map (logged, never dispatched).
    await sendSelector(tester, 'capitalizeWord:');
    await settleUntil(tester, () => controller.modified);
    expect(controller.documentLength, length);
    expect(controller.modified, false);

    // Unmount first so the document releases its file handle (Windows refuses
    // to delete a file another handle still holds), then delete.
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 300));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
