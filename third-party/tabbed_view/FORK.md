# tabbed_view fork

Vendored copy of `tabbed_view` 1.18.1 (BSD-3, see LICENSE), pulled from pub.dev
on 2026-12-09. Wired in through `dependency_overrides` in the app pubspec;
docking consumes it transitively (docking 1.16.2 pins `>=1.18.0 <1.19.0`, so
stay on the 1.18 line).

## Why

The app self-paints tab titles (the `leading` builder), so the package's
tab-overflow affordances needed changes that have no theme or builder hook:

## Patches

1. `lib/src/internal/tabs_area/tabs_area_buttons_widget.dart`
   `_hiddenTabsMenuBuilder` listed only the HIDDEN tabs (blank rows in this
   app before the name fix); now lists ALL tabs, current one prefixed `✓ `,
   so the triangle in the tabs area is a complete switcher.
2. `lib/src/content_area.dart`
   The menu was `Positioned(top: 0, bottom: 0)` (a full-height right panel).
   Now anchored `top: 0` only and shrink-wrapped: the menu grows with its
   item count and scrolls past the viewport height.
3. `lib/src/tabbed_view_menu_widget.dart`
   `ListView` gains `shrinkWrap: true` (pairs with patch 2).

Each patched site carries a `FORK PATCH` comment. To rebase on a newer
upstream: copy the new package over, delete example/svgs/test, re-apply the
three `FORK PATCH` sites, bump `version:` keeping the docking pin satisfied.
