import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

Future<void> main(List<String> args) async {
  final stereo = args.length == 3;
  final image = stereo ? File(args[1]).readAsBytesSync() : null;
  final depth = stereo ? File(args[2]).readAsBytesSync() : null;
  bool different = false;
  final p = await Process.start(args.first, ['--test-client']);
  p.stderr.pipe(stderr);
  int count = 0, reports = 0, samples = 0;
  final clock = Stopwatch()..start();
  try {
    await for (final line in p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 8))) {
      if (line.startsWith('cursor_frames ')) samples++;
      if (line.startsWith('hands ')) reports++;
      if (line.startsWith('stereo_pixels '))
        different = int.parse(line.split(' ').last) > 0;
      if (!line.startsWith('input ') && !line.startsWith('frame ')) print(line);
      if (line.startsWith('frame ')) {
        if (count >= 12 && reports >= 4) break;
        await Future<void>.delayed(const Duration(milliseconds: 160));
        final width = stereo ? 518 : [1536, 2048, 3072, 4096][(count ~/ 4) % 4];
        final height = stereo ? 518 : width * 9 ~/ 16;
        final data = Uint32List.fromList([
          width,
          height,
          2450,
          1450,
          count % 2 == 0 ? 0 : 1200,
          2000,
          count ~/ 8,
          3,
          1000,
          1000,
          1000,
          180,
          0,
          0,
          0,
          0,
          0,
          0,
          0
        ]);
        if (stereo) {
          final floats = data.buffer.asFloat32List();
          floats[14] = floats[15] = 1;
          floats[16] = .5;
          if (count == 0) data[17] = 1;
        }
        p.stdin.add(data.buffer.asUint8List());
        if (stereo && count == 0) p.stdin.add(depth!);
        p.stdin.add(image ?? Uint8List(width * height * 4));
        await p.stdin.flush();
        count++;
      }
      if (clock.elapsed.inSeconds > 10) break;
    }
    print('frames=$count reports=$reports');
    if (count < 12 || reports == 0 || samples == 0 || stereo && !different)
      exitCode = 1;
  } finally {
    p.kill();
  }
}
