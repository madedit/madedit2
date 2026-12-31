// Drag-and-drop of the selection: pressing inside the selected text and
// dragging moves it to the drop point (ctrl = copy); a plain click inside
// the selection just places the caret there.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('dragging the selection = move; ctrl-drag = copy; click inside the selection = place caret', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_dragmove');
      file = File('${tmp.path}${Platform.pathSeparator}move.txt');
      await file.writeAsString('alpha beta gamma\nzeta eta\n');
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
    // Every pump inside runAsync once the document is open (see
    // clipboard_test: a fake-zone read would wedge the LargeFile lock).
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(controller.hasDoc, true);

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    // x = 4 is in the gutter → clamps to column 0 of that row.
    Offset rowPos(int row, {double x = 4}) =>
        origin + Offset(x, lh * (row + 0.5));

    Future<String?> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t;
    }

    Future<void> drag(Offset from, Offset to, {bool ctrl = false}) async {
      await tester.runAsync(() async {
        final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 150));
        await g.moveTo(to);
        await tester.pump();
        await g.moveTo(to + const Offset(2, 0));
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
        if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await g.up();
        await tester.pump();
        if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await Future.delayed(const Duration(milliseconds: 300));
      });
      await settle();
    }

    // Select "alpha " and drag it (press at column 0 = inside) onto the
    // start of the second line.
    await tester.runAsync(() async {
      controller.selectRange(0, 6);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await drag(rowPos(0), rowPos(1));
    expect(await text(), 'beta gamma\nalpha zeta eta\n');
    expect(controller.selection, (11, 17)); // moved text stays selected

    // ctrl+drag the (still selected) "alpha " back to the top: copied.
    await drag(rowPos(1), rowPos(0), ctrl: true);
    expect(await text(), 'alpha beta gamma\nalpha zeta eta\n');
    expect(controller.selection, (0, 6));

    // One undo step per drop.
    await tester.runAsync(() async {
      controller.runCommand('edit.undo');
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(await text(), 'beta gamma\nalpha zeta eta\n');

    // A plain click inside the selection places the caret (no drag).
    await tester.runAsync(() async {
      controller.selectRange(11, 17);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.selection, (11, 17));
    await tester.runAsync(() async {
      await tester.tapAt(rowPos(1), kind: PointerDeviceKind.mouse);
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();
    expect(controller.selection, isNull);
    expect(await text(), 'beta gamma\nalpha zeta eta\n');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('with drag-and-drop off, dragging from inside the selection = new selection', (tester) async {
    final controller = EditorController();
    AppSettings.instance.dragAndDrop = false;
    addTearDown(() => AppSettings.instance.dragAndDrop = true);
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_dragsel');
      file = File('${tmp.path}${Platform.pathSeparator}move.txt');
      await file.writeAsString('alpha beta gamma\nzeta eta\n');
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

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    Offset rowPos(int row) => origin + Offset(4, lh * (row + 0.5));

    await tester.runAsync(() async {
      controller.selectRange(0, 6);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();

    await tester.runAsync(() async {
      final g = await tester.startGesture(
        rowPos(0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(rowPos(1));
      await tester.pump();
      await g.moveTo(rowPos(1) + const Offset(2, 0));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 100));
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();

    String? text;
    await tester.runAsync(() async {
      text = await controller.readDecoded(0, controller.documentLength);
    });
    expect(text, 'alpha beta gamma\nzeta eta\n'); // nothing moved
    expect(controller.selection, (0, 17)); // selected down to line 2

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('drag-selecting above the top edge scrolls up (mirrors the bottom edge)', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_dragscroll');
      file = File('${tmp.path}${Platform.pathSeparator}many.txt');
      final sb = StringBuffer();
      for (var i = 0; i < 200; i++) {
        sb.write('line $i\n');
      }
      await file.writeAsString(sb.toString());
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

    // Scroll down: park the caret far into the file so the anchor leaves the top.
    await tester.runAsync(() async {
      controller.selectRange(1500, 1500);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    final anchorBefore = controller.anchorOffset;
    expect(anchorBefore, greaterThan(0));

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    final topRow = origin + Offset(4, lh * 0.5);
    final above = origin + Offset(4, -lh);

    // Press on the top visible row, then drag above the top edge.
    await tester.runAsync(() async {
      final g = await tester.startGesture(topRow, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(above);
      await tester.pump();
      await g.moveTo(above + const Offset(2, 0));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 100));
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();

    // The view scrolled up toward the caret and the selection grew upward.
    expect(controller.anchorOffset, lessThan(anchorBefore));
    expect(controller.selection, isNotNull);

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('dragging the selected text to the top edge scrolls up', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_movedrag');
      file = File('${tmp.path}${Platform.pathSeparator}many.txt');
      final sb = StringBuffer();
      for (var i = 0; i < 200; i++) {
        sb.write('line $i\n');
      }
      await file.writeAsString(sb.toString());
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

    // Scroll down so there is content above the viewport to scroll back to.
    await tester.runAsync(() async {
      controller.selectRange(1500, 1500);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    final anchorBefore = controller.anchorOffset;
    expect(anchorBefore, greaterThan(0));

    // Select the top visible line so the press lands inside the selection
    // (that arms the move-drag mode rather than a new selection).
    await tester.runAsync(() async {
      controller.selectRange(anchorBefore, anchorBefore + 6);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.selection, isNotNull);

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    final inside = origin + Offset(4, lh * 0.5);
    final above = origin + Offset(4, -lh);

    int? anchorDuringDrag;
    await tester.runAsync(() async {
      final g = await tester.startGesture(inside, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(above);
      await tester.pump();
      await g.moveTo(above + const Offset(2, 0));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 100));
      anchorDuringDrag = controller.anchorOffset;
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();

    // The view scrolled up while dragging the selection to the top edge.
    expect(anchorDuringDrag, lessThan(anchorBefore));

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });

  testWidgets('cursor is an arrow only when moving the selection, an I-beam while drag-selecting', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_dragcursor');
      file = File('${tmp.path}${Platform.pathSeparator}sel.txt');
      await file.writeAsString('alpha beta gamma\nzeta eta theta\n');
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

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    Offset rowPos(int row) => origin + Offset(4, lh * (row + 0.5));

    // The text-area MouseRegion (the viewport's ancestor) is the one whose
    // cursor flips between the I-beam and the arrow.
    MouseCursor textAreaCursor() => tester
        .widget<MouseRegion>(
          find
              .ancestor(
                of: find.byType(TextViewport),
                matching: find.byType(MouseRegion),
              )
              .first,
        )
        .cursor;

    // Drag-selecting from empty space keeps the I-beam.
    await tester.runAsync(() async {
      controller.selectRange(0, 0);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await tester.runAsync(() async {
      final g = await tester.startGesture(rowPos(0), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(rowPos(1));
      await tester.pump();
      expect(
        textAreaCursor(),
        SystemMouseCursors.text,
        reason: 'drag-selecting must keep the I-beam',
      );
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();

    // Select "alpha", then press inside it and drag: the arrow appears.
    await tester.runAsync(() async {
      controller.selectRange(0, 5);
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    await tester.runAsync(() async {
      final g = await tester.startGesture(rowPos(0), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(rowPos(1));
      await tester.pump();
      expect(
        textAreaCursor(),
        SystemMouseCursors.basic,
        reason: 'moving the selection must show the arrow',
      );
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await settle();

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
