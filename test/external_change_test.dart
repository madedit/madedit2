// External change detection: another program modifies the open file →
// checkExternalChange prompts; "ignore" adopts the stamp (no re-prompt until
// the next change); "reload" reopens from disk; "don't ask again" suppresses
// the prompt for the rest of this file's life in the pane.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('external change → prompt; ignore stops re-prompting; reload succeeds', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    // All real I/O inside runAsync (fake async never completes dart:io futures).
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_ext');
      file = File('${tmp.path}${Platform.pathSeparator}watched.txt');
      await file.writeAsString('line one\n');
      await tester.pumpWidget(
        MaterialApp(
          // Dialog strings are l10n'd: pin zh_TW (assertions are Chinese).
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
      // Localizations defers building the child until the .arb loads — pump
      // once after the load so EditorView actually mounts, then give the
      // document load (real I/O) time to finish.
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 600));
    });
    // Bounded pumps (the caret-blink timer keeps scheduling frames forever).
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controller.hasDoc, true);

    // 1) Modify externally → the check prompts.
    late Future<void> check;
    await tester.runAsync(() async {
      await file.writeAsString('line one\nline two, much longer\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('檔案已被外部修改'), findsOneWidget);

    // "Ignore" closes the dialog…
    await tester.tap(find.text('忽略'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.runAsync(() => check);
    expect(find.text('檔案已被外部修改'), findsNothing);

    // …and adopts the stamp: no re-prompt while the file stays unchanged.
    await tester.runAsync(() async {
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
      await check;
    });
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('檔案已被外部修改'), findsNothing);

    // 2) Modify again → prompt again; "reload" reopens from disk.
    await tester.runAsync(() async {
      await file.writeAsString('line one\nline two\nline three\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('檔案已被外部修改'), findsOneWidget);
    await tester.tap(find.text('重新載入'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.runAsync(() async {
      await check; // completes after _reloadFromDisk
      await Future.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('檔案已被外部修改'), findsNothing);
    expect(controller.hasDoc, true);
    expect(controller.modified, false);

    // 3) "Don't ask again": the prompt is gone for good, even though the file
    // keeps changing (the log-file case).
    await tester.runAsync(() async {
      await file.writeAsString('a\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('檔案已被外部修改'), findsOneWidget);
    await tester.tap(find.text('不再顯示'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.runAsync(() => check);
    expect(find.text('檔案已被外部修改'), findsNothing);

    await tester.runAsync(() async {
      await file.writeAsString('a\nb\nc\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
      await check;
      await file.writeAsString('a\nb\nc\nd\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
      await check;
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('檔案已被外部修改'), findsNothing);

    // Cleanup: let the reopened document finish its in-flight reads (closing
    // with one pending throws — flaky), then tear the tree down so the file
    // handle is released before deleting.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('external delete: second miss marks fileMissing, reappearing clears it', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_del');
      file = File('${tmp.path}${Platform.pathSeparator}doomed.txt');
      await file.writeAsString('line one\n');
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
    expect(controller.hasDoc, true);
    expect(controller.fileMissing, false);

    // 1) Delete. The first miss reads as a possibly-transient atomic save;
    //    only the second consecutive miss marks the tab.
    await tester.runAsync(() async {
      await file.delete();
      await controller.checkExternalChange();
    });
    expect(controller.fileMissing, false);
    await tester.runAsync(() => controller.checkExternalChange());
    await tester.pump();
    expect(controller.fileMissing, true);

    // 2) File comes back: the marker drops immediately, and the stamp
    //    mismatch opens the normal reload prompt (dismissed with Ignore).
    late Future<void> check;
    await tester.runAsync(() async {
      await file.writeAsString('new content\n');
      check = controller.checkExternalChange();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(controller.fileMissing, false);
    expect(find.text('檔案已被外部修改'), findsOneWidget);
    await tester.tap(find.text('忽略'));
    await tester.runAsync(() => check);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }

    // Same cleanup dance as above: drain in-flight reads before deleting.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
