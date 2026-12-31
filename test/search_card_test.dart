// SearchCard: the floating find/replace card. It opens at the remembered
// pane-relative position (default: top-right), dragging the header strip
// moves it and persists the spot in AppSettings, positions outside the pane
// are clamped back in, and the widget only routes actions to its host.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/search_card.dart';
import 'package:madedit2/l10n/app_localizations.dart';
import 'package:madedit2/settings/app_settings.dart';
import 'package:madedit2/settings/settings_paths.dart';

// Minimal host: records the calls the card makes, so the wiring can be
// checked without a document or the editor view.
class _FakeHost implements SearchCardHost {
  final calls = <String>[];

  @override
  final l10n = AppLocalizations(const Locale('en'), {});
  @override
  final searchCtl = TextEditingController();
  @override
  final replaceCtl = TextEditingController();
  @override
  final searchFocus = FocusNode();
  @override
  final replaceFocus = FocusNode();

  @override
  bool regex = false;
  @override
  bool caseSensitive = false;
  @override
  bool wholeWord = false;
  @override
  bool inSel = false;
  @override
  bool hex = false;
  @override
  bool hexMode = false;
  @override
  bool searching = false;
  @override
  bool replaceOpen = false;

  @override
  void toggleRegex() => calls.add('regex');
  @override
  void toggleCase() => calls.add('case');
  @override
  void toggleWord() => calls.add('word');
  @override
  void toggleInSel() => calls.add('inSel');
  @override
  void toggleHex() => calls.add('hex');
  @override
  void findNext() => calls.add('next');
  @override
  void findPrev() => calls.add('prev');
  @override
  void closeSearch() => calls.add('close');
  @override
  void replaceCurrent() => calls.add('replace');
  @override
  void replaceAll() => calls.add('replaceAll');
  @override
  void searchSubmitted() => calls.add('submitted');
  @override
  void replaceSubmitted() => calls.add('replaced');
}

void _disposeHost(_FakeHost host) {
  host.searchCtl.dispose();
  host.replaceCtl.dispose();
  host.searchFocus.dispose();
  host.replaceFocus.dispose();
}

// The card container: the outermost Container under SearchCard (the drag
// handle, rows and toggles are all descendants of it).
Finder _card() => find
    .descendant(of: find.byType(SearchCard), matching: find.byType(Container))
    .first;

void main() {
  test('the card position survives a settings JSON round-trip', () {
    final tmp = Directory.systemTemp.createTempSync('madedit2_sc_settings');
    settingsDirOverride = tmp.path;
    try {
      AppSettings.instance.searchCardPos = (10.5, 20.25);
      final json = AppSettings.instance.toJson();
      AppSettings.instance.searchCardPos = null;
      AppSettings.instance.applyJson(json);
      expect(AppSettings.instance.searchCardPos, (10.5, 20.25));

      // Malformed or negative values fall back to null: the card then opens
      // at its default spot.
      for (final bad in <Object?>[
        ['x', 2],
        [5, -1],
        [5],
      ]) {
        AppSettings.instance.applyJson({
          'search': {'cardPos': bad},
        });
        expect(AppSettings.instance.searchCardPos, isNull);
      }
    } finally {
      AppSettings.instance.searchCardPos = null;
      settingsDirOverride = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  testWidgets(
    'drag moves the card, the spot is remembered, and it clamps inside the pane',
    (tester) async {
      late Directory tmp;
      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp('madedit2_searchcard');
        settingsDirOverride = tmp.path;
      });
      final host = _FakeHost();
      addTearDown(() => _disposeHost(host));
      AppSettings.instance.searchCardPos = null;
      // The default test surface is 800x600; the card fills it as a pane.
      // Mirror the real editor layout: the card stacks over a viewport that
      // carries its own scroll-pan handler.
      final viewportPans = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (_) => viewportPans.add(1),
                  child: const SizedBox.expand(),
                ),
                Positioned.fill(child: SearchCard(host: host)),
              ],
            ),
          ),
        ),
      );
      await tester.pump(); // let the post-frame measurement settle

      // Default spot: top-right, 12px from the edges, 460px wide.
      expect(tester.getTopLeft(_card()), const Offset(328, 12));

      // Drag the header strip in many small events (like a real mouse drag):
      // the card must follow the cumulative pointer movement. (The old code
      // used base + d.delta, but DragUpdateDetails.delta is per-event, so the
      // card stayed pinned near its start on multi-event drags.)
      var g = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle)),
      );
      for (final step in const [
        Offset(-25, 12),
        Offset(-25, 12),
        Offset(-25, 13),
        Offset(-25, 13),
      ]) {
        await g.moveBy(step);
        await tester.pump();
      }
      await g.up();
      await tester.pump();
      expect(tester.getTopLeft(_card()), const Offset(228, 62));
      expect(AppSettings.instance.searchCardPos, (228.0, 62.0));
      // The opaque handle kept the viewport out of the hit path.
      expect(viewportPans, isEmpty);

      // A far-out drag clamps back inside the pane (X exactly: 800 - 460).
      final h = tester.getSize(_card()).height;
      g = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle)),
      );
      await g.moveBy(const Offset(2000, 2000));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(AppSettings.instance.searchCardPos, (340.0, 600.0 - h));
      expect(tester.getTopLeft(_card()), Offset(340.0, 600.0 - h));

      // Dragging on empty pane area still reaches the viewport below.
      g = await tester.startGesture(const Offset(100, 300));
      await g.moveBy(const Offset(0, 20));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(viewportPans, isNotEmpty);

      // Reopening the card starts at the remembered spot.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SearchCard(host: host)),
        ),
      );
      await tester.pump();
      expect(tester.getTopLeft(_card()), Offset(340.0, 600.0 - h));

      await tester.runAsync(() async {
        // Replace the drag's fake-zone saveSoon timer with a real one, then
        // let it fire (a fake-zone timer left pending fails the test).
        AppSettings.instance.setSearchCardPos(341, 601);
        await Future.delayed(
          const Duration(milliseconds: 600),
        ); // saveSoon flush
        AppSettings.instance.searchCardPos = null;
        settingsDirOverride = null;
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      });
    },
  );

  testWidgets('the card routes its actions to the host', (tester) async {
    final host = _FakeHost();
    addTearDown(() => _disposeHost(host));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SearchCard(host: host)),
      ),
    );
    await tester.pump();

    // The regex toggle and the close button call through to the host.
    await tester.tap(find.text('.*'));
    await tester.pump();
    expect(host.calls, ['regex']);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(host.calls, ['regex', 'close']);

    // Esc from inside the find field closes through the host as well.
    host.calls.clear();
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(host.calls, ['close']);
  });
}
