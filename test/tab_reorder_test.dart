// Tab drag reorder: dragging one tab title onto another in the same tab
// group inserts it before that tab (docking + tabbed_view drop-on-tab →
// Both directions are covered: docking's own index math is only
// right for rightward moves; the shell's _FixedDockingLayout corrects
// leftward ones.
//
// find.text(...).first: each tab now also carries an invisible zero-size
// Text (the overflow-menu name); the leading title comes first in the row.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/main.dart';

void main() {
  testWidgets('dragging a tab title onto another tab lands at that position', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_reorder');
      final sep = Platform.pathSeparator;
      final a = File('${tmp.path}${sep}aaa.txt')..writeAsStringSync('a\n');
      final b = File('${tmp.path}${sep}bbb.txt')..writeAsStringSync('b\n');
      final c = File('${tmp.path}${sep}ccc.txt')..writeAsStringSync('c\n');
      await tester.pumpWidget(MyApp(initialPaths: [a.path, b.path, c.path]));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    List<String> order() {
      final xs = {
        for (final n in ['aaa.txt', 'bbb.txt', 'ccc.txt'])
          n: tester.getCenter(find.text(n).first).dx,
      };
      final names = xs.keys.toList()..sort((p, q) => xs[p]!.compareTo(xs[q]!));
      return names;
    }

    Future<void> drag(String from, String to) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(from).first),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final target = tester.getCenter(find.text(to).first);
      final start = tester.getCenter(find.text(from).first);
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(Offset.lerp(start, target, i / 10)!);
        await tester.pump(const Duration(milliseconds: 30));
      }
      await gesture.up();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    expect(order(), ['aaa.txt', 'bbb.txt', 'ccc.txt']);

    // Leftwards: the third tab dropped on the second becomes the second
    // (this used to land first).
    await drag('ccc.txt', 'bbb.txt');
    expect(order(), [
      'aaa.txt',
      'ccc.txt',
      'bbb.txt',
    ], reason: 'third dropped on second → becomes second');

    // Leftwards onto the first: becomes first.
    await drag('bbb.txt', 'aaa.txt');
    expect(order(), [
      'bbb.txt',
      'aaa.txt',
      'ccc.txt',
    ], reason: 'dropped on first → becomes first');

    // Rightwards: dropping on a tab inserts before it, so the first tab
    // dropped on the third lands second.
    await drag('bbb.txt', 'ccc.txt');
    expect(order(), [
      'aaa.txt',
      'bbb.txt',
      'ccc.txt',
    ], reason: 'first dropped on third → inserted before it, becomes second');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 100));
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
