// Standalone highlighted-HTML export (File -> Export as HTML...).
//
// Pure Dart (no Flutter dependency), so it can be tested headless with
// `dart run`: it turns the same per-line model the view and the print path
// use (lines + List<HlSpan> per line) into a self-contained HTML document.
// Colors are plain ARGB ints (from ThemeColors); this file decides the CSS.
//
// Output shape: one <pre> block, each line on one row. Highlight styles map
// to CSS classes (.kw, .str, ...) emitted from the caller's color map only
// for the style ids actually present. Line numbers are a separate
// user-select:none span so copying the code never drags them along.

import 'highlight.dart';

/// Highlight style id ([Hl]) -> CSS class name. Ids not listed here (Hl.none)
/// render as plain text.
const Map<int, String> hlStyleClass = {
  Hl.keyword: 'kw',
  Hl.string: 'str',
  Hl.comment: 'cmt',
  Hl.number: 'num',
  Hl.type: 'typ',
  Hl.function: 'fn',
  Hl.constant: 'con',
  Hl.property: 'prop',
  Hl.operator: 'op',
  Hl.punctuation: 'pun',
  Hl.heading: 'head',
  Hl.link: 'link',
  Hl.emphasis: 'em',
  Hl.strong: 'strong',
  Hl.raw: 'raw',
  Hl.diffAdd: 'add',
  Hl.diffDel: 'del',
};

/// Escape the three characters that are special in HTML text nodes.
String escapeHtml(String s) {
  if (!s.contains('&') && !s.contains('<') && !s.contains('>')) return s;
  final sb = StringBuffer();
  for (final r in s.runes) {
    switch (r) {
      case 0x26:
        sb.write('&amp;');
      case 0x3c:
        sb.write('&lt;');
      case 0x3e:
        sb.write('&gt;');
      default:
        sb.writeCharCode(r);
    }
  }
  return sb.toString();
}

/// ARGB int -> CSS color. Opaque colors use #rrggbb, colored alpha goes
/// through rgba() so browsers blend against the page background.
String cssColor(int argb) {
  final a = (argb >> 24) & 0xFF;
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  String h(int v) => v.toRadixString(16).padLeft(2, '0');
  if (a == 0xFF) return '#${h(r)}${h(g)}${h(b)}';
  return 'rgba($r,$g,$b,${(a / 255).toStringAsFixed(3)})';
}

/// CSS length without a trailing ".0" (font: 13px, not 13.0px).
String cssPx(double v) => v % 1 == 0 ? '${v.toInt()}px' : '${v}px';

/// One line of [text] wrapped in its highlight spans. Spans use in-line
/// UTF-16 indices, are assumed sorted and non-overlapping (the same contract
/// the viewport renderer relies on); they are clamped to the line length.
String _lineWithSpans(String text, List<HlSpan>? spans) {
  if (spans == null || spans.isEmpty) return escapeHtml(text);
  final sb = StringBuffer();
  var pos = 0;
  for (final s in spans) {
    if (s.end <= pos || s.start >= s.end) continue;
    final start = s.start.clamp(pos, text.length);
    final end = s.end.clamp(pos, text.length);
    if (start > pos) sb.write(escapeHtml(text.substring(pos, start)));
    final cls = hlStyleClass[s.style];
    final chunk = escapeHtml(text.substring(start, end));
    if (cls == null) {
      sb.write(chunk); // unknown style id: plain text
    } else {
      sb.write('<span class="$cls">$chunk</span>');
    }
    pos = end;
  }
  if (pos < text.length) sb.write(escapeHtml(text.substring(pos)));
  return sb.toString();
}

/// Builds a complete, self-contained HTML5 document (UTF-8, embedded CSS,
/// no external resources). [spans] is per-line highlight spans, parallel to
/// [lines] or null for plain text. [syntax] maps style ids to ARGB colors;
/// only classes actually used are emitted. [firstLine] is the 1-based line
/// number of lines[0] (selection exports start mid-file).
String buildHtmlDocument({
  required String title,
  required List<String> lines,
  List<List<HlSpan>>? spans,
  Map<int, int> syntax = const {},
  int bg = 0xFFFFFFFF,
  int fg = 0xFF000000,
  int gutterFg = 0xFF808080,
  String fontFamily = 'monospace',
  double fontPx = 14,
  int tabSize = 4,
  int firstLine = 1,
  bool lineNumbers = true,
  bool rtl = false,
}) {
  // Which classes this document actually needs: collect up front so the
  // stylesheet stays small (an all-comment file gets one rule, not 17).
  final used = <String>{};
  if (spans != null) {
    for (final lineSpans in spans) {
      for (final s in lineSpans) {
        final cls = hlStyleClass[s.style];
        if (cls != null) used.add(cls);
      }
    }
  }

  var maxNumber = firstLine;
  if (lineNumbers && lines.isNotEmpty) {
    maxNumber = firstLine + lines.length - 1;
  }
  final digits = lineNumbers ? '$maxNumber'.length : 0;

  final sb = StringBuffer();
  sb.write('<!DOCTYPE html>\n');
  sb.write('<html lang="en">\n<head>\n');
  sb.write('<meta charset="utf-8">\n');
  sb.write('<title>${escapeHtml(title)}</title>\n');
  sb.write('<style>\n');
  sb.write('body{margin:16px}\n');
  sb.write('pre.code{margin:0;padding:8px 12px;background:${cssColor(bg)};'
      'color:${cssColor(fg)};'
      'font:${cssPx(fontPx)} "$fontFamily",monospace;line-height:1.4;'
      'tab-size:$tabSize;overflow-x:auto}\n');
  if (lineNumbers) {
    sb.write('span.ln{display:inline-block;user-select:none;'
        'text-align:right;width:${digits}ch;padding-right:2em;'
        'color:${cssColor(gutterFg)}}\n');
  }
  for (final entry in syntax.entries) {
    final cls = hlStyleClass[entry.key];
    if (cls == null || !used.contains(cls)) continue;
    sb.write('.$cls{color:${cssColor(entry.value)}}\n');
  }
  sb.write('</style>\n</head>\n');
  sb.write('<body>\n<!-- Generated by MadEdit2 -->\n');
  sb.write('<pre class="code"${rtl ? ' dir="rtl"' : ''}>');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) sb.write('\n');
    if (lineNumbers) {
      sb.write('<span class="ln">${firstLine + i}</span>');
    }
    sb.write(_lineWithSpans(lines[i], spans != null && i < spans.length ? spans[i] : null));
  }
  sb.write('</pre>\n</body>\n</html>\n');
  return sb.toString();
}
