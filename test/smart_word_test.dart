// Same-word highlight ("smart highlighting") across scrolling: the word is
// a function of the selection, so occurrences keep their backlit marks on
// visible lines even after the selection's own line scrolls out of the row
// window (regression: it used to go null the moment the selection left the
// window, dropping the marks until it scrolled back).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('smart word survives scrolling the selection out of view', (
    tester,
  ) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_smart');
      file = File('${tmp.path}${Platform.pathSeparator}words.txt');
      // 'aaa' on line 1 and line 9; ~60 filler lines so one wheel notch
      // burst pushes line 1 out of the window.
      final lines = List<String>.generate(60, (i) => 'filler $i');
      lines[0] = 'aaa here';
      lines[8] = 'and aaa again';
      await file.writeAsString('${lines.join('\n')}\n');
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: EditorView(controller: controller, initialPath: file.path),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 600));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controller.hasDoc, true);
    expect(controller.smartWord, isNull);

    // Select 'aaa' on line 1 → the word becomes known. (Queue work + real
    // I/O: drive it inside runAsync like the other editor tests.)
    await tester.runAsync(() async {
      controller.selectRange(0, 3);
      await Future.delayed(const Duration(milliseconds: 400));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(controller.smartWord, 'aaa');

    // Wheel past the top rows: line 1 leaves the row window. The word (and
    // the marks it drives on visible lines) must survive. (The row-stepping
    // drain does real I/O — keep it inside runAsync.)
    final center = tester.getCenter(find.byType(EditorView));
    await tester.runAsync(() async {
      final pointer = TestPointer(7, PointerDeviceKind.mouse)..hover(center);
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 320)));
    });
    // Alternate real time (drain's I/O awaits) with fake pumps (its timer
    // steps) until the top line has scrolled out of the row window.
    for (var i = 0; i < 10 && controller.anchorOffset == 0; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The wheel really scrolled (top line no longer the file start) and the
    // word survived anyway.
    expect(controller.anchorOffset, greaterThan(0));
    expect(controller.smartWord, 'aaa');

    // Clearing the selection takes the marks away again.
    await tester.runAsync(() async {
      controller.selectRange(4, 4);
      await Future.delayed(const Duration(milliseconds: 400));
    });
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(controller.smartWord, isNull);

    // Same teardown as the other editor tests (drain in-flight reads).
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
