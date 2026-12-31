// Command-line open: files passed to MyApp/LargeFileEditorPage via
// initialPaths become tabs on startup; missing files are skipped.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/large_file_view.dart';
import 'package:madedit2/main.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('command-line files open as tabs at startup', (tester) async {
    // ALL real I/O must live inside runAsync — even creating the temp file:
    // the fake-async test zone never completes dart:io futures (the test
    // would hang at createTemp until the 10-minute timeout).
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_cli');
      final file = File('${tmp.path}${Platform.pathSeparator}hello.txt');
      await file.writeAsString('hello from the command line\n');
      await tester.pumpWidget(MyApp(initialPaths: [file.path]));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    // Not pumpAndSettle: the focused editor's caret-blink timer keeps
    // scheduling frames forever, so settle would time out. Bounded pumps.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(LargeFileEditorPage), findsOneWidget);
    // Shows up as the tab name and in the AppBar title.
    expect(find.textContaining('hello.txt'), findsWidgets);

    // Cleanup: tear the tree down first so the document releases its file
    // handle (Windows can't delete an open file), then best-effort delete.
    // The catch must live INSIDE the runAsync closure — an error escaping the
    // zone is reported by the test framework even when awaited in a try.
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 100));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('a nonexistent command-line file is skipped (the untitled tab remains)', (tester) async {
    // The untitled tab name is l10n'd; pin zh_TW for the Chinese assertion.
    AppSettings.instance.locale = 'zh_TW';
    try {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          const MyApp(initialPaths: [r'C:\no\such\file.txt']),
        );
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      expect(find.byType(LargeFileEditorPage), findsOneWidget);
      expect(find.textContaining('未命名'), findsWidgets);
    } finally {
      AppSettings.instance.locale = '';
    }
  });
}
