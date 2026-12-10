// Simplified/Traditional Chinese conversion over a Document, word-level
// rather than per-character: the OpenCC dictionaries disambiguate
// one-to-many mappings (发 → 發/髮 by context) and swap regional wording
// (软件 ↔ 軟體, 服务器 ↔ 伺服器). Engine: flutter_opencc_plus (native OpenCC
// through native-assets; dictionaries ship as package assets).
//
// Runs on the line-streaming transform core (script_transform.dart), so a
// GB-scale file converts in bounded memory and the whole run is one undo
// step. Line output never deletes or reorders lines.
//
// The app must create converters through the async [ZhConverter.create]: it
// resolves the dictionary data from the bundle on first use (extracted into
// a cache dir afterwards). Tests pass dataDir explicitly instead — the
// asset-extraction path needs path_provider, which has no channel under
// `flutter test`.

import 'package:flutter_opencc_plus/flutter_opencc_plus.dart';

import 'document.dart';
import 'script_transform.dart';

/// The `edit.zh*` command suffixes served by [_profileFor] — the plain
/// character-level pairs (default: Mainland↔TW↔HK glyph standards) plus the
/// regional-wording variants the user opts into explicitly.
const Map<String, OpenCCConfig> zhProfiles = {
  'zhToSimplified': OpenCCConfig.t2s,
  'zhToTraditional': OpenCCConfig.s2t,
  'zhToTraditionalHk': OpenCCConfig.s2hk,
  'zhHkToSimplified': OpenCCConfig.hk2s,
  'zhToSimplifiedTerms': OpenCCConfig.tw2sp,
  'zhToTraditionalTerms': OpenCCConfig.s2twp,
};

/// The Encoding-menu block (labelKey → `edit.*` action, display order:
/// plain glyph pair first, term variants after a separator). Single source
/// of truth for the runtime-built encoding menu and the command-palette
/// entries that supplement it (the palette skips dynamic menus).
const List<(String, String)> zhMenuItems = [
  ('item_zh_to_simplified', 'edit.zhToSimplified'),
  ('item_zh_to_traditional', 'edit.zhToTraditional'),
  ('item_zh_to_traditional_hk', 'edit.zhToTraditionalHk'),
  ('item_zh_hk_to_simplified', 'edit.zhHkToSimplified'),
  ('item_zh_to_simplified_terms', 'edit.zhToSimplifiedTerms'),
  ('item_zh_to_traditional_terms', 'edit.zhToTraditionalTerms'),
];

/// Index in [zhMenuItems] where the term-variant group starts (separator).
const int zhTermsGroupStart = 4;

/// Whether [op] (an `edit.*` suffix) is a Chinese conversion op
/// ([transformLines] routes it to [_zhConvertLines] instead of line_ops).
bool isZhConvertOp(String op) => zhProfiles.containsKey(op);

/// Convert the whole lines of `doc[start, end)` with the profile for [op].
/// One converter per run (loading the dictionaries is the slow part). The
/// [LineTransformResult] contract (undo reverses in application order,
/// counts, error semantics) is [applyLineTransform]'s.
Future<LineTransformResult> applyZhConvert(
  Document doc,
  String op, {
  int start = 0,
  int? end,
  String newline = '\n',
  String? dataDir,
}) async {
  final conv = await ZhConverter.create(zhProfiles[op]!, dataDir: dataDir);
  try {
    return await applyLineTransform(
      doc,
      (lines, firstLineNo) async => [for (final l in lines) conv.convert(l)],
      start: start,
      end: end,
      newline: newline,
    );
  } finally {
    conv.dispose();
  }
}
