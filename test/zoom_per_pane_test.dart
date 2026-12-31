// Quick zoom is per tab: zooming one pane leaves the other alone, the status
// bar shows the factor (click = reset), and click hit-testing follows the
// zoomed row height (the state and the painter must agree on the metrics).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('zoom applies to one pane only', (tester) async {
    // Wide enough that each pane's status bar shows the zoom chip unscrolled.
    tester.view.physicalSize = const Size(2400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = EditorController(), b = EditorController();
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_zoom');
      String write(String name) {
        final f = File('${tmp.path}${Platform.pathSeparator}$name');
        f.writeAsStringSync(
          [for (var i = 0; i < 20; i++) 'line$i'].join('\n'),
        );
        return f.path;
      }

      final pa = write('a.txt'), pb = write('b.txt');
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
            body: Row(
              children: [
                Expanded(
                  child: EditorView(
                    key: const ValueKey('a'),
                    controller: a,
                    initialPath: pa,
                  ),
                ),
                Expanded(
                  child: EditorView(
                    key: const ValueKey('b'),
                    controller: b,
                    initialPath: pb,
                    initialZoom: 1.5, // restored from the session
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 600));
    });
    addTearDown(() => tester.runAsync(() => tmp.delete(recursive: true)));
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(a.hasDoc && b.hasDoc, true);
    expect(b.zoom, 1.5);
    expect(find.text('150%'), findsOneWidget);

    // Zoom pane A twice: A = 120%, B untouched.
    await tester.runAsync(() async {
      a.zoomFont(1);
      a.zoomFont(1);
    });
    await settle();
    expect(a.zoom, 1.2);
    expect(b.zoom, 1.5);
    expect(find.text('120%'), findsOneWidget);

    // A click on row 5 of pane B (zoomed row height) lands on line 5.
    final lh = AppSettings.instance.lineHeight * 1.5;
    final originB = tester.getTopLeft(find.byKey(const ValueKey('b')));
    await tester.runAsync(() async {
      await tester.tapAt(
        originB + Offset(4, lh * 5.5),
        kind: PointerDeviceKind.mouse,
      );
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    // "line0\n" … each line is 6 bytes up to line9.
    expect(b.caretOffset, 5 * 6);

    // Clicking the status-bar factor resets that pane only (after the zoom
    // toast, which sits over the status bar, has gone).
    ScaffoldMessenger.of(
      tester.element(find.byType(EditorView).first),
    ).removeCurrentSnackBar(reason: SnackBarClosedReason.remove);
    await settle();
    await tester.runAsync(() async {
      await tester.tap(find.text('150%'));
    });
    await settle();
    expect(b.zoom, 1.0);
    expect(a.zoom, 1.2);
    expect(find.text('150%'), findsNothing);
  });
}
