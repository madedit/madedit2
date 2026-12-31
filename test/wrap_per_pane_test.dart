// Soft wrap is a per-pane setting: changing it on one editor (View menu,
// alt+z, toolbar → controller.setWrapMode / toggleWrap) leaves other panes
// and the global default alone; a pane without an override follows the
// global default live; the toggle restores the style that was in use.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';

void main() {
  testWidgets('soft wrap is per pane; a pane never set follows the global default', (tester) async {
    AppSettings.instance.softWrapMode = 'window';
    final a = EditorController();
    final b = EditorController();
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
            body: Column(
              children: [
                Expanded(child: EditorView(controller: a, startBlank: true)),
                Expanded(child: EditorView(controller: b, startBlank: true)),
              ],
            ),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(a.hasDoc && b.hasDoc, true);
    expect(a.wrapMode, 'window');
    expect(a.wrapOverride, null, reason: 'no override yet: follows the default');

    // Pane A: off. Pane B and the global default are untouched.
    a.setWrapMode('off');
    await settle();
    expect(a.wrapMode, 'off');
    expect(a.wrapOverride, 'off');
    expect(b.wrapMode, 'window');
    expect(AppSettings.instance.softWrapMode, 'window');

    // Toggle restores the style that was in use before "off".
    a.toggleWrap();
    await settle();
    expect(a.wrapMode, 'window');
    a.setWrapMode('columns');
    a.toggleWrap();
    a.toggleWrap();
    await settle();
    expect(a.wrapMode, 'columns', reason: 'off → on comes back as columns');

    // Changing the global default moves pane B (no override), not pane A.
    await tester.runAsync(() async {
      AppSettings.instance.previewFont(wrapMode: 'off');
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await settle();
    expect(b.wrapMode, 'off');
    expect(a.wrapMode, 'columns');
    AppSettings.instance.softWrapMode = 'window';

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
    });
  });

  test('SessionFile round-trips wrap; bad values are dropped', () {
    final f = SessionFile(id: 1, path: r'C:\a.txt', wrap: 'columns');
    final back = SessionFile.fromJson(f.toJson())!;
    expect(back.wrap, 'columns');
    expect(SessionFile.fromJson({'id': 1, 'path': 'x', 'wrap': 'nope'})!.wrap, null);
    expect(SessionFile.fromJson({'id': 1, 'path': 'x'})!.wrap, null);
    expect(f.withPath(r'D:\a.txt').wrap, 'columns');
  });
}
