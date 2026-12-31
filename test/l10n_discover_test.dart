// The UI language list is data: AppLocalizations.discover() builds it from
// the bundled assets/l10n/app_*.arb files plus any app_*.arb the user drops
// into settings/l10n/, reading each file's `lang_name` for the menu label.
// Adding a language = adding a file, no code change.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/settings_paths.dart';

void main() {
  testWidgets('discover: all bundled .arb files listed, native names, an external .arb counts as a language too', (tester) async {
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_l10n');
      final dir = Directory('${tmp.path}${Platform.pathSeparator}l10n');
      await dir.create();
      await File('${dir.path}${Platform.pathSeparator}app_xx_YY.arb').writeAsString(
        '{"@@locale":"xx_YY","lang_name":"Testish","menu_file":"Fyle"}',
      );
      await File('${dir.path}${Platform.pathSeparator}notes.txt').writeAsString('x');
      await File('${dir.path}${Platform.pathSeparator}app_BAD!.arb').writeAsString('{}');
      settingsDirOverride = tmp.path;
      await AppLocalizations.discover();
    });
    final tags = AppLocalizations.supportedLocales.map(AppLocalizations.tagOf).toList();
    expect(tags.first, 'en', reason: 'en stays first (MaterialApp fallback)');
    expect(
      tags,
      containsAll([
        'en', 'zh_TW', 'zh_CN', 'ja', 'ko', 'ar', 'de', 'fr', 'es', 'pt_BR', 'ru', //
        'it', 'pl', 'tr', 'uk', 'nl', 'vi', 'id', 'he', 'fa',
      ]),
    );
    expect(tags, contains('xx_YY'), reason: 'external file adds a language');
    expect(tags, isNot(contains('BAD!')));
    expect(AppLocalizations.nativeNames['zh_TW'], '正體中文');
    expect(AppLocalizations.nativeNames['zh_CN'], '简体中文');
    expect(AppLocalizations.nativeNames['ja'], '日本語');
    expect(AppLocalizations.nativeNames['pt_BR'], 'Português (Brasil)');
    expect(AppLocalizations.nativeNames['xx_YY'], 'Testish');
    expect(AppLocalizations.nativeNameOf(const Locale('xx', 'YY')), 'Testish');

    // Tag resolution: exact, language fallback, unknown = follow the system.
    expect(AppLocalizations.localeFor(''), null);
    expect(AppLocalizations.localeFor('zh_TW'), const Locale('zh', 'TW'));
    expect(AppLocalizations.localeFor('zh'), const Locale('zh', 'TW'), reason: 'legacy lang.zh');
    expect(AppLocalizations.localeFor('zh_HK'), const Locale('zh', 'TW'), reason: 'Traditional region');
    expect(AppLocalizations.localeFor('zh_CN'), const Locale('zh', 'CN'));
    expect(AppLocalizations.localeFor('zh_SG'), const Locale('zh', 'CN'), reason: 'Simplified region');
    expect(AppLocalizations.localeFor('pt'), const Locale('pt', 'BR'), reason: 'bare language → its regional file');
    expect(AppLocalizations.localeFor('sw'), null);
    expect(AppLocalizations.resolve(const Locale('sw')), const Locale('en'));
    expect(AppLocalizations.resolve(const Locale('xx', 'YY')), const Locale('xx', 'YY'));

    // Loading the external-only language: English underneath, its keys on top.
    await tester.runAsync(() async {
      final l = await AppLocalizations.delegate.load(const Locale('xx', 'YY'));
      expect(l.tr('menu_file'), 'Fyle');
      expect(l.tr('menu_edit'), 'Edit', reason: 'missing key falls back to English');
      settingsDirOverride = null;
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
