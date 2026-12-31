// Generate a large valid JSON file for stress-testing large-file highlighting / scrolling.
//
// Layout: a top-level array with one object per line (string / number / bool / null / array / nested);
// the first entry has no leading comma and "\n]" is appended, so the whole file is valid JSON.
//
// Usage (cwd = project root; output next to big.txt):
//   dart run tool/gen_big_json.dart            # default 1 GiB -> big.json
//   dart run tool/gen_big_json.dart 0.5        # 0.5 GiB
//   dart run tool/gen_big_json.dart 2 big2.json
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final gib = args.isNotEmpty ? double.parse(args[0]) : 1.0;
  final path = args.length > 1 ? args[1] : 'big.json';
  final targetBytes = (gib * (1 << 30)).round();

  final sink = File(path).openWrite(encoding: utf8);
  sink.write('[\n');
  var written = 2; // all ASCII, so char count == byte count
  final buf = StringBuffer();
  var i = 0;
  // leave room for the trailing "\n]\n".
  while (written + buf.length < targetBytes - 8) {
    final even = i % 2 == 0;
    final obj =
        '{"id":$i,"name":"item_$i","active":$even,'
        '"score":${(i % 1000) / 7.0},"tags":["tag${i % 10}","x"],'
        '"nested":{"a":$i,"b":null,"c":"v$i"}}';
    buf.write(i == 0 ? obj : ',\n$obj');
    i++;
    if (buf.length >= (1 << 20)) {
      // flush about every 1MB; per-entry writes are too slow.
      sink.write(buf.toString());
      written += buf.length;
      buf.clear();
    }
  }
  if (buf.isNotEmpty) {
    sink.write(buf.toString());
    written += buf.length;
  }
  sink.write('\n]\n');
  written += 3;
  await sink.flush();
  await sink.close();

  final gb = written / (1 << 30);
  stdout.writeln(
    'Generated $path: ${gb.toStringAsFixed(3)} GiB ($written bytes), $i objects',
  );
}
