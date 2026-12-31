// Randomized editor-level undo/redo consistency: drives EditorView through
// the same entry points the user does — IME character deltas (coalescing
// typing, auto-indent on Enter), pasted text, Backspace / Delete keys,
// caret moves, line commands, undo / redo — then checks that undoing
// everything restores the ORIGINAL file and redoing everything restores the
// text before the undo. Complements tool/undo_fuzz_test.dart (Document +
// UndoStack only). A failure prints the seed and the operation log.

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

const _chars = ['a', 'b', 'q', ' ', '中', '文', '😀', '(', '"', '\n'];
const _original = 'first line here\nsecond 中文 line\n  indented\ntail';

void main() {
  testWidgets('after a random typing / delete / command / undo / redo sequence, undo-all returns the original and redo-all the prior state', (tester) async {
    AppSettings.instance.autoIndent = true;
    AppSettings.instance.autoCloseBrackets = true;
    final controller = EditorController();
    late Directory tmp;
    late File file;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_fuzz');
      file = File('${tmp.path}${Platform.pathSeparator}f.txt');
      await file.writeAsString(_original);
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
    Future<void> settle([int ms = 60]) => tester.runAsync(() async {
      for (var i = 0; i < 2; i++) {
        await tester.pump();
        await Future.delayed(Duration(milliseconds: ms));
      }
    });
    await settle();
    expect(controller.hasDoc, true);
    await tester.runAsync(() async {
      controller.focusEditor();
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await settle();

    final client = tester.state(find.byType(EditorView)) as DeltaTextInputClient;
    Future<String> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t!;
    }

    Future<void> ime(String ch) => tester.runAsync(() async {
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
    // GTK/ibus (libchewing) commit: the character, then two NonTextUpdate
    // deltas whose oldText still carries it (the platform has not processed
    // our baseline reset yet) — the sequence that once inserted a character
    // three times. [chained]: the NEXT commit's oldText still holds the
    // previous character and its insertionOffset is past it.
    var lastLinuxChar = '';
    Future<void> imeLinux(String ch, {bool chained = false}) =>
        tester.runAsync(() async {
          final old = chained ? lastLinuxChar : '';
          client.updateEditingValueWithDeltas([
            TextEditingDeltaInsertion(
              oldText: old,
              textInserted: ch,
              insertionOffset: old.length,
              selection: TextSelection.collapsed(offset: old.length + ch.length),
              composing: TextRange.empty,
            ),
          ]);
          await Future.delayed(const Duration(milliseconds: 30));
          for (var i = 0; i < 2; i++) {
            client.updateEditingValueWithDeltas([
              TextEditingDeltaNonTextUpdate(
                oldText: old + ch,
                selection: TextSelection.collapsed(offset: old.length + ch.length),
                composing: TextRange.empty,
              ),
            ]);
            await Future.delayed(const Duration(milliseconds: 20));
          }
          lastLinuxChar = ch;
        });
    Future<void> key(LogicalKeyboardKey k) => tester.runAsync(() async {
      await tester.sendKeyEvent(k);
      await Future.delayed(const Duration(milliseconds: 40));
    });
    Future<void> cmd(String c) => tester.runAsync(() async {
      controller.runCommand(c);
      await Future.delayed(const Duration(milliseconds: 60));
    });

    const seeds = 6, ops = 45;
    for (var seed = 1; seed <= seeds; seed++) {
      final rnd = Random(seed);
      final log = <String>[];
      // Every round starts from the original text (undo-all of the previous
      // round proved it; the history is then dropped by a fresh reload).
      await tester.runAsync(() async {
        controller.selectRange(0, 0);
        await Future.delayed(const Duration(milliseconds: 60));
      });
      for (var op = 0; op < ops; op++) {
        final r = rnd.nextInt(100);
        final len = controller.documentLength;
        if (r < 25) {
          final ch = _chars[rnd.nextInt(_chars.length)];
          log.add('ime ${ch == '\n' ? r'\n' : ch}');
          await ime(ch);
        } else if (r < 35) {
          const cjk = ['烏', '龜', '咪', '好'];
          final ch = cjk[rnd.nextInt(cjk.length)];
          final chained = lastLinuxChar.isNotEmpty && rnd.nextBool();
          log.add('imeLinux $ch${chained ? ' (chained)' : ''}');
          await imeLinux(ch, chained: chained);
        } else if (r < 45) {
          final s = List.generate(1 + rnd.nextInt(5), (_) => _chars[rnd.nextInt(_chars.length)]).join();
          log.add('paste');
          await tester.runAsync(() async {
            controller.insertText(s);
            await Future.delayed(const Duration(milliseconds: 60));
          });
        } else if (r < 60) {
          log.add('backspace');
          await key(LogicalKeyboardKey.backspace);
        } else if (r < 68) {
          log.add('delete');
          await key(LogicalKeyboardKey.delete);
        } else if (r < 78) {
          final at = rnd.nextInt(len + 1);
          log.add('caret $at');
          await tester.runAsync(() async {
            controller.selectRange(at, at);
            await Future.delayed(const Duration(milliseconds: 40));
          });
        } else if (r < 86) {
          // Multi-cursor commands make the typing that follows a grouped
          // (one-step) undo; select-all makes it replace the selection.
          const cmds = [
            'edit.deleteLine',
            'edit.duplicateLine',
            'edit.moveLineDown',
            'edit.moveLineUp',
            'edit.newlinePlain',
            'edit.toggleComment',
            'cursor.lineEnds',
            'cursor.addNextOccurrence',
            'edit.selectAll',
          ];
          final c = cmds[rnd.nextInt(cmds.length)];
          log.add(c);
          await cmd(c);
        } else if (r < 89) {
          // Save: the history is materialized (UndoStack.rebase) and the
          // document reopened with it kept — undo must still reach the
          // original text afterwards.
          log.add('save');
          await tester.runAsync(() async {
            await controller.save();
            await Future.delayed(const Duration(milliseconds: 300));
          });
          await settle();
        } else if (r < 94) {
          log.add('undo');
          await cmd('edit.undo');
        } else {
          log.add('redo');
          await cmd('edit.redo');
        }
      }
      await settle();
      final before = await text();
      // undo everything → original
      for (var i = 0; i < ops + 5; i++) {
        await cmd('edit.undo');
      }
      await settle();
      final orig = await text();
      expect(orig, _original, reason: 'seed $seed: undo-all\n${log.join(' | ')}');
      // redo everything → before
      for (var i = 0; i < ops + 5; i++) {
        await cmd('edit.redo');
      }
      await settle();
      final again = await text();
      expect(again, before, reason: 'seed $seed: redo-all\n${log.join(' | ')}');
      // back to the original for the next round
      for (var i = 0; i < ops + 5; i++) {
        await cmd('edit.undo');
      }
      await settle();
      expect(await text(), _original, reason: 'seed $seed: second undo-all');
    }

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  }, timeout: const Timeout(Duration(minutes: 10)));
}
