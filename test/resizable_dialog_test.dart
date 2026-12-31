// ResizableDialogBox: dragging the corner grip resizes the box, the size is
// clamped to its minimum, and it is remembered per id in AppSettings.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/resizable_dialog.dart';
import 'package:madedit2/settings/settings_paths.dart';

void main() {
  testWidgets('dragging the corner resizes, clamps to the minimum, and is remembered in settings', (tester) async {
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_resize');
      settingsDirOverride = tmp.path;
    });
    AppSettings.instance.dialogSizes = {};
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ResizableDialogBox(
              id: 'test-dialog',
              initialWidth: 300,
              initialHeight: 200,
              minWidth: 250,
              minHeight: 150,
              child: SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final box = find.byType(ResizableDialogBox);
    expect(tester.getSize(box), const Size(300, 200));

    // Drag the bottom-right corner grip outwards.
    var corner = tester.getBottomRight(box) - const Offset(2, 2);
    var g = await tester.startGesture(corner);
    await g.moveBy(const Offset(50, 40));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(tester.getSize(box), const Size(350, 240));
    expect(AppSettings.instance.dialogSize('test-dialog'), (350.0, 240.0));

    // Dragging far inwards stops at the minimum size.
    corner = tester.getBottomRight(box) - const Offset(2, 2);
    g = await tester.startGesture(corner);
    await g.moveBy(const Offset(-500, -500));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(tester.getSize(box), const Size(250, 150));

    // A remembered size is used when the same dialog opens again.
    await tester.pumpWidget(const SizedBox());
    // (above the default minHeight of 240, which would clamp it). Inside
    // runAsync so saveSoon's timer is a real one that the 600ms wait below
    // lets fire (a fake-zone timer left pending fails the test).
    await tester.runAsync(() async {
      AppSettings.instance.setDialogSize('test-dialog', 333, 260);
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ResizableDialogBox(
              id: 'test-dialog',
              initialWidth: 300,
              initialHeight: 200,
              child: SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ResizableDialogBox)), const Size(333, 260));

    // Content-sized box (no initialHeight): the height follows the child
    // until dragged, then cannot go below the content's height; only the
    // width is remembered (height stored as 0).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ResizableDialogBox(
              id: 'content-sized',
              initialWidth: 400, // above the default minWidth of 320
              child: SizedBox(height: 120),
            ),
          ),
        ),
      ),
    );
    final cs = find.byType(ResizableDialogBox);
    expect(tester.getSize(cs), const Size(400, 120));
    corner = tester.getBottomRight(cs) - const Offset(2, 2);
    g = await tester.startGesture(corner);
    await g.moveBy(const Offset(40, -60)); // shrinking below the content: no
    await tester.pump();
    expect(tester.getSize(cs), const Size(440, 120));
    // Taller than the content: yes. The clamped -60 above is not banked, so
    // this +90 counts in full (dragging past the floor and back never lags).
    await g.moveBy(const Offset(0, 90));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(tester.getSize(cs), const Size(440, 210));
    expect(AppSettings.instance.dialogSize('content-sized'), (440.0, 0.0));

    await tester.runAsync(() async {
      // Replace the drag's fake-zone saveSoon timer with a real one, then
      // let it fire.
      AppSettings.instance.setDialogSize('content-sized', 441, 0);
      await Future.delayed(const Duration(milliseconds: 600)); // saveSoon flush
      settingsDirOverride = null;
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
  });
}
