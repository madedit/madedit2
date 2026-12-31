// Widget test for the About dialog: the version line is shown, and tapping it
// toggles the build time (from the generated lib/util/build_info.dart).

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/about_page.dart';
import 'package:madedit2/util/build_info.dart';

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
        home: Scaffold(body: AboutAppDialog()),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('version shown, build time hidden by default', (tester) async {
    await _pump(tester);
    expect(find.text('madedit2'), findsOneWidget);
    expect(find.text('免費開源的大檔文字編輯器'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget); // app icon next to the title
    expect(find.text('版本 $appVersion'), findsOneWidget);
    expect(find.text('建置時間 $buildTime'), findsNothing);
  });

  testWidgets('tapping the version shows the build time; tapping again hides it', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('版本 $appVersion'));
    await tester.pumpAndSettle();
    expect(find.text('建置時間 $buildTime'), findsOneWidget);
    await tester.tap(find.text('版本 $appVersion'));
    await tester.pumpAndSettle();
    expect(find.text('建置時間 $buildTime'), findsNothing);
  });
}
