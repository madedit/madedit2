// File -> Export as HTML... : options dialog, data gathering, and save.
//
// The dialog and the pipeline mirror the print path (print_page.dart): read
// the decoded text (whole file or selection), split into lines, ask the
// active highlighter for per-line spans, then hand everything to the pure
// builder in export_html.dart and write the result atomically as UTF-8.

import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../util/atomic_file.dart';
import '../util/mac_files.dart';
import 'editor_theme.dart';
import 'editor_view.dart';
import 'export_html.dart';
import 'print_pdf.dart' show printMaxBytes;
import '../settings/resizable_dialog.dart';

/// Dialog result; defaults match what the dialog shows.
class HtmlExportOptions {
  bool selectionOnly = false;
  bool lineNumbers = true;
  bool syntaxColors = true;

  /// 'current' | 'light' | 'dark': which of the two saved color sets to
  /// export with. 'current' follows the editor's active theme.
  String themeChoice = 'current';
}

/// Options dialog -> save-file dialog -> write. No-op without a document.
Future<void> showExportHtmlDialog(
  BuildContext context,
  EditorController controller,
) async {
  final l10n = AppLocalizations.of(context);
  if (!controller.hasDoc) return;
  final sel = controller.selection;
  final o = HtmlExportOptions()..selectionOnly = sel != null;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) => AlertDialog(
        title: Text(l10n.tr('export_html_title')),
        content: ResizableDialogBox(
          id: 'export_html',
          initialWidth: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sel != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: o.selectionOnly,
                  onChanged: (v) =>
                      setDlg(() => o.selectionOnly = v ?? false),
                  title: Text(l10n.tr('print_selection_only')),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: o.lineNumbers,
                onChanged: (v) => setDlg(() => o.lineNumbers = v ?? true),
                title: Text(l10n.tr('print_line_numbers')),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: o.syntaxColors,
                onChanged: (v) => setDlg(() => o.syntaxColors = v ?? true),
                title: Text(l10n.tr('print_syntax_colors')),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Text(l10n.tr('export_html_theme')),
                    const Spacer(),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'current',
                          label: Text(l10n.tr('export_html_theme_current')),
                        ),
                        ButtonSegment(
                          value: 'light',
                          label: Text(l10n.tr('export_html_theme_light')),
                        ),
                        ButtonSegment(
                          value: 'dark',
                          label: Text(l10n.tr('export_html_theme_dark')),
                        ),
                      ],
                      selected: {o.themeChoice},
                      onSelectionChanged: (s) =>
                          setDlg(() => o.themeChoice = s.first),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.tr('common_cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.tr('export_html_export')),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;

  // Gather text + spans exactly like the print path.
  final int start, end;
  if (o.selectionOnly && sel != null) {
    (start, end) = sel;
  } else {
    start = 0;
    end = controller.documentLength;
  }
  if (end - start > printMaxBytes) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.trf('export_html_too_large', [
          printMaxBytes >> 20,
        ])),
      ),
    );
    return;
  }
  final text = await controller.readDecoded(start, end - start);
  if (text == null || !context.mounted) return;
  final firstLine = await controller.lineOfOffset(start);
  if (!context.mounted) return;
  var lines = text.split('\n');
  if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
  lines = [
    for (final l in lines) l.endsWith('\r') ? l.substring(0, l.length - 1) : l,
  ];
  final spans = o.syntaxColors ? controller.highlightLines(lines) : null;

  // Color set: the two saved sets, 'current' = the one in effect.
  final settings = AppSettings.instance;
  final theme = switch (o.themeChoice) {
    'light' => settings.light,
    'dark' => settings.dark,
    _ => settings.theme,
  };

  // Suggested file name: the whole file name plus .html (main.c.html), not
  // the extension swapped — it keeps the source language visible and never
  // suggests overwriting an existing main.html or the source file itself.
  final raw = controller.name ?? l10n.tr('common_untitled');
  final base = raw.split(RegExp(r'[/\\]')).last;
  final suggested = '$base.html';

  final picked = await MacFiles.saveFile(
    dialogTitle: l10n.tr('export_html_title'),
    fileName: suggested,
  );
  if (picked == null || !context.mounted) return;
  var path = picked.path;
  if (!path.toLowerCase().endsWith('.html')) path = '$path.html';

  final html = buildHtmlDocument(
    title: controller.name ?? l10n.tr('common_untitled'),
    lines: lines,
    spans: spans,
    syntax: o.syntaxColors ? theme.syntax : const {},
    bg: theme.bg,
    fg: theme.fg,
    gutterFg: theme.gutterFg,
    fontFamily: editorMonoFont,
    fontPx: settings.fontSize,
    tabSize: settings.tabSize,
    firstLine: firstLine,
    lineNumbers: o.lineNumbers,
    rtl: controller.rtlLayout,
  );
  try {
    // .tmp + rename: never leave a half-written export behind (same rule as
    // editor saves).
    final tmp = '$path.tmp~';
    await File(tmp).writeAsString(html, flush: true);
    await atomicReplaceFile(tmp, path);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.trf('export_html_failed', [e.toString()]))),
      );
    }
    return;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.trf('export_html_saved', [path]))),
    );
  }
}
