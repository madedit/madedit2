// The save path: typing during a save must not be lost, "save as" over the
// file being edited must not truncate it, and a failed replace must leave
// the document saveable (handle reopened).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/util/mac_files.dart';

Future<(EditorController, Directory, File)> _open(
  WidgetTester tester,
  String content,
) async {
  final controller = EditorController();
  late Directory tmp;
  late File file;
  await tester.runAsync(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_save');
    file = File('${tmp.path}${Platform.pathSeparator}s.txt');
    await file.writeAsString(content);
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
  await _settle(tester);
  expect(controller.hasDoc, true);
  return (controller, tmp, file);
}

Future<void> _settle(WidgetTester tester) => tester.runAsync(() async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 100));
  }
});

Future<void> _teardown(WidgetTester tester, Directory tmp) async {
  MacFiles.saveFileHook = null;
  await tester.runAsync(() async {
    await tester.pumpWidget(const SizedBox());
    await Future.delayed(const Duration(milliseconds: 200));
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });
}

Future<String> _text(WidgetTester tester, EditorController c) async {
  String? t;
  await tester.runAsync(() async {
    t = await c.readDecoded(0, c.documentLength);
  });
  return t!;
}

void main() {
  testWidgets('text typed during a save is queued after the reopen and not lost', (tester) async {
    final (c, tmp, file) = await _open(tester, 'abc\n');
    await tester.runAsync(() async {
      c.selectRange(3, 3);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await _settle(tester);

    // Save and, before it completes, type: the insert is a queued op and
    // must run against the reopened document (it used to land in the tree
    // being streamed out and vanish on the reopen).
    await tester.runAsync(() async {
      final saving = c.save();
      c.insertText('X');
      await saving;
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await _settle(tester);
    expect(await _text(tester, c), 'abcX\n');
    expect(c.modified, isTrue, reason: 'the X came after the save');
    await tester.runAsync(() async {
      expect(await file.readAsString(), 'abc\n');
      await c.save();
      await Future.delayed(const Duration(milliseconds: 300));
      expect(await file.readAsString(), 'abcX\n');
    });
    await _settle(tester);
    expect(c.modified, isFalse);
    await _teardown(tester, tmp);
  });

  testWidgets('save-as to the same path = a normal save; the original content is not truncated', (tester) async {
    final (c, tmp, file) = await _open(tester, 'hello\n');
    // An edit in the add buffer plus the untouched original piece: the old
    // direct openWrite truncated the original and only "Z" survived.
    await tester.runAsync(() async {
      c.selectRange(0, 0);
      await Future.delayed(const Duration(milliseconds: 200));
      c.insertText('Z');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await _settle(tester);
    MacFiles.saveFileHook = ({dialogTitle, fileName}) async =>
        PickedFile(file.path);
    await tester.runAsync(() async {
      await c.saveAs();
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await _settle(tester);
    await tester.runAsync(() async {
      expect(await file.readAsString(), 'Zhello\n');
    });
    expect(c.modified, isFalse);
    expect(await _text(tester, c), 'Zhello\n');
    await _teardown(tester, tmp);
  });

  testWidgets('save-as to a new path: written out and rebound to the new file', (tester) async {
    final (c, tmp, file) = await _open(tester, 'one\n');
    final other = File('${tmp.path}${Platform.pathSeparator}other.txt');
    MacFiles.saveFileHook = ({dialogTitle, fileName}) async =>
        PickedFile(other.path);
    await tester.runAsync(() async {
      await c.saveAs();
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await _settle(tester);
    await tester.runAsync(() async {
      expect(await other.readAsString(), 'one\n');
      expect(await file.readAsString(), 'one\n');
    });
    expect(c.path, other.path);
    await _teardown(tester, tmp);
  });

  testWidgets('after a failed replace the document is still readable and savable (handle reopened)', (tester) async {
    if (!Platform.isWindows) {
      // Only Windows refuses to rename a file another handle holds open,
      // which is how the replace is made to fail here.
      return;
    }
    final (c, tmp, file) = await _open(tester, 'keep\n');
    await tester.runAsync(() async {
      c.selectRange(4, 4);
      await Future.delayed(const Duration(milliseconds: 200));
      c.insertText('!');
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await _settle(tester);

    late RandomAccessFile lock;
    await tester.runAsync(() async {
      lock = await file.open(); // "another program" holding the file
      await c.save(); // the atomic replace fails on the rename
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await _settle(tester);
    expect(c.modified, isTrue, reason: 'nothing was saved');
    await tester.runAsync(() async {
      expect(await file.readAsString(), 'keep\n');
      await lock.close();
    });
    // The document must still be readable (original piece) and saveable.
    expect(await _text(tester, c), 'keep!\n');
    await tester.runAsync(() async {
      await c.save();
      await Future.delayed(const Duration(milliseconds: 500));
      expect(await file.readAsString(), 'keep!\n');
    });
    await _settle(tester);
    expect(c.modified, isFalse);
    await _teardown(tester, tmp);
  });
}
