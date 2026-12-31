// Basic smoke test: the app builds and the home page is the large-file editor.

import 'package:flutter_test/flutter_test.dart';

import 'package:madedit2/main.dart';
import 'package:madedit2/editor/large_file_view.dart';

void main() {
  testWidgets('App builds with the large-file editor as home', (
    WidgetTester tester,
  ) async {
    // runAsync: AppLocalizations.delegate reads the .arb with real I/O, which a plain
    // pump's fake async never completes; Localizations then renders nothing at all
    // (and home cannot be found).
    await tester.runAsync(() async {
      await tester.pumpWidget(const MyApp());
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.byType(LargeFileEditorPage), findsOneWidget);
  });
}
