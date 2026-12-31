// A file that is one huge line must open, scroll and move the caret without
// ever laying out, measuring or highlighting the whole line, and all wrap
// modes must agree on where the rows are.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  late Directory tmp;
  late File file;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_longline');
    file = File('${tmp.path}${Platform.pathSeparator}one.json');
    final sb = StringBuffer('{"verts": [');
    for (var i = 0; sb.length < 6000000; i++) {
      sb.write('[-1.$i, 34.9631996, "k$i"], ');
    }
    sb.write('0]}');
    await file.writeAsString(sb.toString());
  });

  tearDownAll(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {} // Windows: the handle may still be closing
  });

  Future<EditorController> open(WidgetTester tester, String wrap) async {
    AppSettings.instance.softWrapMode = wrap;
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
          home: Scaffold(
            body: EditorView(controller: controller, initialPath: file.path),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 400));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 400));
    });
    return controller;
  }

  Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 60));
    }
  });

  RenderTextViewport viewport(WidgetTester tester) =>
      tester.renderObject<RenderTextViewport>(
        find.byWidgetPredicate((w) => w is TextViewport),
      );

  TextViewport widgetOf(WidgetTester tester) =>
      tester.widget<TextViewport>(find.byType(TextViewport));

  for (final wrap in ['window', 'columns', 'off']) {
    testWidgets('huge single line stays responsive (wrap $wrap)', (
      tester,
    ) async {
      final sw = Stopwatch()..start();
      final c = await open(tester, wrap);
      await settle(tester);
      // ignore: avoid_print
      print('$wrap: opened in ${sw.elapsedMilliseconds} ms');
      expect(c.hasDoc, true);
      expect(sw.elapsed, lessThan(const Duration(seconds: 15)));

      var v = widgetOf(tester);
      final limit = AppSettings.instance.longLineLimit;
      expect(v.rows, isNotEmpty);
      expect(v.rows.every((r) => r.text.length <= limit), true);
      expect(v.rows.first.isFirst, true);
      expect(v.rows.skip(1).any((r) => r.isFirst), false);
      expect(v.rows.any((r) => r.isLast), false);
      // Rows are contiguous.
      for (var i = 1; i < v.rows.length; i++) {
        final p = v.rows[i - 1];
        expect(v.rows[i].offset, p.offset + p.contentBytes);
      }
      expect(viewport(tester), isNotNull);

      // To the end of the document and back up by rows.
      Future<int> press(void Function() f) async {
        final before = widgetOf(tester).caretOffset;
        // Done once the caret has moved and the window has followed it.
        bool arrived() {
          final v = widgetOf(tester);
          return v.caretOffset != before &&
              v.caretOffset >= v.rows.first.offset &&
              v.caretOffset <= v.rows.last.offset + v.rows.last.contentBytes;
        }

        sw.reset();
        await tester.runAsync(() async {
          f();
          while (sw.elapsedMilliseconds < 8000 && !arrived()) {
            await Future.delayed(const Duration(milliseconds: 5));
            await tester.pump();
          }
        });
        final ms = sw.elapsedMilliseconds;
        await settle(tester);
        return ms;
      }

      final state =
          tester.state(find.byType(EditorView)) as dynamic; // ActionHost
      final end = await press(() => state.caretDocEdge(1, false));
      v = widgetOf(tester);
      final size = file.lengthSync();
      expect(v.caretOffset, size);
      expect(v.rows.last.offset + v.rows.last.contentBytes, size);
      expect(v.rows.last.isLast, true);

      final up = await press(() => state.caretVertical(-1, 30, false));
      v = widgetOf(tester);
      final after = v.caretOffset;
      expect(after, lessThan(size));
      expect(v.rows.first.offset, lessThanOrEqualTo(after));

      final down = await press(() => state.caretVertical(1, 30, false));
      expect(widgetOf(tester).caretOffset, greaterThan(after));

      // Home at a row start goes to the start of the line.
      for (var i = 0; i < 3 && widgetOf(tester).caretOffset != 0; i++) {
        await press(() => state.caretLineEdge(-1, false));
      }
      expect(widgetOf(tester).caretOffset, 0);
      expect(widgetOf(tester).rows.first.offset, 0);
      // ignore: avoid_print
      print('$wrap: end $end ms, up 30 $up ms, down 30 $down ms');
    });
  }
}
