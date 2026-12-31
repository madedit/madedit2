// A new file must land in the FOCUSED tab group: after splitting the active
// tab into a right-hand group (View > Split Editor Right), File > New's
// untitled tab belongs to that right group (was: always the first group
// found by layout traversal, i.e. the left one).
//
// Mount timing follows external_change_test: everything real-time (pumpWidget
// + delays + pump()) inside one runAsync block, or the shell never finishes
// loading its panes.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/main.dart';

void main() {
  testWidgets('new file follows the focused split', (tester) async {
    // 1200 is deliberate: at that width the menu-title row used to overflow
    // the AppBar (RenderFlex exception); it must now scale down instead.
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_splittest');
      final sep = Platform.pathSeparator;
      File('${tmp.path}${sep}a.txt').writeAsStringSync('left\n');
      File('${tmp.path}${sep}b.txt').writeAsStringSync('right\n');
      await tester.pumpWidget(
        MyApp(
          initialPaths: ['${tmp.path}${sep}a.txt', '${tmp.path}${sep}b.txt'],
        ),
      );
      for (var i = 0; i < 12; i++) {
        await Future.delayed(const Duration(milliseconds: 150));
        await tester.pump();
      }
    });

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    bool anyOnRight(String text) {
      final f = find.text(text);
      for (var i = 0; i < f.evaluate().length; i++) {
        final c = tester.getCenter(f.at(i));
        if (c.dx > 600 && c.dy < 120) return true;
      }
      return false;
    }

    // Single strip: both titles on the left half.
    expect(anyOnRight('b.txt'), isFalse);

    // Split the active tab (b) right via the real menu path (same
    // _onMenuAction the user's click takes).
    await tester.tap(find.text('View'));
    await settle();
    await tester.tap(find.text('Split Editor Right').last);
    await settle();
    expect(anyOnRight('b.txt'), isTrue); // split happened: b is the right group

    // File > New: the untitled must join the focused (right) group.
    await tester.tap(find.text('File'));
    await settle();
    await tester.tap(find.text('New').last);
    await settle();

    expect(
      anyOnRight('Untitled'),
      isTrue,
      reason: 'new untitled tab should be in the right-hand group',
    );
  });
}
