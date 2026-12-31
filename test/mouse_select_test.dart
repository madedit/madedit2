// Mouse selection: a double-click selects a word; dragging from that second
// press extends the selection by whole words and always keeps the
// double-clicked word inside it (both directions).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('dragging after a double-click extends by word and keeps the double-clicked word', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    // All real I/O (and, once the document is open, every pump) inside
    // runAsync: see clipboard_test for why.
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_mouse');
      file = File('${tmp.path}${Platform.pathSeparator}words.txt');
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
    expect(controller.hasDoc, true);

    final lh = AppSettings.instance.lineHeight;
    final origin = tester.getTopLeft(find.byType(EditorView));
    // x = 4 is inside the gutter: the hit-test clamps to column 0, i.e. the
    // first word of that row, without needing the gutter width.
    Offset rowPos(int row, {double x = 4}) =>
        origin + Offset(x, lh * (row + 0.5));

    // Double-click "alpha", the second press held and dragged down onto
    // "zeta": selection = "alpha beta gamma\nzeta", caret after zeta.
    await tester.runAsync(() async {
      await tester.tapAt(rowPos(0), kind: PointerDeviceKind.mouse);
      await tester.pump();
      final g = await tester.startGesture(
        rowPos(0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      // Two moves: the first may be consumed by drag recognition alone.
      await g.moveTo(rowPos(1));
      await tester.pump();
      await g.moveTo(rowPos(1, x: 6));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 200));
      await tester.pump();
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.selection, (0, 21)); // "alpha beta gamma\nzeta"

    // Wait out the multi-click window, then double-click "zeta" and drag
    // up onto "alpha": the selection grows leftwards and still holds zeta.
    await tester.runAsync(
      () => Future.delayed(const Duration(milliseconds: 500)),
    );
    await tester.runAsync(() async {
      await tester.tapAt(rowPos(1), kind: PointerDeviceKind.mouse);
      await tester.pump();
      final g = await tester.startGesture(
        rowPos(1),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      await g.moveTo(rowPos(0));
      await tester.pump();
      await g.moveTo(rowPos(0, x: 6));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 200));
      await tester.pump();
      await g.up();
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(controller.selection, (0, 21));

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
