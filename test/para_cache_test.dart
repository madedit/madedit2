// The paint path caches each laid-out line and reuses it across frames, so a
// repaint of unchanged rows reshapes nothing and scrolling back over already
// painted lines rebuilds nothing. Guards the paragraph cache in
// RenderTextViewport against silently degrading back to per-frame rebuilds.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets(
    'paint reuses cached paragraphs: repaint builds none, scrolling back rebuilds none',
    (tester) async {
      AppSettings.instance.softWrapMode = 'off';
      final controller = EditorController();
      late Directory tmp;
      late File file;

      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp('madedit2_paracache');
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

      RenderTextViewport viewport() =>
          tester.renderObject<RenderTextViewport>(find.byType(TextViewport));

      final vp = viewport();
      expect(
        vp.paraBuildsForTest,
        greaterThan(0),
        reason: 'the initial paint must have built the visible rows',
      );

      // A repaint with the same rows (caret moved within the top line) must
      // rebuild nothing: every visible row is a cache hit.
      vp.paraBuildsForTest = 0;
      await tester.runAsync(() async {
        controller.selectRange(3, 3);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
      expect(
        viewport().paraBuildsForTest,
        0,
        reason: 'repainting unchanged rows must reuse every cached paragraph',
      );

      // Scroll to the bottom (builds the far lines), then back to the top. The
      // top lines are still cached (the cap far exceeds the file), so
      // returning to them rebuilds ~nothing.
      await tester.runAsync(() async {
        final end = controller.documentLength;
        controller.selectRange(end, end);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
      vp.paraBuildsForTest = 0;
      await tester.runAsync(() async {
        controller.selectRange(0, 0);
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await settle();
      expect(
        viewport().paraBuildsForTest,
        lessThanOrEqualTo(2),
        reason: 'scrolling back to already-painted lines must reuse the cache',
      );

      await tester.runAsync(() async {
        await tester.pumpWidget(const SizedBox());
        await Future.delayed(const Duration(milliseconds: 200));
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      });
    },
  );
}
