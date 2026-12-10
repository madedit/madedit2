// Floating find/replace card for the editor pane. Extracted from the old
// inline search bar (editor_view_search.dart) so it hovers over the text
// instead of taking a slot in the pane Column: hits under it stay visible,
// the viewport no longer resizes when the card opens, and panes too short
// for the old inline bar (shed below 170px) still get search.
//
// Drag it by the header strip; the pane-relative position is remembered in
// AppSettings (search.cardPos) and clamped back inside the pane on load and
// on resize. All search state and actions live in the search mixin, which
// implements [SearchCardHost]; this widget is presentation plus dragging.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import 'editor_theme.dart' show editorMonoFont;
import 'keybinding/chord_from_event.dart' show Mods;

/// What the card needs from the editor. Implemented by the search mixin
/// (editor_view_search.dart), which owns every piece of search state.
abstract class SearchCardHost {
  AppLocalizations get l10n;
  TextEditingController get searchCtl;
  TextEditingController get replaceCtl;
  FocusNode get searchFocus;
  FocusNode get replaceFocus;

  bool get regex;
  bool get caseSensitive;
  bool get wholeWord;
  bool get inSel;
  bool get hex; // byte-search toggle, hex mode only
  bool get hexMode;
  bool get searching; // one chunked scan at a time
  bool get replaceOpen;

  void toggleRegex();
  void toggleCase();
  void toggleWord();
  void toggleInSel();
  void toggleHex();
  void findNext();
  void findPrev();
  void closeSearch();
  void replaceCurrent();
  void replaceAll();
  void searchSubmitted(); // Enter in the find field
  void replaceSubmitted(); // Enter in the replace field
}

class SearchCard extends StatefulWidget {
  const SearchCard({super.key, required this.host});

  final SearchCardHost host;

  @override
  State<SearchCard> createState() => _SearchCardState();
}

class _SearchCardState extends State<SearchCard> {
  static const double _cardWidth = 460;
  static const double _margin = 12; // breathing room from the pane edges
  static const double _headerHeight = 22; // the drag strip

  // Top-left corner of the card inside the pane. Null = never dragged: the
  // card opens at the remembered position, else the default top-right spot.
  // During a drag this holds the live position and is persisted on release
  // (AppSettings debounces the actual write).
  Offset? _pos;
  Offset? _dragBase; // position when the current drag started
  Offset? _dragAnchor; // pointer global position when the drag started
  Size _cardSize = const Size(_cardWidth, 96); // refined after first layout
  final GlobalKey _cardKey = GlobalKey();

  // Measure the laid-out card so vertical clamping stays exact when the
  // replace row shows or hides. Only setStates when the size really
  // changed, so the post-frame measure converges instead of looping.
  void _measure() {
    final ro = _cardKey.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.size != _cardSize) {
      setState(() => _cardSize = ro.size);
    }
  }

  // Where the card wants to be: the remembered position if there is one,
  // else the default top-right corner.
  Offset _desiredPos(Size pane, double cardW) {
    final saved = AppSettings.instance.searchCardPos;
    return saved != null
        ? Offset(saved.$1, saved.$2)
        : Offset(pane.width - cardW - _margin, _margin);
  }

  // Keeps the card inside the pane. Re-clamped every build, so a window or
  // split resize moves it back in without ever rewriting the saved spot.
  Offset _clamp(Offset desired, Size pane, double cardW) {
    final maxX = math.max(0.0, pane.width - cardW);
    final maxY = math.max(0.0, pane.height - _cardSize.height);
    return Offset(desired.dx.clamp(0.0, maxX), desired.dy.clamp(0.0, maxY));
  }

  void _persist() {
    final p = _pos;
    if (p != null) AppSettings.instance.setSearchCardPos(p.dx, p.dy);
  }

  // The grab strip along the card's top edge.
  Widget _dragHandle(Size pane, double cardW, Color dim) => GestureDetector(
    // Opaque so the whole strip grabs, even where it paints nothing. It also
    // keeps the viewport below out of the hit path: the Stack stops at the
    // first hit child, so there is no fight with the editor's scroll pan.
    behavior: HitTestBehavior.opaque,
    onPanStart: (d) {
      // Anchor to the pointer's ABSOLUTE position: DragUpdateDetails.delta is
      // per-event, so base + delta would pin the card near its start on real
      // multi-event drags (and persist that stale spot on release).
      _dragBase = _pos ?? _desiredPos(pane, cardW);
      _pos = _dragBase;
      _dragAnchor = d.globalPosition;
    },
    onPanUpdate: (d) {
      final base = _dragBase;
      final anchor = _dragAnchor;
      if (base == null || anchor == null) return;
      setState(
        () => _pos = _clamp(base + (d.globalPosition - anchor), pane, cardW),
      );
    },
    onPanEnd: (_) => _endDrag(),
    onPanCancel: _endDrag,
    child: MouseRegion(
      cursor: SystemMouseCursors.move,
      child: SizedBox(
        height: _headerHeight,
        child: Row(
          children: [
            const SizedBox(width: 6),
            Icon(Icons.drag_handle, size: 14, color: dim),
          ],
        ),
      ),
    ),
  );

  void _endDrag() {
    _dragBase = null;
    _dragAnchor = null;
    _persist();
  }

  @override
  Widget build(BuildContext context) {
    // Re-measure after each laid-out frame (toggling the replace row changes
    // the height); _measure only setStates on a real change.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });
    return LayoutBuilder(
      builder: (ctx, paneConstraints) {
        final pane = paneConstraints.biggest;
        final cardW = math.min(
          _cardWidth,
          math.max(160.0, pane.width - 2 * _margin),
        );
        final pos = _clamp(_pos ?? _desiredPos(pane, cardW), pane, cardW);
        final s = AppSettings.instance;
        final chromeBg = Color(s.chromeBgArgb);
        final fg = Color(s.fgArgb);
        final dim = Color(s.gutterFgArgb);
        final caret = Color(s.caretArgb);
        final sel = Color(s.selectionArgb);
        final host = widget.host;
        final l10n = host.l10n;
        final byteSearch = host.hexMode && host.hex;

        Widget toggle(
          String label,
          String tooltip,
          bool on,
          VoidCallback flip,
        ) => Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: () {
              flip();
              host.searchFocus.requestFocus();
            },
            borderRadius: BorderRadius.circular(4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: on ? sel : null,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: on ? fg : dim,
                  fontSize: 12,
                  fontFamily: editorMonoFont,
                ),
              ),
            ),
          ),
        );

        Widget btn(IconData icon, String tooltip, VoidCallback? onTap) =>
            IconButton(
              icon: Icon(icon, size: 16),
              tooltip: tooltip,
              color: dim,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: onTap,
            );

        return Stack(
          children: [
            Positioned(
              left: pos.dx,
              top: pos.dy,
              child: Focus(
                onKeyEvent: (node, e) {
                  if (e is! KeyDownEvent) return KeyEventResult.ignored;
                  if (e.logicalKey == LogicalKeyboardKey.escape) {
                    host.closeSearch();
                    return KeyEventResult.handled;
                  }
                  if (e.logicalKey == LogicalKeyboardKey.f3) {
                    if (Mods.shift) {
                      host.findPrev();
                    } else {
                      host.findNext();
                    }
                    return KeyEventResult.handled;
                  }
                  // VS Code's find-widget toggles: alt+c case, alt+r regex,
                  // alt+w whole word, alt+l in selection.
                  if (HardwareKeyboard.instance.isAltPressed && !byteSearch) {
                    final k = e.logicalKey;
                    if (k == LogicalKeyboardKey.keyC) {
                      host.toggleCase();
                      return KeyEventResult.handled;
                    }
                    if (k == LogicalKeyboardKey.keyR) {
                      host.toggleRegex();
                      return KeyEventResult.handled;
                    }
                    if (k == LogicalKeyboardKey.keyW) {
                      host.toggleWord();
                      return KeyEventResult.handled;
                    }
                    if (k == LogicalKeyboardKey.keyL) {
                      host.toggleInSel();
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: Container(
                  key: _cardKey,
                  width: cardW,
                  decoration: BoxDecoration(
                    color: chromeBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: dim.withValues(alpha: 0.3)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _dragHandle(pane, cardW, dim),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 4, 4),
                        child: Row(
                          children: [
                            Icon(Icons.search, size: 16, color: dim),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: host.searchCtl,
                                focusNode: host.searchFocus,
                                style: TextStyle(color: fg, fontSize: 13),
                                cursorColor: caret,
                                decoration: InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  hintText: l10n.tr(
                                    byteSearch
                                        ? 'search_hint_hex'
                                        : 'search_hint',
                                  ),
                                  hintStyle: TextStyle(
                                    color: dim,
                                    fontSize: 13,
                                  ),
                                ),
                                onSubmitted: (_) => host.searchSubmitted(),
                              ),
                            ),
                            const SizedBox(width: 4),
                            // Hex mode: bytes toggle; regex/case only
                            // apply to text.
                            if (host.hexMode) ...[
                              toggle(
                                '0x',
                                l10n.tr('tip_search_hex'),
                                host.hex,
                                host.toggleHex,
                              ),
                              const SizedBox(width: 4),
                            ],
                            if (!byteSearch) ...[
                              toggle(
                                '.*',
                                l10n.tr('tip_search_regex'),
                                host.regex,
                                host.toggleRegex,
                              ),
                              const SizedBox(width: 4),
                              toggle(
                                'Aa',
                                l10n.tr('tip_search_case'),
                                host.caseSensitive,
                                host.toggleCase,
                              ),
                              const SizedBox(width: 4),
                              toggle(
                                'ab',
                                l10n.tr('tip_search_word'),
                                host.wholeWord,
                                host.toggleWord,
                              ),
                              const SizedBox(width: 4),
                              toggle(
                                '≡',
                                l10n.tr('tip_search_in_sel'),
                                host.inSel,
                                host.toggleInSel,
                              ),
                              const SizedBox(width: 4),
                            ],
                            if (host.searching)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else ...[
                              btn(
                                Icons.keyboard_arrow_up,
                                l10n.tr('tip_search_prev'),
                                host.findPrev,
                              ),
                              btn(
                                Icons.keyboard_arrow_down,
                                l10n.tr('tip_search_next'),
                                host.findNext,
                              ),
                            ],
                            btn(
                              Icons.close,
                              l10n.tr('tip_search_close'),
                              host.closeSearch,
                            ),
                          ],
                        ),
                      ),
                      if (host.replaceOpen)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 4, 6),
                          child: Row(
                            children: [
                              Icon(Icons.find_replace, size: 16, color: dim),
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: host.replaceCtl,
                                  focusNode: host.replaceFocus,
                                  style: TextStyle(color: fg, fontSize: 13),
                                  cursorColor: caret,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: l10n.tr('replace_hint'),
                                    hintStyle: TextStyle(
                                      color: dim,
                                      fontSize: 13,
                                    ),
                                  ),
                                  onSubmitted: (_) => host.replaceSubmitted(),
                                ),
                              ),
                              const SizedBox(width: 4),
                              TextButton(
                                onPressed: host.searching
                                    ? null
                                    : host.replaceCurrent,
                                child: Text(
                                  l10n.tr('btn_replace'),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              TextButton(
                                onPressed: host.searching
                                    ? null
                                    : host.replaceAll,
                                child: Text(
                                  l10n.tr('btn_replace_all'),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
