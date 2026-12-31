// Tab switcher popup: the AppBar button lists every open pane with the
// active one checked; picking another entry makes that pane active (same
// selection path as alt+1..9, and the tab is scrolled into view by the
// docking layout).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/main.dart';

void main() {
  testWidgets('switcher popup activates the picked file and moves the check', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_switcher');
      final sep = Platform.pathSeparator;
      for (final n in ['aaa.txt', 'bbb.txt', 'ccc.txt']) {
        File('${tmp.path}$sep$n').writeAsStringSync('body of $n\n');
      }
      final paths = [
        for (final n in ['aaa.txt', 'bbb.txt', 'ccc.txt']) '${tmp.path}$sep$n',
      ];
      await tester.pumpWidget(MyApp(initialPaths: paths));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // The blinking caret never lets pumpAndSettle finish; step frames like
    // the other shell tests do.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> openPopup() async {
      await tester.tap(find.byIcon(Icons.view_headline_outlined));
      await settle();
    }

    // The popup lists all three panes: each name appears three times now
    // (tab strip leading title, the invisible overflow-menu text inside the
    // same tab, and the popup row).
    await openPopup();
    expect(find.text('bbb.txt'), findsNWidgets(3));

    // Pick the second pane (the overlay paints last).
    await tester.tap(find.text('bbb.txt').last);
    await settle();

    // Reopen: the active check must now sit on the picked entry.
    await openPopup();
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('bbb.txt'),
          matching: find.byType(PopupMenuItem<int>),
        ),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
  });
}
