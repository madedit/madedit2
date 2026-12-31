// The editor's right-click menu is built from EditorController.contextMenuItems
// (settings/context_menu.json): order and separators follow the config,
// duplicate / leading / trailing separators collapse, fold items hide when
// there is nothing to fold, and a shell-only action goes to onMenuAction.

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/menu/json_menu_bar.dart';

void main() {
  testWidgets('context menu follows the configured items', (tester) async {
    EditorController.contextMenuItems = const [
      MenuNode(isSeparator: true),
      MenuNode(labelKey: 'item_select_all', action: 'edit.selectAll'),
      MenuNode(isSeparator: true),
      MenuNode(isSeparator: true),
      MenuNode(labelKey: 'item_fold', action: 'fold.fold'),
      MenuNode(labelKey: 'item_save_all', action: 'file.saveAll'),
      MenuNode(isSeparator: true),
    ];
    addTearDown(() => EditorController.contextMenuItems = null);

    final controller = EditorController();
    final shellActions = <String>[];
    controller.onMenuAction = shellActions.add;
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_ctx');
      final file = File('${tmp.path}${Platform.pathSeparator}a.txt');
      await file.writeAsString('hello world\n');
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
            body: EditorView(controller: controller, initialPath: file.path),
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
        // Advance the fake clock too: the popup's open animation runs on it.
        await tester.pump(const Duration(milliseconds: 100));
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(controller.hasDoc, true);

    final l10n = AppLocalizations.t;
    final at = tester.getTopLeft(find.byType(EditorView)) + const Offset(120, 8);
    await tester.runAsync(() async {
      await tester.tapAt(at, buttons: kSecondaryButton);
    });
    await settle();

    expect(find.text(l10n('item_select_all')), findsOneWidget);
    expect(find.text(l10n('item_save_all')), findsOneWidget);
    // A plain-text file has no folds.
    expect(find.text(l10n('item_fold')), findsNothing);
    // Only the separator between the two groups survives.
    expect(find.byType(PopupMenuDivider), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text(l10n('item_save_all')));
    });
    await settle();
    expect(shellActions, ['file.saveAll']);
  });
}
