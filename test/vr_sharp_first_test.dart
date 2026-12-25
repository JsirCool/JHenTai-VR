import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_work.dart';
import 'package:jhentai/src/widget/vr_upscale.dart';

void main() {
  final dir = Platform.environment['JHVR_TEST_MOGE'];
  testWidgets(
      'Real-CUGAN prebuilt and new pages have 2x pixels before visibility',
      (tester) async {
    final sources =
        List.generate(5, (i) => VrSource('fixture-$i', false, 'hash-$i'));
    final original = await tester.runAsync(() async {
      vrUpscale.testExe = Directory(dir!)
          .absolute
          .uri
          .resolve('../ai/realcugan-ncnn-vulkan.exe')
          .toFilePath();
      await vrUpscale.warmup();
      expect(vrUpscale.resident, isTrue);
      final codec = await ui.instantiateImageCodec(
          await File('assets/icon/JHenTai.png').readAsBytes(),
          targetWidth: 1050,
          targetHeight: 1500);
      final im = (await codec.getNextFrame()).image;
      codec.dispose();
      return im;
    });
    Widget page(int index) => MaterialApp(
        home: VrUpscale(original!, const SizedBox(), const Size(210, 300),
            BoxFit.contain, sources[index]));
    vrAi.value = true;
    try {
      await tester.pumpWidget(page(0));
      expect(find.byType(RawImage), findsNothing);
      for (int i = 0; i < sources.length; i++) {
        final key = sources[i].networkKey;
        await tester.runAsync(() async {
          final t = Stopwatch()..start();
          final file = await vrUpscale.generate(original!, key, () => true);
          expect(file!.lengthSync(), 1050 * 1500 * 16);
          await vrUpscale.prime(key);
          print('1050x1500 SR and prime ${t.elapsedMilliseconds} ms');
        });
        if (i == 0) {
          await tester.pump();
        } else {
          await tester.pumpWidget(page(i));
        }
        final frame = tester.widget<RawImage>(find.byType(RawImage)).image!;
        expect(frame.width, 2100);
        expect(frame.height, 3000);
        expect(find.byType(Opacity), findsNothing);
      }
      expect(vrUpscale.hot(sources.first.networkKey), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      original?.dispose();
      vrAi.value = false;
      await tester.runAsync(vrUpscale.clear);
    }
  },
      skip: dir == null ||
          !File.fromUri(Directory(dir).absolute.uri.resolve('../ai/JhSr.exe'))
              .existsSync());
}
