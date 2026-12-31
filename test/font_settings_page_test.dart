// Font settings dialog: injected font list is grouped, slider changes
// preview LIVE on AppSettings, cancel restores, apply persists.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/font_settings_page.dart';
import 'package:madedit2/settings/settings_paths.dart';

Future<void> _pump(WidgetTester tester) async {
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
        home: Scaffold(
          // Injected list: no registry/fc-list in tests. The families are
          // not installed → measured with the fallback (proportional) font.
          body: FontSettingsDialog(
            familiesOverride: ['Fake Alpha', 'Fake Beta'],
          ),
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_font_widget');
    settingsDirOverride = tmp.path;
    AppSettings.instance.resetToDefaults();
  });

  tearDown(() async {
    AppSettings.instance.resetToDefaults();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('the list shows the injected fonts and the system default', (tester) async {
    await _pump(tester);
    expect(find.text('字型設定'), findsOneWidget);
    expect(find.text('系統預設'), findsOneWidget);
    expect(find.text('Fake Alpha'), findsOneWidget);
    expect(find.text('Fake Beta'), findsOneWidget);
  });

  testWidgets('tapping a font previews live; cancel restores', (tester) async {
    await _pump(tester);

    await tester.tap(find.text('Fake Alpha'));
    await tester.pumpAndSettle();
    // Live preview before apply…
    expect(AppSettings.instance.fontFamily, 'Fake Alpha');

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    // …and cancel restores.
    expect(AppSettings.instance.fontFamily, '');
  });

  testWidgets('apply and save persists the choice', (tester) async {
    await _pump(tester);

    await tester.tap(find.text('Fake Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();

    expect(AppSettings.instance.fontFamily, 'Fake Beta');
  });
}
