// Regression test for the menubar label color: it must follow the surrounding foreground color,
// not a hard-coded white (which was invisible on the light theme's AppBar).

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/menu/json_menu_bar.dart';
import 'package:madedit2/menu/menu_bar_keys.dart';

final _menus = MenuNode.parseConfig(const {
  'menus': [
    {
      'labelKey': 'menu_file',
      'submenu': [
        {'labelKey': 'item_open', 'action': 'file.open'},
      ],
    },
  ],
});

Future<void> _pump(
  WidgetTester tester, {
  Color? topLevelColor,
  required Color appBarFg,
  List<MenuNode>? menus,
  Widget? body,
  Locale? locale,
  void Function(String action)? onAction,
  MenuController? firstMenuController,
  FocusNode? firstMenuFocusNode,
}) async {
  // runAsync: AppLocalizations.delegate loads the .arb files with real I/O, which the fake async
  // of a plain pump() never lets finish — Localizations then renders nothing at all.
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
        theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
        home: Scaffold(
          appBar: AppBar(
            foregroundColor: appBarFg,
            title: JsonMenuBar(
              menus: menus ?? _menus,
              onAction: onAction ?? (_) {},
              topLevelColor: topLevelColor,
              firstMenuController: firstMenuController,
              firstMenuFocusNode: firstMenuFocusNode,
            ),
          ),
          body: body,
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

/// Color of the top-level menu label (whatever the localized text ended up being).
Color? _labelColor(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(find.descendant(of: find.byType(JsonMenuBar), matching: find.byType(Text)))
      .toList();
  return texts.first.style?.color;
}

void main() {
  testWidgets('the passed-in color is applied to top-level menu titles', (tester) async {
    await _pump(tester, topLevelColor: const Color(0xFF1F1F1F), appBarFg: Colors.black);
    expect(_labelColor(tester), const Color(0xFF1F1F1F));
  });

  testWidgets('without a color it is not hard-coded white', (tester) async {
    await _pump(tester, appBarFg: const Color(0xFF222222));
    final c = _labelColor(tester);
    expect(c, isNot(Colors.white));
    expect(c, isNot(const Color(0xFFFFFFFF)));
  });

  testWidgets('dynamic placeholder nodes get their content from dynamicChildren', (tester) async {
    final menus = MenuNode.parseConfig(const {
      'menus': [
        {'labelKey': 'menu_syntax', 'dynamic': 'syntax'},
      ],
    });
    // toJson keeps the dynamic id (the menu editor writes it back).
    expect(menus.single.toJson()['dynamic'], 'syntax');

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
          home: Scaffold(
            appBar: AppBar(
              title: JsonMenuBar(
                menus: menus,
                onAction: (_) {},
                dynamicChildren: (id) => [
                  MenuItemButton(
                    onPressed: () {},
                    child: Text('dyn-item-$id'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    await tester.tap(find.text('Syntax'));
    await tester.pumpAndSettle();
    expect(find.text('dyn-item-syntax'), findsOneWidget);
  });

  testWidgets('JSON icon becomes leadingIcon; unknown names are ignored', (tester) async {
    final menus = MenuNode.parseConfig(const {
      'menus': [
        {
          'labelKey': 'menu_file',
          'submenu': [
            {'labelKey': 'item_save', 'action': 'file.save', 'icon': 'save'},
            {'labelKey': 'item_open', 'action': 'file.open', 'icon': 'no_such_icon'},
          ],
        },
      ],
    });
    await _pump(tester, appBarFg: Colors.black, menus: menus);

    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.save), findsOneWidget);
    // The unknown icon name renders nothing, but the item itself still shows.
    expect(find.text('Open…'), findsOneWidget);
  });

  test('acceleratedLabel: marks the letter where it occurs in the label, else appends a (&F) suffix', () {
    expect(JsonMenuBar.acceleratedLabel('File', 'F'), '&File');
    expect(JsonMenuBar.acceleratedLabel('Settings', 'T'), 'Se&ttings');
    expect(JsonMenuBar.acceleratedLabel('檔案', 'F'), '檔案(&F)');
    expect(JsonMenuBar.acceleratedLabel('ファイル', 'f'), 'ファイル(&F)');
    // A literal ampersand survives as an escaped pair and is never the marker.
    expect(JsonMenuBar.acceleratedLabel('A & B', 'B'), 'A && &B');
    expect(JsonMenuBar.acceleratedLabel('Run', ''), 'Run');
  });

  testWidgets('Windows: top-level menu shows the (F) suffix; holding Alt and pressing F opens it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      // Something must hold focus for the app-level shortcut registry to see
      // key events (the editor does in the real app).
      await _pump(
        tester,
        appBarFg: Colors.black,
        locale: const Locale('zh', 'TW'),
        body: const Focus(autofocus: true, child: SizedBox.expand()),
      );
      // Windows CJK convention: the letter is shown as a suffix all the time.
      expect(find.text('檔案(F)'), findsOneWidget);
      expect(find.text('開啟…'), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF, character: 'f');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('開啟…'), findsOneWidget, reason: 'Alt+F opens File');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('opening the first menu from the keyboard: after focus + open, ↓ Enter runs the first item', (tester) async {
    final ctl = MenuController();
    final focus = FocusNode(debugLabel: 'first menu');
    final fired = <String>[];
    await _pump(
      tester,
      appBarFg: Colors.black,
      body: const Focus(autofocus: true, child: SizedBox.expand()),
      onAction: fired.add,
      firstMenuController: ctl,
      firstMenuFocusNode: focus,
    );
    expect(find.text('Open…'), findsNothing);

    // What the shell does on F10 / Alt tap / ⌃F2.
    focus.requestFocus();
    ctl.open();
    await tester.pumpAndSettle();
    expect(find.text('Open…'), findsOneWidget);
    expect(ctl.isOpen, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(fired, ['file.open']);
    expect(ctl.isOpen, isFalse, reason: 'activating an item closes the menu');
    focus.dispose();
  });

  test('MenuBarKeys: lone Alt / F10 toggle, Alt+other key does not, mac only accepts ⌃F2', () {
    KeyDownEvent down(LogicalKeyboardKey k) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.altLeft,
      logicalKey: k,
      timeStamp: Duration.zero,
    );
    KeyUpEvent up(LogicalKeyboardKey k) => KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.altLeft,
      logicalKey: k,
      timeStamp: Duration.zero,
    );
    final win = MenuBarKeys(isMac: false);
    // Lone Alt: toggles on release.
    expect(win.toggles(down(LogicalKeyboardKey.altLeft)), isFalse);
    expect(win.toggles(up(LogicalKeyboardKey.altLeft)), isTrue);
    // Alt+F: the F cancels the tap.
    expect(win.toggles(down(LogicalKeyboardKey.altLeft)), isFalse);
    expect(win.toggles(down(LogicalKeyboardKey.keyF)), isFalse);
    expect(win.toggles(up(LogicalKeyboardKey.altLeft)), isFalse);
    // Alt+Tab: the window blurs; reset() drops the pending press so the
    // release arriving after refocus does nothing.
    expect(win.toggles(down(LogicalKeyboardKey.altLeft)), isFalse);
    win.reset();
    expect(win.toggles(up(LogicalKeyboardKey.altLeft)), isFalse);
    // F10 (no modifiers held in this headless test).
    expect(win.toggles(down(LogicalKeyboardKey.f10)), isTrue);
    expect(win.toggles(down(LogicalKeyboardKey.f2)), isFalse);

    final mac = MenuBarKeys(isMac: true);
    expect(mac.toggles(down(LogicalKeyboardKey.altLeft)), isFalse);
    expect(mac.toggles(up(LogicalKeyboardKey.altLeft)), isFalse);
    expect(mac.toggles(down(LogicalKeyboardKey.f10)), isFalse);
    // ⌃F2 needs Control held; without it F2 is nothing.
    expect(mac.toggles(down(LogicalKeyboardKey.f2)), isFalse);
  });

  testWidgets('macOS: no mnemonics, labels stay as-is', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await _pump(tester, appBarFg: Colors.black, locale: const Locale('zh', 'TW'));
      expect(find.text('檔案'), findsOneWidget);
      expect(find.text('檔案(F)'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
