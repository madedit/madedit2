// Widget test for the donate dialog: sponsor links are listed, "I already
// donated" sets the persisted hide flag, and the dialog offers to un-hide.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/donate_page.dart';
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
        home: Scaffold(body: DonateDialog()),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_donate');
    settingsDirOverride = tmp.path;
    // donateHidden is deliberately outside resetToDefaults (like the session
    // fields), so clear it by hand between tests.
    AppSettings.instance.donateHidden = false;
  });

  tearDown(() async {
    AppSettings.instance.donateHidden = false;
    try {
      await tmp.delete(recursive: true);
    } catch (_) {} // a pending async save may still hold a file open
  });

  testWidgets('all donate links are listed', (tester) async {
    await _pump(tester);
    expect(find.text('支持開發'), findsOneWidget);
    for (final (name, _) in donateLinks) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('我已贊助，隱藏右上角的按鈕'), findsOneWidget);
  });

  testWidgets('pressing "I have donated" → the hide flag in settings takes effect', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('我已贊助，隱藏右上角的按鈕'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.donateHidden, true);
  });

  testWidgets('offers "show again" when hidden', (tester) async {
    AppSettings.instance.donateHidden = true;
    await _pump(tester);
    expect(find.text('重新顯示右上角的按鈕'), findsOneWidget);
    await tester.tap(find.text('重新顯示右上角的按鈕'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.donateHidden, false);
  });
}
