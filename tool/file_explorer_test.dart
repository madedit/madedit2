// Headless test for the file-explorer tree model (lib/editor/file_explorer.dart):
//   dart run tool/file_explorer_test.dart

import 'dart:io';

import 'package:madedit2/editor/file_explorer.dart';

var _pass = 0, _fail = 0;

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('explorer_test');
  final sep = Platform.pathSeparator;
  String p(String rel) => '${dir.path}$sep${rel.replaceAll('/', sep)}';
  try {
    Directory(p('src/sub')).createSync(recursive: true);
    Directory(p('docs')).createSync();
    Directory(p('.git')).createSync();
    File(p('README.md')).writeAsStringSync('x');
    File(p('b.txt')).writeAsStringSync('x');
    File(p('a.txt')).writeAsStringSync('x');
    File(p('src/main.dart')).writeAsStringSync('x');
    File(p('src/sub/deep.txt')).writeAsStringSync('x');
    File(p('.hidden')).writeAsStringSync('x');

    final tree = ExplorerTree(dir.path);
    await tree.load(tree.root);
    var rows = tree.visible();
    expect(
      'root: folders first, case-insensitive sort, dot entries skipped',
      rows.map((n) => n.name).join(','),
      'docs,src,a.txt,b.txt,README.md',
    );
    expect('depth 0', rows.first.depth, 0);

    tree.showHidden = true;
    await tree.load(tree.root);
    expect(
      'show hidden',
      tree.visible().map((n) => n.name).join(','),
      '.git,docs,src,.hidden,a.txt,b.txt,README.md',
    );
    tree.showHidden = false;
    await tree.load(tree.root);

    final src = rows.firstWhere((n) => n.name == 'src');
    expect('not expanded = not loaded', src.children, null);
    await tree.toggle(src);
    expect('loaded after expand', src.children?.length, 2);
    rows = tree.visible();
    expect(
      'expanded children follow the parent',
      rows.map((n) => n.name).join(','),
      'docs,src,sub,main.dart,a.txt,b.txt,README.md',
    );
    expect('child depth', rows[2].depth, 1);
    await tree.toggle(src);
    expect('collapse', tree.visible().length, 5);
    expect('collapse keeps children', src.children?.length, 2);

    // reveal expands ancestors
    final deep = await tree.reveal(p('src/sub/deep.txt'));
    expect('reveal finds node', deep?.name, 'deep.txt');
    expect('reveal expands ancestors', src.expanded && rows[2].expanded, true);
    expect(
      'reveal outside root = null',
      await tree.reveal('${dir.parent.path}${sep}zzz'),
      null,
    );
    expect('contains', tree.contains(p('docs')), true);
    expect('contains outside root', tree.contains(dir.parent.path), false);

    // filter keeps matching names and the loaded dirs leading to them
    final filtered = tree.visible(filter: 'DEEP');
    expect('filter', filtered.map((n) => n.name).join(','), 'src,sub,deep.txt');
    expect('filter no match', tree.visible(filter: 'nomatch').length, 0);

    // refresh keeps expansion, notices new/removed entries
    File(p('src/new.txt')).writeAsStringSync('x');
    File(p('a.txt')).deleteSync();
    await tree.refresh();
    expect('src still expanded after refresh', src.expanded, true);
    expect(
      'refresh reflects add/remove',
      tree.visible().map((n) => n.name).join(','),
      'docs,src,sub,deep.txt,main.dart,new.txt,b.txt,README.md',
    );
    final srcAfter = tree.visible().firstWhere((n) => n.name == 'src');
    expect('refresh keeps node objects', identical(src, srcAfter), true);

    tree.collapseAll();
    expect('collapse all', tree.visible().length, 4);

    // unreadable dir → error, empty children
    final bogus = ExplorerNode(p('nope'), 'nope', true, depth: 0);
    await tree.load(bogus);
    expect('bad directory has error', bogus.error != null, true);
    expect('bad directory children empty', bogus.children?.length, 0);

    // ── moves ──
    expect('isInsidePath self', isInsidePath(p('src'), p('src')), true);
    expect(
      'isInsidePath descendant',
      isInsidePath(p('src/sub/deep.txt'), p('src')),
      true,
    );
    expect('isInsidePath same prefix does not count', isInsidePath(p('srcx'), p('src')), false);
    expect('parentPath', parentPath(p('src/sub')), p('src'));
    expect('joinPath', joinPath('${p('src')}$sep', 'x'), p('src/x'));
    final plan = planMoves([
      p('b.txt'),
      p('src'),
      p('src/sub'),
      p('docs'),
    ], p('docs'));
    expect(
      'planMoves: skips already-there, covered by ancestor, destination itself',
      plan
          .map((e) => '${baseName(e.$1)}→${baseName(parentPath(e.$2))}')
          .join(','),
      'b.txt→docs,src→docs',
    );
    expect(
      'planMoves: move into own subfolder',
      planMoves([p('src')], p('src/sub')).length,
      0,
    );
    expect(
      'planMoves: already at destination',
      planMoves([p('src/main.dart')], p('src')).length,
      0,
    );
    await moveEntity(p('b.txt'), p('docs/b.txt'));
    expect(
      'moveEntity file',
      File(p('docs/b.txt')).existsSync() && !File(p('b.txt')).existsSync(),
      true,
    );
    await moveEntity(p('src'), p('docs/src'));
    expect(
      'moveEntity folder',
      File(p('docs/src/sub/deep.txt')).existsSync() &&
          !Directory(p('src')).existsSync(),
      true,
    );

    // ── copy / paste ──
    expect(
      'uniqueChildName free',
      uniqueChildName('a.txt', (c) => false),
      'a.txt',
    );
    expect(
      'uniqueChildName increments before extension',
      uniqueChildName('a.txt', (c) => c == 'a.txt' || c == 'a (2).txt'),
      'a (3).txt',
    );
    expect(
      'uniqueChildName no extension',
      uniqueChildName('dir', (c) => c == 'dir'),
      'dir (2)',
    );
    final copies = planCopies(
      [p('docs/b.txt'), p('docs/src'), p('docs/src/sub')],
      p('docs'),
      (path) =>
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
    );
    expect(
      'planCopies: same-folder rename, skips covered by ancestor',
      copies.map((e) => baseName(e.$2)).join(','),
      'b (2).txt,src (2)',
    );
    expect(
      'planCopies: copy into itself',
      planCopies([p('docs')], p('docs/src'), (_) => false).length,
      0,
    );
    for (final (src, dest) in copies) {
      await copyEntity(src, dest);
    }
    expect(
      'copyEntity file and folder',
      File(p('docs/b (2).txt')).existsSync() &&
          File(p('docs/src (2)/sub/deep.txt')).existsSync() &&
          File(p('docs/b.txt')).existsSync(),
      true,
    );
  } finally {
    await dir.delete(recursive: true);
  }

  stdout.writeln('\npassed $_pass / failed $_fail');
  if (_fail > 0) exit(1);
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
