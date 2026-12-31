// Deterministic undo/redo scenarios around short typing, Enter (auto-indent),
// Backspace and Delete — the exact text after every step, through the same
// entry points the user hits (IME character deltas, key events, commands).
//
// Rules under test (see UndoStack / _mergeReverse):
//   - consecutive typed characters coalesce into ONE undo step, and an Enter
//     (with its auto-indent) typed in the same run coalesces with them;
//   - consecutive Backspaces coalesce; consecutive Deletes coalesce; a
//     Backspace run and a typing run never merge with each other;
//   - a caret move, an undo/redo, or a save breaks coalescing;
//   - typing after an undo drops the redo history;
//   - the history survives a save (UndoStack.rebase): undo goes back past it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

class _Ed {
  _Ed(this.tester, this.controller, this.tmp);
  final WidgetTester tester;
  final EditorController controller;
  final Directory tmp;
  late final DeltaTextInputClient client =
      tester.state(find.byType(EditorView)) as DeltaTextInputClient;

  Future<void> settle() => tester.runAsync(() async {
    for (var i = 0; i < 2; i++) {
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 50));
    }
  });

  Future<String> text() async {
    String? t;
    await tester.runAsync(() async {
      t = await controller.readDecoded(0, controller.documentLength);
    });
    return t!;
  }

  /// One typed character (or '\n' for Enter) as the IME delivers it.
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

  Future<void> key(LogicalKeyboardKey k, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(() async {
        await tester.sendKeyEvent(k);
        await Future.delayed(const Duration(milliseconds: 40));
      });
    }
    await settle();
  }

  Future<void> cmd(String c, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(() async {
        controller.runCommand(c);
        await Future.delayed(const Duration(milliseconds: 60));
      });
    }
    await settle();
  }

  Future<void> undo([int n = 1]) => cmd('edit.undo', n);
  Future<void> redo([int n = 1]) => cmd('edit.redo', n);

  Future<void> at(int off) async {
    await tester.runAsync(() async {
      controller.selectRange(off, off);
      await Future.delayed(const Duration(milliseconds: 60));
    });
    await settle();
  }

  Future<void> save() async {
    await tester.runAsync(() async {
      await controller.save();
      await Future.delayed(const Duration(milliseconds: 300));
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

Future<_Ed> _open(WidgetTester tester, String content) async {
  final controller = EditorController();
  late Directory tmp;
  await tester.runAsync(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_urt');
    final file = File('${tmp.path}${Platform.pathSeparator}t.txt');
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
  setUp(() {
    AppSettings.instance.autoIndent = true;
    AppSettings.instance.autoCloseBrackets = false; // plain characters here
  });

  testWidgets('typing and Backspace after a jump (selectRange(off, off)) do not eat characters', (tester) async {
    // Outline / bookmark / search-result jumps call selectRange(offset,
    // offset). That used to leave a selection anchor equal to the caret: the
    // first typed character became a one-character selection that the next
    // character replaced, and a Backspace after one deletion turned into
    // "delete selection" of the wrong text.
    final ed = await _open(tester, 'ab cd\n');
    await ed.at(2); // the jump
    expect(ed.controller.selection, isNull);
    await ed.type('xy');
    expect(await ed.text(), 'abxy cd\n', reason: 'both characters kept');
    await ed.key(LogicalKeyboardKey.backspace, 2);
    expect(await ed.text(), 'ab cd\n');
    await ed.at(5); // jump again, then backspace twice
    await ed.key(LogicalKeyboardKey.backspace, 2);
    expect(await ed.text(), 'ab \n', reason: 'c and d, not the newline');
    await ed.undo();
    expect(await ed.text(), 'ab cd\n');
    await ed.close();
  });

  testWidgets('consecutive typing coalesces into one step; one undo removes it all, one redo restores it all', (tester) async {
    final ed = await _open(tester, 'x\n');
    await ed.at(1);
    await ed.type('abc');
    expect(await ed.text(), 'xabc\n');
    await ed.undo();
    expect(await ed.text(), 'x\n');
    await ed.redo();
    expect(await ed.text(), 'xabc\n');
    expect(ed.controller.caretOffset, 4);
    await ed.close();
  });

  testWidgets('Enter auto-indents and coalesces with the same typing run', (tester) async {
    final ed = await _open(tester, '  ab\n');
    await ed.at(4);
    await ed.type('\n');
    expect(await ed.text(), '  ab\n  \n', reason: 'indent carried down');
    await ed.type('z');
    expect(await ed.text(), '  ab\n  z\n');
    await ed.undo();
    expect(await ed.text(), '  ab\n', reason: 'Enter + z were one run');
    await ed.redo();
    expect(await ed.text(), '  ab\n  z\n');
    await ed.close();
  });

  testWidgets('Enter mid-line: indent follows the whitespace before the caret, the rest moves to the next line', (tester) async {
    final ed = await _open(tester, '  ab\n');
    await ed.at(3); // between a and b
    await ed.type('\nq');
    expect(await ed.text(), '  a\n  qb\n');
    await ed.undo();
    expect(await ed.text(), '  ab\n');
    await ed.redo();
    expect(await ed.text(), '  a\n  qb\n');
    expect(ed.controller.caretOffset, 7);
    await ed.close();
  });

  testWidgets('repeated Backspace coalesces; deleting after a redo is a new step', (tester) async {
    final ed = await _open(tester, 'hello\n');
    await ed.at(5);
    expect(ed.controller.caretOffset, 5);
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'hell\n', reason: 'one press = one character');
    expect(ed.controller.caretOffset, 4);
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'hel\n');
    expect(ed.controller.caretOffset, 3);
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'he\n');
    await ed.undo();
    expect(await ed.text(), 'hello\n', reason: 'three backspaces = one step');
    await ed.redo();
    expect(await ed.text(), 'he\n');
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'h\n');
    await ed.undo();
    expect(await ed.text(), 'he\n', reason: 'a redo breaks coalescing');
    await ed.undo();
    expect(await ed.text(), 'hello\n');
    await ed.close();
  });

  testWidgets('repeated Delete coalesces; crossing the line end joins the next line', (tester) async {
    final ed = await _open(tester, 'ab\ncd\n');
    await ed.at(1);
    await ed.key(LogicalKeyboardKey.delete, 2); // 'b' then the newline
    expect(await ed.text(), 'acd\n');
    await ed.undo();
    expect(await ed.text(), 'ab\ncd\n');
    await ed.redo();
    expect(await ed.text(), 'acd\n');
    await ed.close();
  });

  testWidgets('Backspace at line start joins two lines; undo splits them again', (tester) async {
    final ed = await _open(tester, 'ab\ncd\n');
    await ed.at(3); // start of "cd"
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'abcd\n');
    await ed.undo();
    expect(await ed.text(), 'ab\ncd\n');
    expect(ed.controller.caretOffset, 3);
    await ed.close();
  });

  testWidgets('type, Backspace, type are three steps (deletion and typing do not coalesce)', (tester) async {
    final ed = await _open(tester, 'ab\n');
    await ed.at(2);
    await ed.type('c');
    await ed.key(LogicalKeyboardKey.backspace);
    await ed.type('d');
    expect(await ed.text(), 'abd\n');
    await ed.undo();
    expect(await ed.text(), 'ab\n');
    await ed.undo();
    expect(await ed.text(), 'abc\n');
    await ed.undo();
    expect(await ed.text(), 'ab\n');
    await ed.redo(3);
    expect(await ed.text(), 'abd\n');
    await ed.close();
  });

  testWidgets('a caret move breaks coalescing: two typing runs are two steps', (tester) async {
    final ed = await _open(tester, 'xy\n');
    await ed.at(0);
    await ed.type('a');
    await ed.at(3); // end of "axy"
    await ed.type('b');
    expect(await ed.text(), 'axyb\n');
    await ed.undo();
    expect(await ed.text(), 'axy\n', reason: 'only the second run undone');
    await ed.undo();
    expect(await ed.text(), 'xy\n');
    await ed.close();
  });

  testWidgets('typing after undo clears redo', (tester) async {
    final ed = await _open(tester, 'x\n');
    await ed.at(1);
    await ed.type('ab');
    await ed.undo();
    expect(await ed.text(), 'x\n');
    await ed.type('c');
    expect(await ed.text(), 'xc\n');
    await ed.redo();
    expect(await ed.text(), 'xc\n', reason: 'nothing left to redo');
    await ed.undo();
    expect(await ed.text(), 'x\n');
    await ed.close();
  });

  testWidgets('CJK character-by-character typing and Backspace (multi-byte)', (tester) async {
    final ed = await _open(tester, 'x\n');
    await ed.at(1);
    await ed.type('中文');
    expect(await ed.text(), 'x中文\n');
    await ed.key(LogicalKeyboardKey.backspace);
    expect(await ed.text(), 'x中\n', reason: 'one character, not one byte');
    await ed.undo();
    expect(await ed.text(), 'x中文\n');
    await ed.undo();
    expect(await ed.text(), 'x\n');
    await ed.redo(2);
    expect(await ed.text(), 'x中\n');
    await ed.close();
  });

  testWidgets('shift+enter (edit.newlinePlain) does not indent; one undo step', (tester) async {
    final ed = await _open(tester, '  ab\n');
    await ed.at(4);
    await ed.cmd('edit.newlinePlain');
    expect(await ed.text(), '  ab\n\n');
    await ed.type('z'); // caret sits on the new (empty, unindented) line
    expect(await ed.text(), '  ab\nz\n');
    await ed.undo(2);
    expect(await ed.text(), '  ab\n');
    await ed.close();
  });

  testWidgets('saving does not cut the history: edits before and after the save undo back to the original', (tester) async {
    final ed = await _open(tester, 'first\nsecond\n');
    await ed.at(5);
    await ed.type('!');
    await ed.save();
    expect(await ed.text(), 'first!\nsecond\n');
    expect(ed.controller.modified, isFalse);
    await ed.at(0);
    await ed.type('>');
    expect(await ed.text(), '>first!\nsecond\n');
    await ed.undo();
    expect(await ed.text(), 'first!\nsecond\n');
    await ed.undo();
    expect(await ed.text(), 'first\nsecond\n', reason: 'past the save point');
    expect(ed.controller.modified, isTrue, reason: 'differs from the saved file');
    await ed.redo();
    expect(await ed.text(), 'first!\nsecond\n');
    expect(ed.controller.modified, isFalse, reason: 'back at the save point');
    await ed.close();
  });

  testWidgets('type at end of line 1 → Enter → type → Backspace all the way → full undo/redo', (tester) async {
    // The shape of the report: typing at the end of line 1, Enter, more
    // typing, backspacing it all away, then undo/redo — line 1 must come
    // back byte for byte.
    const original = 'first line\nsecond\n';
    final ed = await _open(tester, original);
    await ed.at(10);
    await ed.type(' one');
    await ed.type('\n');
    await ed.type('two');
    expect(await ed.text(), 'first line one\ntwo\nsecond\n');
    await ed.key(LogicalKeyboardKey.backspace, 8); // "two", "\n", " one"
    expect(await ed.text(), original);
    await ed.undo(); // brings the typing back (backspaces were one step)
    expect(await ed.text(), 'first line one\ntwo\nsecond\n');
    await ed.undo(); // the typing run
    expect(await ed.text(), original);
    await ed.redo(2);
    expect(await ed.text(), original);
    await ed.undo(2);
    expect(await ed.text(), original);
    await ed.close();
  });
}
