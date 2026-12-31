// Menu three-way merge: how changes in the new default menu are merged into a
// user-edited menu. (Lives in test/ rather than tool/: MenuNode is defined in
// json_menu_bar.dart, which is a Flutter file.)

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/menu/json_menu_bar.dart';
import 'package:madedit2/menu/menu_merge.dart';

MenuNode item(String action, {String? label, String? shortcut, String? icon}) =>
    MenuNode(
      labelKey: label ?? 'item_$action',
      action: action,
      shortcut: shortcut,
      icon: icon,
    );
MenuNode sub(String label, List<MenuNode> children) =>
    MenuNode(labelKey: label, children: children);
const sep = MenuNode(isSeparator: true);

/// Flattens into a "path/id" list so structure and order are easy to compare.
List<String> flat(List<MenuNode> ns, [String path = '']) => [
  for (final n in ns) ...[
    if (n.isSeparator) '$path—' else '$path${menuNodeId(n)}',
    if (n.children != null) ...flat(n.children!, '$path${menuNodeId(n)}/'),
  ],
];

void main() {
  test('new items are inserted after their default neighbor; the user ordering is kept', () {
    final base = [
      sub('menu_file', [item('file.new'), item('file.open')]),
      sub('menu_edit', [item('edit.undo')]),
    ];
    final def = [
      sub('menu_file', [
        item('file.new'),
        item('file.open'),
        item('file.print'),
      ]),
      sub('menu_edit', [item('edit.undo'), item('edit.redo')]),
    ];
    // The user moved file.open to the front and inserted a separator.
    final user = [
      sub('menu_file', [item('file.open'), sep, item('file.new')]),
      sub('menu_edit', [item('edit.undo')]),
    ];
    final r = mergeMenus(user: user, def: def, base: base);
    // file.print follows its previous neighbor in the default (file.open) instead of
    // falling to the end of the menu.
    expect(flat(r.menus), [
      'label:menu_file',
      'label:menu_file/file.open',
      'label:menu_file/file.print',
      'label:menu_file/—',
      'label:menu_file/file.new',
      'label:menu_edit',
      'label:menu_edit/edit.undo',
      'label:menu_edit/edit.redo',
    ]);
    expect(r.added, ['file.print', 'edit.redo']);
    expect(r.removed, isEmpty);
  });

  test('items removed from the default are removed from the user copy too (even if reordered)', () {
    final base = [
      sub('m', [item('a.one'), item('a.two')]),
    ];
    final def = [
      sub('m', [item('a.one')]),
    ];
    final user = [
      sub('m', [item('a.two'), item('a.one')]),
    ];
    final r = mergeMenus(user: user, def: def, base: base);
    expect(flat(r.menus), ['label:m', 'label:m/a.one']);
    expect(r.removed, ['a.two']);
  });

  test('attribute updates: the new version is adopted only when the user has not touched it', () {
    final base = [
      sub('m', [item('a.one', shortcut: 'Ctrl+1', icon: 'old')]),
    ];
    final def = [
      sub('m', [item('a.one', shortcut: 'Ctrl+2', icon: 'new')]),
    ];
    final untouched = [
      sub('m', [item('a.one', shortcut: 'Ctrl+1', icon: 'old')]),
    ];
    final r1 = mergeMenus(user: untouched, def: def, base: base);
    expect(r1.menus[0].children![0].shortcut, 'Ctrl+2');
    expect(r1.menus[0].children![0].icon, 'new');
    expect(r1.updated, ['a.one']);

    final customized = [
      sub('m', [item('a.one', shortcut: 'Alt+9', icon: 'mine')]),
    ];
    final r2 = mergeMenus(user: customized, def: def, base: base);
    expect(r2.menus[0].children![0].shortcut, 'Alt+9');
    expect(r2.updated, isEmpty);
  });

  test('items the user deliberately deleted are not added back', () {
    final base = [
      sub('m', [item('a.one')]),
    ];
    final def = [
      sub('m', [item('a.one'), item('a.two')]),
    ];
    final user = [
      sub('m', [item('a.one')]),
    ];
    final r = mergeMenus(
      user: user,
      def: def,
      base: base,
      deleted: [item('a.two')],
    );
    expect(flat(r.menus), ['label:m', 'label:m/a.one']);
  });

  test('no base snapshot (an existing user\'s first run) = add only, no removals or attribute changes', () {
    final def = [
      sub('m', [item('a.one'), item('a.two')]),
    ];
    final user = [
      sub('m', [item('a.one', shortcut: 'Alt+9')]),
      sub('mine', [item('x.custom')]), // absent from the default must not count as "removed"
    ];
    final r = mergeMenus(user: user, def: def, base: null);
    expect(flat(r.menus), [
      'label:m',
      'label:m/a.one',
      'label:m/a.two',
      'label:mine',
      'label:mine/x.custom',
    ]);
    expect(r.menus[0].children![0].shortcut, 'Alt+9');
    expect(r.removed, isEmpty);
    expect(r.updated, isEmpty);
  });

  test('dedupe: exact duplicate nodes keep only the first', () {
    // Happened for real: the default file once had the whole menu_run duplicated,
    // and every seeded user file carried it.
    final dup = [
      sub('menu_run', [item('run.prompt')]),
      sub('menu_run', [item('run.prompt')]),
      sub('m', [item('a.one'), item('a.one')]),
    ];
    expect(flat(dedupeMenus(dup)), [
      'label:menu_run',
      'label:menu_run/run.prompt',
      'label:m',
      'label:m/a.one',
    ]);
  });

  test('the real default menu: no duplicates, and merging with itself changes nothing', () {
    final json =
        jsonDecode(File('assets/menus/main_menu.json').readAsStringSync())
            as Map<String, dynamic>;
    final menus = MenuNode.parseConfig(json);
    expect(flat(menus).length, greaterThan(100));
    expect(flat(dedupeMenus(menus)), flat(menus)); // same before and after dedupe = no duplicates
    final r = mergeMenus(user: menus, def: menus, base: menus);
    expect(r.changed, false);
  });
}
