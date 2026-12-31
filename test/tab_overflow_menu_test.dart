// Fork behaviour (third-party/tabbed_view/FORK.md): the triangle button that
// appears when the tabs strip overflows must list ALL tabs (selected one
// prefixed with a check), and picking an entry must switch to that tab.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/main.dart';

void main() {
  testWidgets('overflow triangle lists all tabs and switches', (tester) async {
    tester.view.physicalSize = const Size(560, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final names = [
      for (var i = 0; i < 16; i++) '${String.fromCharCode(97 + i)}.txt',
    ];
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_overflow');
      final sep = Platform.pathSeparator;
      for (final n in names) {
        File('${tmp.path}$sep$n').writeAsStringSync('body $n\n');
      }
      await tester.pumpWidget(
        MyApp(initialPaths: [for (final n in names) '${tmp.path}$sep$n']),
      );
      await Future.delayed(const Duration(milliseconds: 600));
    });
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // Enough tabs are hidden at this width that the triangle shows up.
    final triangle = find.byIcon(Icons.arrow_drop_down);
    expect(triangle, findsOneWidget);
    await tester.tap(triangle);
    await settle();

    // Every tab has a menu row: hidden tabs contribute only the row,
    // visible ones also their two strip copies (leading title + invisible
    // overflow-menu text). Exactly one row carries the '✓ ' marker.
    var checked = 0;
    String? selected;
    for (final n in names) {
      final plain = find.text(n).evaluate().length;
      final marked = find.text('\u2713 $n').evaluate().length;
      checked += marked;
      if (marked > 0) selected = n;
      expect(plain + marked, greaterThanOrEqualTo(1), reason: n);
    }
    expect(checked, 1);

    // Pick another tab's row (a menu row paints after the strip copies).
    final target = names.firstWhere((n) => n != selected);
    await tester.tap(find.text(target).last);
    await settle();

    // Menu closes, selection moved: reopening marks the picked tab.
    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await settle();
    expect(find.text('\u2713 $target'), findsOneWidget);
  });
}
