// Every settings dialog at the largest UI scale (1.6): the appearance
// dialog's preview scales all text live, and a Row that fits at 100% can
// overflow at 160% (a RenderFlex overflow is thrown as a test exception).
// Runs each dialog in a window of the size a laptop gives us and in all
// three locales, since string lengths differ.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/about_page.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/appearance_page.dart';
import 'package:madedit2/settings/color_settings_page.dart';
import 'package:madedit2/settings/donate_page.dart';
import 'package:madedit2/settings/font_settings_page.dart';
import 'package:madedit2/settings/settings_page.dart';

const _scale = AppSettings.uiScaleMax;

Future<void> _pump(WidgetTester tester, Widget dialog, Locale locale) async {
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
        locale: locale,
        // Same mechanism main.dart uses for the UI scale setting.
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: const TextScaler.linear(_scale)),
          child: child!,
        ),
        home: Scaffold(body: dialog),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  final dialogs = <String, Widget Function()>{
    'settings': () => const SettingsDialog(),
    'appearance': () => const AppearanceDialog(),
    'color': () => const ColorSettingsDialog(),
    'font': () =>
        const FontSettingsDialog(familiesOverride: ['Fake Alpha', 'Fake Beta']),
    'donate': () => const DonateDialog(),
    'about': () => const AboutAppDialog(),
  };
  const locales = [Locale('zh', 'TW'), Locale('en'), Locale('ja')];

  for (final e in dialogs.entries) {
    for (final loc in locales) {
      testWidgets('${e.key} dialog does not overflow at ${(_scale * 100).round()}% / $loc', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await _pump(tester, e.value(), loc);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
