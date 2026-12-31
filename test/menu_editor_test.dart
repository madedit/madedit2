// Menu editor dialog: moving items mutates the live draft (the shell renders
// the same tree = live preview), cut/paste moves across menus, and save
// writes settings/menus/main_menu.json.
//
// The sample tree uses labelKeys that exist in no .arb — tr() then returns
// the key itself, which keeps row labels unique (real keys like item_save
// would collide with the localized "Save" button).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/menu/json_menu_bar.dart';
import 'package:madedit2/menu/menu_editor_page.dart';
import 'package:madedit2/settings/settings_paths.dart';

List<MenuNode> _sampleDraft() => MenuNode.parseConfig(const {
  'menus': [
    {
      'labelKey': 'test_menu_a',
      'submenu': [
        {'labelKey': 'test_alpha', 'action': 'file.open'},
        {'labelKey': 'test_beta', 'action': 'file.save'},
      ],
    },
    {
      'labelKey': 'test_menu_b',
      'submenu': [
        {'labelKey': 'test_gamma', 'action': 'edit.copy'},
      ],
    },
  ],
});

Future<void> _pump(
  WidgetTester tester,
  List<MenuNode> draft, {
  List<MenuNode>? trash,
}) async {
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
        // Tooltips/buttons are l10n'd; pin zh_TW so the Chinese assertions hold.
        locale: const Locale('zh', 'TW'),
        home: Scaffold(
          body: MenuEditorDialog(
            draft: draft,
            trash: trash ?? <MenuNode>[],
            onChanged: () {},
          ),
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

/// The op button labelled [tooltip] on the row showing [label].
Finder _rowBtn(String label, String tooltip) => find
    .descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)),
      matching: find.byTooltip(tooltip),
    )
    .first;

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('madedit2_menu_editor');
    settingsDirOverride = tmp.path;
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('rows are colored by depth (top level primary, children default)', (tester) async {
    final draft = _sampleDraft();
    await _pump(tester, draft);

    final cs = Theme.of(tester.element(find.text('test_menu_a'))).colorScheme;
    expect(
      tester.widget<Text>(find.text('test_menu_a')).style?.color,
      cs.primary,
    );
    expect(
      tester.widget<Text>(find.text('test_alpha')).style?.color,
      isNot(cs.primary),
    );
  });

  testWidgets('move down changes the order within a level (draft updates live)', (tester) async {
    final draft = _sampleDraft();
    await _pump(tester, draft);

    await tester.tap(_rowBtn('test_alpha', '下移'));
    await tester.pumpAndSettle();

    expect(
      draft.first.children!.map((n) => n.labelKey).join(','),
      'test_beta,test_alpha',
    );
  });

  testWidgets('cut + paste moves across menus; save is disabled while cutting', (tester) async {
    final draft = _sampleDraft();
    await _pump(tester, draft);

    await tester.tap(_rowBtn('test_beta', '剪下（再到目的地按貼上）'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '儲存'))
          .onPressed,
      isNull,
    );

    await tester.tap(_rowBtn('test_gamma', '貼到此項之後'));
    await tester.pumpAndSettle();

    expect(draft[0].children!.map((n) => n.labelKey).join(','), 'test_alpha');
    expect(
      draft[1].children!.map((n) => n.labelKey).join(','),
      'test_gamma,test_beta',
    );
  });

  testWidgets('delete goes to the trash area and cut/paste restores it; separators just vanish', (tester) async {
    final draft = MenuNode.parseConfig(const {
      'menus': [
        {
          'labelKey': 'test_menu_a',
          'submenu': [
            {'labelKey': 'test_alpha', 'action': 'file.open'},
            {'type': 'separator'},
            {'labelKey': 'test_beta', 'action': 'file.save'},
          ],
        },
        {
          'labelKey': 'test_menu_b',
          'submenu': [
            {'labelKey': 'test_gamma', 'action': 'edit.copy'},
          ],
        },
      ],
    });
    await _pump(tester, draft);

    // Deleting a separator: gone for good, no trash area appears.
    await tester.tap(_rowBtn('── 分隔線 ──', '刪除（移到下方的已刪除區）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已刪除（'), findsNothing);

    // Deleting an item: it moves to the trash area (label still on screen).
    await tester.tap(_rowBtn('test_beta', '刪除（移到下方的已刪除區）'));
    await tester.pumpAndSettle();
    expect(
      draft.first.children!.map((n) => n.labelKey).join(','),
      'test_alpha',
    );
    expect(find.textContaining('已刪除（'), findsOneWidget);
    expect(find.text('test_beta'), findsOneWidget);

    // Cut from the trash, paste back into another menu → restored.
    await tester.tap(_rowBtn('test_beta', '剪下（貼回選單即還原）'));
    await tester.pumpAndSettle();
    await tester.tap(_rowBtn('test_gamma', '貼到此項之後'));
    await tester.pumpAndSettle();
    expect(
      draft[1].children!.map((n) => n.labelKey).join(','),
      'test_gamma,test_beta',
    );
    expect(find.textContaining('已刪除（'), findsNothing);
  });

  testWidgets('the trash area is saved into the deleted field and read back on reopen', (tester) async {
    final draft = _sampleDraft();
    await _pump(tester, draft);

    await tester.tap(_rowBtn('test_beta', '刪除（移到下方的已刪除區）'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    final f = File(settingsPath('menus/main_menu.json'));
    var raw = '';
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      if (f.existsSync()) {
        raw = f.readAsStringSync();
        if (raw.trim().endsWith('}')) break;
      }
    }
    final json = (jsonDecode(raw) as Map).cast<String, dynamic>();
    final deleted = MenuNode.parseDeleted(json);
    expect(deleted.single.labelKey, 'test_beta');

    // Reopen the editor with the loaded deleted list → shown in the trash
    // area, ready to restore. Tear the old tree down first: Save popped the
    // root route, and pumping the same MaterialApp would reuse that Navigator
    // (empty stack → renders nothing).
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, MenuNode.parseConfig(json), trash: deleted);
    expect(find.textContaining('已刪除（'), findsOneWidget);
    expect(find.text('test_beta'), findsOneWidget);
  });

  testWidgets('toolbar mode: delete returns the item to the unused area, not the trash', (tester) async {
    final draft = MenuNode.parseNodes(const [
      {'labelKey': 'test_alpha', 'action': 'file.open'},
    ]);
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
            body: MenuEditorDialog(
              draft: draft,
              trash: <MenuNode>[],
              onChanged: () {},
              titleKey: 'tb_title',
              saveRel: 'toolbar.json',
              defaultAsset: 'assets/toolbar.json',
              rootKey: 'items',
              allowRootSeparator: true,
              unusedSource: MenuNode.parseConfig(const {
                'menus': [
                  {
                    'labelKey': 'test_menu_a',
                    'submenu': [
                      {'labelKey': 'test_alpha', 'action': 'file.open'},
                    ],
                  },
                ],
              }),
            ),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('未使用（'), findsNothing); // alpha in use
    await tester.tap(_rowBtn('test_alpha', '刪除（回到未使用區）'));
    await tester.pumpAndSettle();

    expect(draft, isEmpty);
    expect(find.textContaining('已刪除（'), findsNothing); // no trash area
    expect(find.textContaining('未使用（'), findsOneWidget);
    expect(find.text('test_alpha'), findsOneWidget);
  });

  testWidgets('toolbar mode: separators allowed at the root; save writes toolbar.json items', (tester) async {
    final draft = MenuNode.parseNodes(const [
      {'labelKey': 'test_alpha', 'action': 'file.open', 'icon': 'folder_open'},
      {'labelKey': 'test_beta', 'action': 'file.save'},
    ]);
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
            body: MenuEditorDialog(
              draft: draft,
              trash: <MenuNode>[],
              onChanged: () {},
              titleKey: 'tb_title',
              saveRel: 'toolbar.json',
              defaultAsset: 'assets/toolbar.json',
              rootKey: 'items',
              allowRootSeparator: true,
              // The menu tree feeds the "unused" area: test_delta is not on
              // the toolbar yet.
              unusedSource: MenuNode.parseConfig(const {
                'menus': [
                  {
                    'labelKey': 'test_menu_a',
                    'submenu': [
                      {'labelKey': 'test_alpha', 'action': 'file.open'},
                      {'labelKey': 'test_delta', 'action': 'edit.undo'},
                    ],
                  },
                ],
              }),
            ),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.text('工具列編輯器'), findsOneWidget);
    // Unused area: only test_delta (test_alpha is already on the toolbar).
    expect(find.textContaining('未使用（'), findsOneWidget);
    expect(find.text('test_delta'), findsOneWidget);
    await tester.tap(_rowBtn('test_delta', '加到工具列末端'));
    await tester.pumpAndSettle();
    expect(draft.last.action, 'edit.undo');
    expect(find.textContaining('未使用（'), findsNothing); // now in use

    // Flat list: the separator button works at depth 0 here.
    await tester.tap(_rowBtn('test_alpha', '在此項之後加分隔線'));
    await tester.pumpAndSettle();
    expect(draft[1].isSeparator, true);

    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    final f = File(settingsPath('toolbar.json'));
    var raw = '';
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      if (f.existsSync()) {
        raw = f.readAsStringSync();
        if (raw.trim().endsWith('}')) break;
      }
    }
    final json = (jsonDecode(raw) as Map).cast<String, dynamic>();
    final items = MenuNode.parseNodes(json['items']);
    expect(
      items.map((n) => n.isSeparator ? '|' : n.labelKey).join(','),
      'test_alpha,|,test_beta,test_delta',
    );
  });

  testWidgets('save writes settings/menus/main_menu.json', (tester) async {
    final draft = _sampleDraft();
    await _pump(tester, draft);

    await tester.tap(_rowBtn('test_alpha', '下移'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    // The fire-and-forget write's continuations are fake-zone microtasks:
    // each await needs a pump to advance, and the I/O itself a runAsync
    // window — interleave both until the file lands.
    final f = File(settingsPath('menus/main_menu.json'));
    var raw = '';
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 100)),
      );
      if (f.existsSync()) {
        raw = f.readAsStringSync();
        if (raw.trim().endsWith('}')) break; // fully written
      }
    }
    final json = jsonDecode(raw) as Map;
    final fileMenu = ((json['menus'] as List).first as Map)['submenu'] as List;
    expect(
      fileMenu.map((e) => (e as Map)['labelKey']).join(','),
      'test_beta,test_alpha',
    );
  });
}
