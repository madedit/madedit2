// Per-row alignment in an LTR document: a right-to-left line (first strong
// character Arabic) is shown right-aligned, and clicks map back through that
// shift: a click at the right edge of the text area lands BEFORE the first
// letter, one at the left edge AFTER the last letter. An LTR line keeps the
// usual mapping (right edge → end of line). The Latin line comes first so
// the document-level layout (rtl_layout_test.dart) stays LTR.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('RTL line right-aligned: click at the right edge = line start, left edge = line end; LTR lines unaffected', (tester) async {
    AppSettings.instance.softWrapMode = 'off';
    final controller = EditorController();
    late Directory tmp;
    // line 0: "abc" at 0..3 + \n at 3; line 1: ا ب ج (6 bytes) at 4..10 + \n.
    const content = 'abc\nابج\n';
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_rtl');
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

    final vp = tester.getRect(find.byType(TextViewport));
    final lineH = AppSettings.instance.lineHeight;
    Future<void> tapAt(double x, int row) async {
      await tester.runAsync(() async {
        await tester.tapAt(Offset(x, vp.top + row * lineH + lineH / 2));
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await settle();
    }

    // Taps stay left of the vertical scrollbar hot zone (16px at the right
    // edge), which swallows pointer events; the RTL text also stops short
    // of it. Start from a known caret so a swallowed tap cannot pass by luck.
    final rightX = vp.right - vScrollbarWidth - 2;
    expect(controller.rtlLayout, false, reason: 'Latin first line → LTR document');
    await tapAt(vp.left + 80, 0); // somewhere on row 0 first
    expect(controller.caretOffset, isNot(4));

    // Row 1 (Arabic): the text hugs the right edge of the text area.
    await tapAt(rightX, 1);
    expect(controller.caretOffset, 4, reason: 'right edge = before the first letter');
    await tapAt(vp.left + 80, 1); // empty space left of the right-aligned text
    expect(controller.caretOffset, 10, reason: 'left = after the last letter');

    // Row 0 (Latin): the usual left-origin mapping.
    await tapAt(rightX, 0);
    expect(controller.caretOffset, 3, reason: 'right edge = end of "abc"');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
