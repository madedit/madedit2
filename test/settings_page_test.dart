// Widget test for the settings page: it builds, validates input, and applying commits the values
// into the live [AppSettings]. Persistence (settings.json round-trip) is covered headlessly by
// tool/settings_test.dart; here the settings dir is pointed at a temp dir so nothing real is hit.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/settings_page.dart';
import 'package:madedit2/settings/settings_paths.dart';

Future<void> _pumpDialog(WidgetTester tester) async {
  // Strings come from l10n now: pin zh_TW (the assertions are Chinese) and
  // runAsync the pump (the .arb load is real I/O the fake async never
  // finishes).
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
        home: Scaffold(body: SettingsDialog()),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

/// The text field that follows [label] in the form.
Finder _fieldFor(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byType(Row),
).first;

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_settings_widget');
    settingsDirOverride = tmp.path;
    AppSettings.instance.resetToDefaults();
  });

  tearDown(() async {
    AppSettings.instance.resetToDefaults();
    await tmp.delete(recursive: true);
  });

  testWidgets('every section renders', (tester) async {
    await _pumpDialog(tester);
    expect(find.text('設定'), findsOneWidget);
    // Section titles now appear twice: once in the pinned nav bar, once as the
    // section header in the scroll body.
    for (final s in ['效能／高亮', '啟動偏好']) {
      expect(find.text(s), findsWidgets, reason: s);
    }
    expect(find.text('整檔高亮上限（MB）'), findsOneWidget);
    expect(find.text('套用並儲存'), findsOneWidget);
  });

  testWidgets('apply writes into AppSettings and saves', (tester) async {
    await _pumpDialog(tester);

    final field = find.descendant(
      of: _fieldFor('整檔高亮上限（MB）'),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(field, '9');
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.wholeFileHlMaxMB, 9);
    expect(AppSettings.instance.wholeFileHlMaxBytes, 9 << 20);
    // The file write itself is real async I/O, which does not run under the test's fake async —
    // save()/load() round-tripping is covered by tool/settings_test.dart instead.
  });

  testWidgets('out-of-range values are rejected and not applied', (tester) async {
    await _pumpDialog(tester);

    await tester.enterText(
      find.descendant(
        of: _fieldFor('整檔高亮上限（MB）'),
        matching: find.byType(TextFormField),
      ),
      '9999',
    );
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(find.textContaining('需在 0-512 之間'), findsOneWidget);
    expect(AppSettings.instance.wholeFileHlMaxMB, 4); // unchanged
  });

  testWidgets('appearance (color mode/colors) moved to the color editor, not on the settings page', (tester) async {
    await _pumpDialog(tester);

    expect(find.text('色彩模式'), findsNothing);
    expect(find.text('外觀'), findsNothing);
  });

  testWidgets('reset to defaults puts the fields back to their defaults', (tester) async {
    AppSettings.instance.fontSize = 20;
    await _pumpDialog(tester);
    await tester.tap(find.text('恢復預設值'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.fontSize, 16); // the default
  });

  testWidgets('top nav bar jumps to the matching section', (tester) async {
    await _pumpDialog(tester);

    // The startup section header sits far below the fold before any jump. The
    // nav chip is the first "啟動偏好" (the nav bar precedes the body), the
    // header is the last.
    final header = find.text('啟動偏好').last;
    final before = tester.getTopLeft(header).dy;

    await tester.tap(find.text('啟動偏好').first);
    await tester.pumpAndSettle();

    final after = tester.getTopLeft(header).dy;
    expect(
      after,
      lessThan(before),
      reason: 'tapping the chip scrolls that section up to the top',
    );
  });
}
