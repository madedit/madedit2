// Widget test for the appearance dialog (Settings → Appearance…): color mode and UI text
// scale preview live, cancel restores, apply persists.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/appearance_page.dart';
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
        home: Scaffold(body: AppearanceDialog()),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_appearance');
    settingsDirOverride = tmp.path;
    AppSettings.instance.resetToDefaults();
  });

  tearDown(() async {
    AppSettings.instance.resetToDefaults();
    await tmp.delete(recursive: true);
  });

  testWidgets('lists color mode and UI text scale', (tester) async {
    await _pump(tester);
    expect(find.text('外觀'), findsOneWidget);
    expect(find.text('色彩模式'), findsOneWidget);
    expect(find.text('介面字級'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('color mode previews live; cancel restores', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.themeMode, 'dark'); // live, before apply

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.themeMode, 'light'); // restored
  });

  testWidgets('UI text scale previews live; apply writes it into settings', (tester) async {
    await _pump(tester);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(1.4);
    await tester.pumpAndSettle();
    expect(AppSettings.instance.uiScale, 1.4); // live
    expect(find.text('140%'), findsOneWidget);

    await tester.tap(find.text('套用並儲存'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.uiScale, 1.4);
  });

  testWidgets('UI text scale: cancel restores', (tester) async {
    await _pump(tester);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(0.8);
    await tester.pumpAndSettle();
    expect(AppSettings.instance.uiScale, 0.8);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(AppSettings.instance.uiScale, 1.0);
  });
}
