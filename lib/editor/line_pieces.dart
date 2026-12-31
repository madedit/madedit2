// Overlong lines are never handled whole: they are cut into "pieces" of at
// most N UTF-16 code units (settings: performance → longLineLimit), and the
// window, the caret and scrolling all work piece by piece.
//
// The cut points must be a pure function of (line start, line content before
// the cut), found without reading the whole line. So a line is first divided
// into segments on a byte grid counted from its start (a grid point is snapped
// back to a character boundary), and each segment is then cut every N code
// units. A segment holds 4 bytes per unit of the limit, so a line within the
// limit always fits in one segment and is never cut.
//
// Pure Dart (no Flutter): tested in tool/line_pieces_test.dart.

import 'dart:typed_data';

/// Bytes per segment for a limit of [cap] code units (a multiple of 4, so
/// segments stay aligned for UTF-16/32).
int segmentBytes(int cap) => cap * 4;

/// Cut points of [text] every [cap] code units: starts with 0, ends with the
/// text length, never inside a surrogate pair.
List<int> pieceCuts(String text, int cap) {
  final out = <int>[0];
  var i = 0;
  while (cap > 0 && text.length - i > cap) {
    var cut = i + cap;
    final u = text.codeUnitAt(cut - 1);
    if (u >= 0xD800 && u < 0xDC00 && cut - 1 > i) cut--;
    out.add(cut);
    i = cut;
  }
  out.add(text.length);
  return out;
}

/// One piece of a line: the whole line when it is within the limit.
class LinePiece {
  const LinePiece({
    required this.lineStart,
    required this.start,
    required this.end,
    required this.nextLine,
    required this.isLast,
    required this.text,
    required this.map,
  });

  /// Document offset where the logical line starts.
  final int lineStart;

  /// Document byte range of the content (without the line terminator).
  final int start, end;

  /// Start of the next logical line; -1 when there is none, or when this is
  /// not the line's last piece (the next piece then starts at [end]).
  final int nextLine;

  final String text;

  /// Code unit → byte offset from [start]; one extra entry = byte length.
  final Uint32List map;

  final bool isLast;
  bool get isFirst => start == lineStart;

  /// The piece is the complete logical line.
  bool get isWhole => isFirst && isLast;

  /// Start of whatever follows, or -1 at the end of the document.
  int get next => isLast ? nextLine : end;

  int byteOf(int unit) => map[unit.clamp(0, text.length)];

  /// First code unit of the character covering byte [b] of the piece.
  int unitOf(int b) => unitForByte(map, b);
}

/// Index of the first code unit of the character covering [byte] in a map of
/// the [LinePiece.map] layout (the text length at or past the end).
int unitForByte(Uint32List map, int byte) {
  if (byte >= map.last) return map.length - 1;
  var lo = 0, hi = map.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (map[mid] <= byte) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  while (lo > 0 && map[lo - 1] == map[lo]) {
    lo--;
  }
  return lo;
}

/// How a window entry relates to its logical line, for entries that are not
/// a complete line (null in [DocWindow.parts] = complete).
class LinePart {
  const LinePart({
    required this.lineStart,
    required this.pieceStart,
    required this.startsMid,
    required this.endsMid,
    this.lead = '',
    this.context = '',
  });

  final int lineStart;

  /// Start of the piece the entry belongs to (before the entry's own offset
  /// when the window starts inside a piece).
  final int pieceStart;

  /// The entry does not begin / end where the logical line does.
  final bool startsMid, endsMid;

  /// Text between [pieceStart] and the entry's start.
  final String lead;

  /// A little text before [pieceStart], for the highlighter.
  final String context;
}

// A closing quote or bracket followed by a separator: whatever comes next is
// very likely outside any string literal.
final RegExp _safeStart = RegExp(r'''["'\]})]\s*[,;:]''');

/// Where highlighting [context] should start so that it does not begin inside
/// a string: just after the first separator that follows a closing quote or
/// bracket, or 0 when there is none.
int safeHighlightStart(String context) =>
    _safeStart.firstMatch(context)?.end ?? 0;
