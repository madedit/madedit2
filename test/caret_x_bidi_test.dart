// caretXInParagraph: the caret before logical index i sits on the edge of
// the glyph before it — an LTR glyph's right edge, an RTL glyph's left
// edge. So in a left-to-right line the caret x grows with the index, and
// in a right-to-left (Arabic) line it shrinks; a mixed line changes
// direction at the run boundary instead of jumping to the visual end.

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/editor_view.dart';

ui.Paragraph _para(String text) {
  final b = ui.ParagraphBuilder(
    ui.ParagraphStyle(textDirection: ui.TextDirection.ltr, fontSize: 20),
  )..addText(text);
  return b.build()..layout(const ui.ParagraphConstraints(width: 10000));
}

void main() {
  testWidgets('LTR line: caret x increases with index, 0 at the far left', (tester) async {
    final p = _para('abc');
    final xs = [for (var i = 0; i <= 3; i++) caretXInParagraph(p, i)];
    expect(xs.first, 0);
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], greaterThan(xs[i - 1]), reason: 'index $i');
    }
    expect(xs.last, closeTo(p.maxIntrinsicWidth, 0.5));
  });

  testWidgets('RTL line (Arabic): caret x decreases with index, 0 at the far right, end at the far left', (tester) async {
    final p = _para('ابج'); // ا ب ج
    final xs = [for (var i = 0; i <= 3; i++) caretXInParagraph(p, i)];
    expect(xs.first, closeTo(p.maxIntrinsicWidth, 0.5), reason: 'before the first letter = visual right');
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], lessThan(xs[i - 1]), reason: 'index $i');
    }
    expect(xs.last, closeTo(0, 0.5));
  });

  testWidgets('mixed: LTR run increases, RTL run decreases, direction flips at the run boundary', (tester) async {
    final p = _para('abاب'); // a b ا ب  → visually: a b ب ا
    final xs = [for (var i = 0; i <= 4; i++) caretXInParagraph(p, i)];
    final w = xs[1] - xs[0]; // one glyph (the test font is monospace)
    expect(xs[1], greaterThan(xs[0]));
    expect(xs[2], closeTo(2 * w, 0.5), reason: 'after b: end of the LTR run');
    // The Arabic run occupies [2w, 4w) with ا on the RIGHT half. After typing
    // ا (index 3) the caret is on ا's left edge = 3w; after ب (index 4) on
    // ب's left edge = 2w — inside the run the caret walks leftward, and the
    // first RTL letter lands to the right of the boundary, as in VS Code.
    expect(xs[3], closeTo(3 * w, 0.5), reason: 'after ا');
    expect(xs[4], closeTo(2 * w, 0.5), reason: 'after ب');
  });
}
