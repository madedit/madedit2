// Rendering benchmark: measures the cost of the paint hot path (building +
// laying out one ui.Paragraph per visible row, exactly like _buildLineStyledAt
// in editor_view_layout.dart), and how much a laid-out-paragraph cache saves.
//
// Skips itself in a normal `flutter test` run; enable with:
//   $env:RENDER_BENCH='1'; flutter test test/render_bench_test.dart
//
// The paragraph shaping/layout runs in native Skia, so these numbers are
// representative of release too (only the Dart-side run loop is JIT'd here).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const String _font = ''; // default test font; shaping cost is family-independent
const double _fontSize = 14;
const int _fg = 0xFFD4D4D4;
const double _layoutMaxW = 16777216; // 1 << 24, same as the editor

ui.TextStyle _ts(int argb) =>
    ui.TextStyle(color: ui.Color(argb), fontSize: _fontSize, fontFamily: _font);

ui.ParagraphStyle _style() => ui.ParagraphStyle(
  fontSize: _fontSize,
  fontFamily: _font,
  maxLines: 1,
  ellipsis: '',
  textDirection: ui.TextDirection.ltr,
  textAlign: ui.TextAlign.left,
);

// Mirrors _buildLineStyledAt: one colored run per span, laid out at [maxW].
ui.Paragraph buildLine(
  String text,
  List<(int, int, int)> spans,
  double maxW,
) {
  final pb = ui.ParagraphBuilder(_style());
  if (spans.isEmpty) {
    pb.pushStyle(_ts(_fg));
    pb.addText(text);
    pb.pop();
  } else {
    var pos = 0;
    for (final (a, b, c) in spans) {
      if (a > pos) {
        pb.pushStyle(_ts(_fg));
        pb.addText(text.substring(pos, a));
        pb.pop();
      }
      pb.pushStyle(_ts(c));
      pb.addText(text.substring(a, b));
      pb.pop();
      pos = b;
    }
    if (pos < text.length) {
      pb.pushStyle(_ts(_fg));
      pb.addText(text.substring(pos));
      pb.pop();
    }
  }
  return pb.build()..layout(ui.ParagraphConstraints(width: maxW));
}

// A realistic corpus: [n] unique lines, varied length, each split into
// [runs] highlight spans.
List<(String, List<(int, int, int)>)> corpus(int n, int runs) {
  final out = <(String, List<(int, int, int)>)>[];
  for (var i = 0; i < n; i++) {
    final len = 20 + (i * 7) % 140; // 20..160 chars
    final sb = StringBuffer('line $i ');
    while (sb.length < len) {
      sb.write('lorem-ipsum-dolor-sit-amet ');
    }
    final text = sb.toString();
    final spans = <(int, int, int)>[];
    final step = (text.length ~/ runs).clamp(1, text.length);
    for (var r = 0; r < runs; r++) {
      final a = r * step;
      final b = r == runs - 1 ? text.length : (r + 1) * step;
      if (b > a) spans.add((a, b, 0xFF569CD6 + r * 0x000010));
    }
    out.add((text, spans));
  }
  return out;
}

void main() {
  test('render bench', () {
    if (Platform.environment['RENDER_BENCH'] != '1') return;
    const visible = 40; // rows on screen
    const frames = 300; // simulated scroll frames

    final lines = corpus(visible + frames, 5);

    // 1) No cache: rebuild every visible row every frame (current behaviour).
    var builds = 0;
    var sw = Stopwatch()..start();
    for (var f = 0; f < frames; f++) {
      for (var i = 0; i < visible; i++) {
        final (t, s) = lines[f + i];
        buildLine(t, s, _layoutMaxW);
        builds++;
      }
    }
    sw.stop();
    final noCacheMs = sw.elapsedMicroseconds / 1000;

    // 2) Cache: reuse laid-out paragraphs; only newly-visible rows are built.
    final cache = <String, ui.Paragraph>{};
    var cacheBuilds = 0;
    sw = Stopwatch()..start();
    for (var f = 0; f < frames; f++) {
      for (var i = 0; i < visible; i++) {
        final (t, s) = lines[f + i];
        if (!cache.containsKey(t)) {
          cache[t] = buildLine(t, s, _layoutMaxW);
          cacheBuilds++;
        }
      }
    }
    sw.stop();
    final cacheMs = sw.elapsedMicroseconds / 1000;

    // 3) Layout width: 16M vs a tight viewport width.
    sw = Stopwatch()..start();
    for (var i = 0; i < visible; i++) {
      buildLine(lines[i].$1, lines[i].$2, _layoutMaxW);
    }
    sw.stop();
    final wideMs = sw.elapsedMicroseconds / 1000;
    sw = Stopwatch()..start();
    for (var i = 0; i < visible; i++) {
      buildLine(lines[i].$1, lines[i].$2, 1000);
    }
    sw.stop();
    final tightMs = sw.elapsedMicroseconds / 1000;

    // 4) Highlight run count: 1 vs 5 vs 20 spans per line.
    String per(String label, double ms, int b) =>
        '$label: ${ms.toStringAsFixed(1)}ms total, '
        '${(ms / frames).toStringAsFixed(2)}ms/frame, $b builds';

    final report = StringBuffer('\n=== render bench (visible=$visible, frames=$frames) ===\n');
    report.writeln(per('no cache (5 runs)', noCacheMs, builds));
    report.writeln(per('paragraph cache', cacheMs, cacheBuilds));
    report.writeln(
      '  speedup: ${(noCacheMs / cacheMs).toStringAsFixed(1)}x  '
      '(${builds} -> $cacheBuilds builds)',
    );
    report.writeln(
      'layout width @16M: ${wideMs.toStringAsFixed(2)}ms/40  '
      '@1000px: ${tightMs.toStringAsFixed(2)}ms/40  '
      '(ratio ${(wideMs / tightMs).toStringAsFixed(2)}x)',
    );
    for (final runs in [1, 5, 20]) {
      final c = corpus(visible, runs);
      sw = Stopwatch()..start();
      for (var f = 0; f < frames; f++) {
        for (var i = 0; i < visible; i++) {
          buildLine(c[i].$1, c[i].$2, _layoutMaxW);
        }
      }
      sw.stop();
      final ms = sw.elapsedMicroseconds / 1000;
      report.writeln(per('runs=$runs', ms, visible * frames));
    }
    // ignore: avoid_print
    print(report.toString());
  });
}
