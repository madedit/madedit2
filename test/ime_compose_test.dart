// Text-mode IME: the delta sequence the Windows engine produces for a
// Microsoft Bopomofo composition (ㄇ ㄧ → 咪) must leave exactly 咪 in the
// document. The engine reports a *collapsed* composing range at
// compose-begin and again at compose-commit while the IME may still be
// composing; treating either as "final text" (and resetting the platform
// editing state there) ended the composition in the engine's model, so the
// phonetic symbols themselves got inserted — the bug this guards.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';
import 'package:madedit2/l10n/app_localizations.dart';

void main() {
  testWidgets('Bopomofo composition: collapsed composing is not a commit; a partial commit inserts only the new part', (tester) async {
    final controller = EditorController();
    late Directory tmp;
    late File file;

    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('madedit2_ime');
      file = File('${tmp.path}${Platform.pathSeparator}i.txt');
      await file.writeAsString('');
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
    Future<void> settle() => tester.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await Future.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(controller.hasDoc, true);

    final client =
        tester.state(find.byType(EditorView)) as DeltaTextInputClient;
    Future<void> deliver(TextEditingDelta d) => tester.runAsync(() async {
      client.updateEditingValueWithDeltas([d]);
      await Future.delayed(const Duration(milliseconds: 150));
    });
    Future<String> text() async {
      String? t;
      await tester.runAsync(() async {
        t = await controller.readDecoded(0, controller.documentLength);
      });
      return t!;
    }

    // compose-begin: empty text, collapsed composing range (0,0).
    await deliver(
      const TextEditingDeltaNonTextUpdate(
        oldText: '',
        selection: TextSelection.collapsed(offset: 0),
        composing: TextRange(start: 0, end: 0),
      ),
    );
    await settle();
    expect(await text(), '', reason: 'compose-begin must not insert');

    // ㄇ, ㄇㄧ: composing text, shown as overlay only.
    await deliver(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'ㄇ',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await deliver(
      const TextEditingDeltaReplacement(
        oldText: 'ㄇ',
        replacedRange: TextRange(start: 0, end: 1),
        replacementText: 'ㄇㄧ',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await settle();
    expect(await text(), '', reason: 'phonetic symbols stay in the overlay');

    // Tone key: the IME converts the syllable, still composing.
    await deliver(
      const TextEditingDeltaReplacement(
        oldText: 'ㄇㄧ',
        replacedRange: TextRange(start: 0, end: 2),
        replacementText: '咪',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    // compose-commit: range collapses at the end but is still reported.
    await deliver(
      const TextEditingDeltaNonTextUpdate(
        oldText: '咪',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 1, end: 1),
      ),
    );
    await settle();
    expect(await text(), '咪');

    // The IME goes on composing the next syllable behind the commit …
    await deliver(
      const TextEditingDeltaInsertion(
        oldText: '咪',
        textInserted: 'ㄏ',
        insertionOffset: 1,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 1, end: 2),
      ),
    );
    await deliver(
      const TextEditingDeltaReplacement(
        oldText: '咪ㄏ',
        replacedRange: TextRange(start: 1, end: 2),
        replacementText: '好',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 1, end: 2),
      ),
    );
    await settle();
    expect(await text(), '咪', reason: 'nothing new committed yet');
    // … and ends the whole composition: only the new part is inserted.
    await deliver(
      const TextEditingDeltaNonTextUpdate(
        oldText: '咪好',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      ),
    );
    await settle();
    expect(await text(), '咪好');

    // Plain typing afterwards starts from a clean baseline.
    await deliver(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'a',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await settle();
    expect(await text(), '咪好a');

    // GTK/ibus (libchewing): one commit arrives as a text insertion followed
    // by two non-text updates that still carry the committed text as their
    // base — they must not insert it again (bug: ㄨ → three 烏).
    await deliver(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: '烏',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await deliver(
      const TextEditingDeltaNonTextUpdate(
        oldText: '烏',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await deliver(
      const TextEditingDeltaNonTextUpdate(
        oldText: '烏',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await settle();
    expect(await text(), '咪好a烏');

    // A second commit computed against the not-yet-cleared text inserts only
    // the new character.
    await deliver(
      const TextEditingDeltaInsertion(
        oldText: '烏',
        textInserted: '龜',
        insertionOffset: 1,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      ),
    );
    await settle();
    expect(await text(), '咪好a烏龜');

    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future.delayed(const Duration(milliseconds: 200));
      await tmp.delete(recursive: true);
    });
  });
}
