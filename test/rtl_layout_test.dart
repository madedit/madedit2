// Document-level RTL layout (phase three): a file whose first strong character
// is Arabic opens right-to-left — every row is right-aligned to a common
// right edge (the widest visible row's), so line STARTS line up even when
// one line is far wider than the view, and the horizontal scroll starts at
// the right end. Toggling the layout off goes back to per-row alignment
// (short RTL rows hug the view's right edge, the long row starts at x = 0).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('RTL layout: long and short lines share the right edge, opens scrolled to the far right, toggles back to per-row alignment', (tester) async {
    AppSettings.instance.softWrapMode = 'off';
    final controller = EditorController();
    late Directory tmp;
    // line 0: "ابج" (6 bytes) + \n at 6
    // line 1: 120 × "ا" (240 bytes) at 7..247 + \n at 247 — far wider than
    //         the 800px test window
    // line 2: "دهو" (6 bytes) at 248..254 + \n
    final long = 'ا' * 120;
    final content = 'ابج\n$long\nدهو\n';
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_rtl_layout');
      final file = File('${tmp.path}${Platform.pathSeparator}r.txt');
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
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(controller.hasDoc, true);
    expect(controller.rtlLayout, true, reason: 'Arabic first line → RTL document');

    final vp = tester.getRect(find.byType(TextViewport));
    final lineH = AppSettings.instance.lineHeight;
    Future<void> tapAt(double x, int row) async {
      await tester.runAsync(() async {
        await tester.tapAt(Offset(x, vp.top + row * lineH + lineH / 2));
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await settle();
    }

    // The long row overflows the view, so the document opens scrolled to
    // its right end (the line starts).
    expect(controller.maxScrollX, greaterThan(0));
    expect(controller.scrollX, closeTo(controller.maxScrollX, 0.5));

    final rightX = vp.right - vScrollbarWidth - 2;
    // Every row's start is at the shared right edge: clicking there lands
    // before the first letter of the short rows AND of the long row.
    await tapAt(rightX, 1);
    expect(controller.caretOffset, 7, reason: 'long row starts at the right edge');
    await tapAt(rightX, 0);
    expect(controller.caretOffset, 0, reason: 'short row starts at the right edge');
    await tapAt(rightX, 2);
    expect(controller.caretOffset, 248, reason: 'third row starts at the right edge');
    // Left of a short row's text (still inside the long row): after its last letter.
    await tapAt(vp.left + 80, 0);
    expect(controller.caretOffset, 6);
    // Clicking did not move the horizontal scroll.
    expect(controller.scrollX, closeTo(controller.maxScrollX, 0.5));

    // Arrow keys are visual: from the line start (visually the right end)
    // ← moves INTO the text (one Arabic letter = 2 bytes), → moves back.
    // The caret op reads the document, so dispatch inside runAsync.
    Future<void> cmd(String name) async {
      await tester.runAsync(() async {
        controller.runCommand(name);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
    }
    await tapAt(rightX, 0);
    expect(controller.caretOffset, 0);
    await cmd('caret.left');
    expect(controller.caretOffset, 2, reason: '← = logically forward on RTL');
    await cmd('caret.left');
    expect(controller.caretOffset, 4);
    await cmd('caret.right');
    expect(controller.caretOffset, 2, reason: '→ = logically backward on RTL');

    // Switch the layout off: per-row alignment with the scroll at x = 0. The
    // long row now starts at the left origin, so its right-edge click is
    // somewhere inside the line, while a short RTL row still hugs the view's
    // right edge.
    controller.toggleRtlLayout();
    await settle();
    expect(controller.rtlLayout, false);
    expect(controller.scrollX, 0);
    await tapAt(rightX, 1);
    expect(controller.caretOffset, greaterThan(7));
    expect(controller.caretOffset, lessThan(247));
    await tapAt(rightX, 0);
    expect(controller.caretOffset, 0);

    // And back on: scrolled to the right end again, starts aligned.
    controller.toggleRtlLayout();
    await settle();
    expect(controller.rtlLayout, true);
    expect(controller.scrollX, closeTo(controller.maxScrollX, 0.5));
    await tapAt(rightX, 1);
    expect(controller.caretOffset, 7);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('untitled document: typing Arabic switches to RTL layout, undo goes back to LTR, a manual toggle stops the automation', (
    tester,
  ) async {
    AppSettings.instance.softWrapMode = 'off';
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
          locale: const Locale('zh', 'TW'),
          home: Scaffold(
            body: EditorView(controller: controller, startBlank: true),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 400));
    });
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    Future<void> run(void Function() op) async {
      await tester.runAsync(() async {
        op();
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await settle();
    }
    await settle();
    expect(controller.hasDoc, true);
    expect(controller.rtlLayout, false, reason: 'empty untitled = LTR');

    await run(() => controller.insertText('مرحبا'));
    expect(controller.rtlLayout, true, reason: 'Arabic typed first → RTL');

    await run(() => controller.runCommand('edit.undo'));
    expect(controller.rtlLayout, false, reason: 'text gone → back to LTR');

    await run(() => controller.insertText('abc '));
    await run(() => controller.insertText('مرحبا'));
    expect(controller.rtlLayout, false, reason: 'Latin first → stays LTR');

    // A manual toggle wins from then on.
    controller.toggleRtlLayout();
    await settle();
    expect(controller.rtlLayout, true);
    await run(() => controller.insertText(' more'));
    expect(controller.rtlLayout, true, reason: 'manual choice is not re-detected');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
    });
  });

  testWidgets('a new untitled file in an RTL locale (ar) starts in RTL layout; typing English flips it, undo flips it back', (
    tester,
  ) async {
    AppSettings.instance.softWrapMode = 'off';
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
          locale: const Locale('ar'),
          home: Scaffold(
            body: EditorView(controller: controller, startBlank: true),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 400));
    });
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    Future<void> run(void Function() op) async {
      await tester.runAsync(() async {
        op();
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await settle();
    }
    await settle();
    expect(controller.hasDoc, true);
    expect(controller.rtlLayout, true, reason: 'empty untitled under an RTL UI = RTL');

    await run(() => controller.insertText('abc'));
    expect(controller.rtlLayout, false, reason: 'Latin content wins over the UI direction');
    await run(() => controller.runCommand('edit.undo'));
    expect(controller.rtlLayout, true, reason: 'directionless again → back to the UI direction');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
    });
  });

  testWidgets('RTL layout forces the paragraph base direction: on a mixed line starting with English the left edge = line end, in per-row mode the left edge = line start', (
    tester,
  ) async {
    AppSettings.instance.softWrapMode = 'off';
    final controller = EditorController();
    late Directory tmp;
    // "abc " (4 bytes) + دهو (6 bytes) = 10 bytes, \n at 10. English first →
    // the document opens LTR; the RTL layout is switched on by hand.
    const content = 'abc دهو\n';
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_rtl_base');
      final file = File('${tmp.path}${Platform.pathSeparator}r.txt');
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
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(controller.hasDoc, true);
    expect(controller.rtlLayout, false);

    final vp = tester.getRect(find.byType(TextViewport));
    final lineH = AppSettings.instance.lineHeight;
    Future<void> tapAt(double x) async {
      await tester.runAsync(() async {
        await tester.tapAt(Offset(x, vp.top + lineH / 2));
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await settle();
    }

    // Per-row (LTR paragraph, first strong character is Latin): the row
    // starts at the left origin, so a click at the left edge is offset 0.
    await tapAt(vp.left + 60);
    expect(controller.caretOffset, 0, reason: 'LTR paragraph: left = start');
    Future<void> cmd(String name) async {
      await tester.runAsync(() async {
        controller.runCommand(name);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
    }
    await cmd('caret.right');
    expect(controller.caretOffset, 1, reason: 'LTR row: → is logically forward');

    // Document RTL layout: the row becomes an RTL paragraph (the English run
    // moves to the right end) and is right-aligned; the logical END of the
    // line is now at the LEFT edge of its text — empty space left of it too.
    controller.toggleRtlLayout();
    await settle();
    expect(controller.rtlLayout, true);
    await tapAt(vp.left + 60);
    expect(controller.caretOffset, 10, reason: 'RTL paragraph: left = end');
    // From the end (visually the left edge) → moves back into the Arabic
    // run (logically backward, one letter = 2 bytes), ← returns to the end.
    await cmd('caret.right');
    expect(controller.caretOffset, 8, reason: 'RTL row: → is logically backward');
    await cmd('caret.left');
    expect(controller.caretOffset, 10);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
