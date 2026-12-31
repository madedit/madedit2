// Untitled-tab stash restore (settings/untitled/pane-<id>.txt).
//
// A stashed buffer comes back as an untitled pane whose content counts as
// unsaved work: the ● must survive "type one character, undo", otherwise
// closing the tab would discard the restored text without asking.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

class _Ed {
  _Ed(this.tester, this.controller, this.tmp);
  final WidgetTester tester;
  final EditorController controller;
  final Directory tmp;
  late final DeltaTextInputClient client =
      tester.state(find.byType(EditorView)) as DeltaTextInputClient;

  Future<void> settle() => tester.runAsync(() async {
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 60));
    }
  });

  Future<String> text() async {
    String? t;
    await tester.runAsync(() async {
      t = await controller.readDecoded(0, controller.documentLength);
    });
    return t!;
  }

  Future<void> type(String s) async {
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      await tester.runAsync(() async {
        client.updateEditingValueWithDeltas([
          TextEditingDeltaInsertion(
            oldText: '',
            textInserted: ch,
            insertionOffset: 0,
            selection: TextSelection.collapsed(offset: ch.length),
            composing: TextRange.empty,
          ),
        ]);
        await Future.delayed(const Duration(milliseconds: 40));
      });
    }
    await settle();
  }

  Future<void> undo() async {
    await tester.runAsync(() async {
      controller.runCommand('edit.undo');
      await Future.delayed(const Duration(milliseconds: 80));
    });
    await settle();
  }

  Future<void> close() => tester.runAsync(() async {
    await tester.pumpWidget(const SizedBox());
    await Future.delayed(const Duration(milliseconds: 200));
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });
}

Future<_Ed> _openStash(WidgetTester tester, String stashed) async {
  final controller = EditorController();
  late Directory tmp;
  late String stashPath;
  await tester.runAsync(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_stash');
    final f = File('${tmp.path}${Platform.pathSeparator}pane-3.txt');
    await f.writeAsString(stashed);
    stashPath = f.path;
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
          body: EditorView(controller: controller, initialUntitledStash: stashPath),
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 500));
    controller.focusEditor();
    await Future.delayed(const Duration(milliseconds: 100));
  });
  final ed = _Ed(tester, controller, tmp);
  await ed.settle();
  expect(controller.hasDoc, true);
  return ed;
}

void main() {
  testWidgets('a stashed untitled buffer comes back as an unsaved untitled pane', (tester) async {
    final ed = await _openStash(tester, 'hello world\n');
    expect(ed.controller.path, isNull, reason: 'still untitled');
    expect(await ed.text(), 'hello world\n');
    expect(ed.controller.modified, true, reason: 'unsaved work shows the dot');
    await ed.close();
  });

  testWidgets('the dot survives typing one character and undoing it', (tester) async {
    final ed = await _openStash(tester, 'keep me\n');
    await ed.type('X');
    expect(await ed.text(), 'Xkeep me\n');
    expect(ed.controller.modified, true);
    await ed.undo();
    expect(await ed.text(), 'keep me\n');
    // The point of the undo step: the restored text is not a saved state, so
    // closing this tab must still ask.
    expect(ed.controller.modified, true, reason: 'restored text is still unsaved');
    await ed.close();
  });

  testWidgets('an empty stash is a plain blank tab without the dot', (tester) async {
    final ed = await _openStash(tester, '');
    expect(ed.controller.path, isNull);
    expect(ed.controller.documentLength, 0);
    expect(ed.controller.modified, false);
    await ed.close();
  });
}
