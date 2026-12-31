// Widget test for the color settings page: both themes are editable independently, edits reach the
// live [AppSettings] on apply, and syntax colors are part of it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/highlight.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/color_settings_page.dart';
import 'package:madedit2/settings/settings_paths.dart';

Future<void> _pump(WidgetTester tester) async {
  // l10n'd strings: pin zh_TW (assertions are Chinese) + runAsync (real .arb I/O).
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale('zh', 'TW'),
        home: Scaffold(body: ColorSettingsDialog()),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

/// The hex field on the row labelled [label].
Finder _hexField(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
  matching: find.byType(TextFormField),
);

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_colors');
    settingsDirOverride = tmp.path;
    AppSettings.instance.resetToDefaults();
  });

  tearDown(() async {
    AppSettings.instance.resetToDefaults();
    await tmp.delete(recursive: true);
  });

  testWidgets('both the editor and syntax highlight sections are listed', (tester) async {
    await _pump(tester);
    expect(find.text('顏色編輯器'), findsOneWidget);
    expect(find.text('色彩模式'), findsNothing); // lives in Settings → Appearance now
    expect(find.text('編輯器'), findsOneWidget);
    expect(find.text('語法高亮'), findsOneWidget);
    expect(find.text('背景'), findsOneWidget);
    expect(find.text('關鍵字（keyword）'), findsOneWidget);
  });

  testWidgets('apply leaves color mode / UI scale alone (those belong to the appearance dialog)', (tester) async {
    AppSettings.instance
      ..themeMode = 'dark'
      ..uiScale = 1.2;
    await _pump(tester);
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.themeMode, 'dark');
    expect(AppSettings.instance.uiScale, 1.2);
  });

  testWidgets('editing an editor color → lands in AppSettings after apply', (tester) async {
    await _pump(tester);

    await tester.enterText(_hexField('背景'), '#FF102030');
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.light.bg, 0xFF102030);
    expect(AppSettings.instance.bgArgb, 0xFF102030); // light is the active set
  });

  testWidgets('editing a syntax color → hlColor follows after apply', (tester) async {
    await _pump(tester);

    await tester.enterText(_hexField('關鍵字（keyword）'), '#FFAABBCC');
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.hlColor(Hl.keyword), 0xFFAABBCC);
  });

  testWidgets('switching to edit the dark set leaves the light set alone', (tester) async {
    await _pump(tester);

    // The which-set selector sits in the "which set to edit" row (the mode row also
    // has a "dark" segment). It opens on the active set, so this switches away.
    final whichRow = find
        .ancestor(of: find.text('編輯哪一組：'), matching: find.byType(Row))
        .first;
    await tester.tap(find.descendant(of: whichRow, matching: find.text('深色')));
    await tester.pumpAndSettle();
    await tester.enterText(_hexField('背景'), '#FF111111');
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.dark.bg, 0xFF111111);
    expect(AppSettings.instance.light.bg, ThemeColors.light().bg);
  });

  testWidgets('reset that set to defaults', (tester) async {
    AppSettings.instance.light.bg = 0xFF000001;
    await _pump(tester);

    await tester.tap(find.text('恢復淺色預設'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.light.bg, ThemeColors.light().bg);
  });

  testWidgets('cancel does not change settings', (tester) async {
    await _pump(tester);

    await tester.enterText(_hexField('背景'), '#FF999999');
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.light.bg, ThemeColors.light().bg);
  });
}
