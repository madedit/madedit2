// Keybinding engine headless test: load presets, feed key sequences, verify resolution.
//   dart run tool/keybinding_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:madedit2/editor/keybinding/commands.dart';
import 'package:madedit2/editor/keybinding/key_chord.dart';
import 'package:madedit2/editor/keybinding/keymap.dart';
import 'package:madedit2/editor/keybinding/resolver.dart';

var _pass = 0, _fail = 0;

void main() async {
  Future<Map<String, Object?>> fetch(String name) async {
    final f = File('assets/keymaps/$name.json');
    return (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>();
  }

  // ── default (non-modal) ──
  {
    final km = await loadKeymapByName('default', fetch);
    final r = Resolver(km, km.bindings);
    final ed = FakeEditor(r);
    expect('default down', feed(r, ed, ['down', 'pagedown', 'home']), [
      'caret.down#1',
      'caret.pageDown#1',
      'caret.lineStart#1',
    ]);
    expect('bookmark keys', feed(r, ed, ['ctrl+f2', 'f2', 'shift+f2']), [
      'bookmark.toggle#1',
      'bookmark.next#1',
      'bookmark.prev#1',
    ]);
  }

  // ── default chords (ctrl+k family) ──
  {
    final km = await loadKeymapByName('default', fetch);
    final r = Resolver(km, km.bindings);
    final ed = FakeEditor(r);
    expect('ctrl+up scrolls', feed(r, ed, ['ctrl+up']), ['view.lineUp#1']);
    // chord: ctrl+k alone -> nothing; then ctrl+w -> fires file.closeAll
    expect('chord prefix does not fire', feed(r, ed, ['ctrl+k']), <String>[]);
    expect('chord completes', feed(r, ed, ['ctrl+w']), ['file.closeAll#1']);
    // Platform pairs: only one half of alt+right survives per platform.
    String? cmdOf(List<KeyBinding> bs, String key) {
      final hits = bs.where((b) => b.chords.length == 1 && b.chords.first.toString() == key).toList();
      return hits.length == 1 ? hits.first.command : 'x${hits.length}';
    }
    final win = activeOnPlatform(km.bindings, 'windows');
    final mac = activeOnPlatform(km.bindings, 'macos');
    expect('windows alt+right is only nav.forward', cmdOf(win, 'alt+right'), 'nav.forward');
    expect('macos alt+right is only caret.wordRight', cmdOf(mac, 'alt+right'), 'caret.wordRight');
    expect('unconditional bindings on both platforms', cmdOf(win, 'ctrl+f') == 'search.find' && cmdOf(mac, 'ctrl+f') == 'search.find', true);
  }

  // ── vim (modal + count + chord + shift + mode switching) ──
  {
    final km = await loadKeymapByName('vim', fetch);
    final r = Resolver(km, km.bindings);
    final ed = FakeEditor(r);
    expect('vim j', feed(r, ed, ['j']), ['caret.down#1']);
    expect('vim count 10j', feed(r, ed, ['1', '0', 'j']), ['caret.down#10']);
    expect('vim chord gg', feed(r, ed, ['g', 'g']), ['caret.docStart#1']);
    expect('vim shift G', feed(r, ed, ['G']), ['caret.docEnd#1']);
    expect('vim ctrl+d', feed(r, ed, ['ctrl+d']), ['view.halfPageDown#1']);
    // enter insert -> j is no longer a command (passes through); escape returns to normal
    expect('vim enters insert', feed(r, ed, ['i']), ['vim.enterInsert#1']);
    expect('vim insert does not consume j', feed(r, ed, ['j']), <String>[]);
    expect('vim escape returns to normal', feed(r, ed, ['escape']), [
      'vim.enterNormal#1',
    ]);
    expect('vim j works again in normal', feed(r, ed, ['j']), ['caret.down#1']);
    // g alone is a prefix -> nothing fires, and no fallback on timeout
    feed(r, ed, ['g']);
    final t = r.flushTimeout();
    expect('vim g timeout does not fire', t == null ? 'null' : t.command, 'null');
  }

  // ── when conditions ──
  {
    final km = Keymap.fromJson({
      'name': 't',
      'defaultMode': null,
      'bindings': [
        {'keys': 'ctrl+c', 'command': 'editor.copy', 'when': "hasSelection"},
      ],
    });
    final r = Resolver(km, km.bindings);
    final ed = FakeEditor(r);
    ed.context['hasSelection'] = false;
    expect('when false', feed(r, ed, ['ctrl+c']), <String>[]);
    ed.context['hasSelection'] = true;
    expect('when true', feed(r, ed, ['ctrl+c']), ['editor.copy#1']);
  }

  // ── user override / removal ──
  {
    final base = await loadKeymapByName('default', fetch);
    final user = [
      KeyBinding.fromJson({
        'keys': 'down',
        'command': '-caret.down',
      }), // removal (default currently binds caret.down)
      KeyBinding.fromJson({'keys': 'down', 'command': 'view.bottom'}), // rebind
    ];
    final eff = mergeBindings(base.bindings, user);
    final km = Keymap(name: 'merged', defaultMode: null, bindings: eff);
    final r = Resolver(km, km.bindings);
    final ed = FakeEditor(r);
    expect('user rebinds down -> bottom', feed(r, ed, ['down']), ['view.bottom#1']);
  }

  // macOS: keyboards that only send physical Control (PC keyboards / remappers) — keymap
  // ctrl resolves to ⌘ on mac, so without this fallback nothing would ever match.
  {
    final km = await loadKeymapByName('default', fetch, isMac: true);
    final r = Resolver(km, km.bindings, ctrlAsMeta: true);
    final ed = FakeEditor(r);
    expect('mac: physical ctrl+x falls back to ⌘X', feed(r, ed, ['control+x']), ['edit.cut#1']);
    expect('mac: physical ctrl+c falls back to ⌘C', feed(r, ed, ['control+c']), ['edit.copy#1']);

    final off = await loadKeymapByName('default', fetch, isMac: true);
    final r2 = Resolver(off, off.bindings); // fallback off
    expect('no action with fallback off', feed(r2, FakeEditor(r2), ['control+x']), <String>[]);

    // Bindings explicitly on physical control (vim's control+d) still win and are not remapped to ⌘.
    final vim = await loadKeymapByName('vim', fetch, isMac: true);
    final r3 = Resolver(vim, vim.bindings, ctrlAsMeta: true);
    expect('explicit control+d not overridden by fallback',
        feed(r3, FakeEditor(r3), ['control+d']), ['view.halfPageDown#1']);
  }

  // ── shortcut labels for menus / context menus (labelBindingFor) ──
  {
    final mac = await loadKeymapByName('default', fetch, isMac: true);
    final macActive = activeOnPlatform(mac.bindings, 'macos');
    // mac: labels use ⌘⌃ glyphs; non-mac: "Ctrl+...". Spelled out here so the test
    // does not change its answer depending on the platform it runs on.
    String label(
      List<KeyBinding> bs,
      String cmd, {
      String? mode,
      bool mac = false,
    }) {
      final b = labelBindingFor(bs, cmd, mode: mode);
      return b == null ? '' : chordsLabel(b.chords, mac: mac);
    }

    // Platform-specific bindings win over portable ones: mac labels doc start as ⌘↑, not ⌘↖.
    expect(
      'mac label: caret.docStart',
      label(macActive, 'caret.docStart', mac: true),
      '⌘↑',
    );
    expect('mac label: nav.back', label(macActive, 'nav.back', mac: true), '⌃-');

    final win = await loadKeymapByName('default', fetch);
    final winActive = activeOnPlatform(win.bindings, 'windows');
    expect(
      'win label: caret.docStart',
      label(winActive, 'caret.docStart'),
      'Ctrl+Home',
    );
    expect('win label: view.lineUp', label(winActive, 'view.lineUp'), 'Ctrl+Up');

    // Global wins over mode-specific: vim's undo label is Ctrl+Z, not normal mode's u.
    final vimKm = await loadKeymapByName('vim', fetch);
    final vimActive = activeOnPlatform(vimKm.bindings, 'windows');
    expect(
      'vim label: edit.undo takes global',
      label(vimActive, 'edit.undo', mode: 'normal'),
      'Ctrl+Z',
    );
    // Commands without a binding get no label.
    expect('unbound command has no label', label(winActive, 'vim.enterInsert'), '');
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
}

List<String> feed(Resolver r, FakeEditor ed, List<String> chords) {
  final fired = <String>[];
  for (final cs in chords) {
    final res = r.input(parseChord(cs), () => ed.context);
    if (res.kind == ResolveKind.fired) {
      fired.add('${res.command}#${res.count}');
      CommandRegistry.defaults().dispatch(
        res.command!,
        ed,
        res.args,
        res.count,
      );
    }
  }
  return fired;
}

void expect(String name, Object? actual, Object? expected) {
  final a = actual.toString();
  final e = expected.toString();
  if (a == e) {
    _pass++;
    stdout.writeln('  ✓ $name');
  } else {
    _fail++;
    stdout.writeln('  ✗ $name\n      expected $e\n      actual $a');
  }
}

class FakeEditor implements EditorActions {
  FakeEditor(this._resolver) {
    context['mode'] = _resolver.mode;
  }
  final Resolver _resolver;
  final Map<String, Object?> context = {};

  @override
  void scrollLines(int n) {}
  @override
  void scrollPages(int n) {}
  @override
  void scrollHalfPages(int n) {}
  @override
  void toTop() {}
  @override
  void toBottom() {}
  @override
  void gotoLine(int oneBased) {}
  @override
  void setMode(String mode) {
    _resolver.mode = mode; // mode switch affects subsequent resolution immediately
    context['mode'] = mode;
  }

  @override
  void caretHorizontal(int dir, int count, bool select) {}
  @override
  void caretVertical(int dir, int count, bool select) {}
  @override
  void caretLineEdge(int dir, bool select) {}
  @override
  void caretDocEdge(int dir, bool select) {}
  @override
  void caretPage(int dir, bool select) {}
  @override
  void copySelection() {}
  @override
  void pasteClipboard() {}
  @override
  void cutSelection() {}
  @override
  void selectAll() {}
  @override
  void openSearch() {}
  @override
  void openReplace() {}
  @override
  void findNext() {}
  @override
  void findPrev() {}
  @override
  void findInFiles() {}
  @override
  void addCursorVertical(int dir) {}
  @override
  void selectAllOccurrences() {}
  @override
  void addNextOccurrence() {}
  @override
  void clearCursors() {}
  @override
  void macroRecordToggle() {}
  @override
  void macroPlay() {}
  @override
  void toggleExplorer() {}
  @override
  void toggleOutline() {}
  @override
  void toggleWordWrap() {}
  @override
  void openKeymapEditor() {}
  @override
  void runScriptNamed(String name) {}
  @override
  void setSyntaxNamed(String mode) {}
  @override
  void setEncodingNamed(String name) {}
  @override
  void runMacroNamed(String name) {}
  @override
  void foldAtCaret() {}
  @override
  void unfoldAtCaret() {}
  @override
  void foldAll() {}
  @override
  void unfoldAll() {}
  @override
  void triggerCompletion() {}
  @override
  void printDocument() {}
  @override
  void navBack() {}
  @override
  void navForward() {}
  @override
  void navLastEdit() {}
  @override
  void toggleFoldAtCaret() {}
  @override
  void menuAction(String action) {}
  @override
  void cursorsAtLineEnds() {}
  @override
  void expandSelection() {}
  @override
  void shrinkSelection() {}
  @override
  void runExternalPrompt() {}
  @override
  void runExternalNamed(String name) {}
  @override
  void clipboardHistory() {}
  @override
  void columnEditor() {}
  @override
  void matchBracket() {}
  @override
  void zoomFont(int steps) {}
  @override
  void toggleBookmark() {}
  @override
  void nextBookmark() {}
  @override
  void prevBookmark() {}
  @override
  void clearBookmarks() {}
  @override
  void newTab() {}
  @override
  void newWindow() {}
  @override
  void closeWindow() {}
  @override
  void openFileDialog() {}
  @override
  void saveAs() {}
  @override
  void reloadFile() {}
  @override
  void deleteLine() {}
  @override
  void duplicateLine(int dir) {}
  @override
  void moveLine(int dir) {}
  @override
  void caretWord(int dir, int count, bool select) {}
  @override
  void deleteWord(int dir, int count) {}
  @override
  void selectLine() {}
  @override
  void insertLine(int dir) {}
  @override
  void insertNewlinePlain() {}
  @override
  void toggleComment() {}
  @override
  void toggleBlockComment() {}
  @override
  void indentLines(int dir) {}
  @override
  void transformLines(String op) {}
  @override
  void gotoLinePrompt() {}
  @override
  void closeTab() {}
  @override
  void nextTab() {}
  @override
  void prevTab() {}
  @override
  void gotoTab(int n) {}
  @override
  void reopenClosedTab() {}
  @override
  void commandPalette() {}
  @override
  void undo() {}
  @override
  void redo() {}
  @override
  void save() {}
}
