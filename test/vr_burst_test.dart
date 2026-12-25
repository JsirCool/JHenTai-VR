import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_work.dart';
import 'package:jhentai/src/widget/vr_preload.dart';
import 'package:jhentai/src/widget/vr_depth.dart';
import 'package:jhentai/src/widget/vr_page_turn.dart';
import 'package:jhentai/src/widget/vr_upscale.dart';

void main() {
  final dir = Platform.environment['JHVR_TEST_MOGE'];

  testWidgets('Five-page rolling depth and SR benchmark', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) {
      VrPageTurn.active = VrPageTurn(ModalRoute.of(ctx), () {}, () {});
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      vrDepth.depthDir = Directory(dir!).absolute.uri;
      if (Platform.environment['JHVR_TEST_SHARP'] == '1') {
        expect(vrDepth.hasSharp, isTrue);
        vrDepth.selectSharp(scene: Platform.environment['JHVR_TEST_GS'] == '1');
      }
      vrUpscale.testExe = vrDepth.depthDir
          .resolve('../ai/realcugan-ncnn-vulkan.exe')
          .toFilePath();
      vrAi.value = true;
      vrDepth.enabled = true;
      final tmp = await Directory.systemTemp.createTemp('vr-integration');
      final files = <VrSource>[];
      for (int i = 0; i < 6; i++) {
        final f =
            await File('assets/icon/JHenTai.png').copy('${tmp.path}/$i.png');
        files.add(VrSource(f.path, true));
      }
      final order = <int>[];
      vrPreload.attach(tmp, 6, () => 0, (i, valid) async {
        order.add(i);
        return files[i];
      });
      VrWork.visible.value = {};
      vrPreload.start();
      final timer = Stopwatch()..start();
      vrPreload.report(72, 72, false);
      Timer? pulse;
      try {
        pulse = Timer.periodic(const Duration(milliseconds: 500),
            (_) => vrPreload.report(72, 72, false));
        var seen = 0, up = 0;
        for (int i = 0; i < 1500; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          if (vrPreload.completedDepth != seen || up != vrPreload.completedSr) {
            up = vrPreload.completedSr;
            seen = vrPreload.completedDepth;
            print(
                'depth=$seen sr=${vrPreload.completedSr} elapsed=${timer.elapsedMilliseconds}');
          }
          if (seen == 5 && vrPreload.completedSr == 5) break;
        }
        print('total=${timer.elapsedMilliseconds} ms');
        if (File.fromUri(vrDepth.depthDir.resolve('../ai/JhSr.exe'))
            .existsSync()) {
          expect(vrUpscale.resident, true);
          final first = vrUpscale.hot(await files[1].key());
          expect(first, isNotNull);
          first!.dispose();
        }
        expect(seen, 5);
        expect(vrPreload.completedSr, 5);
        expect(order, [1, 2, 3, 4, 5]);
        for (final file in files.skip(1)) {
          expect(await vrUpscale.find(await file.key()), isNotNull);
        }
      } finally {
        pulse?.cancel();
        vrPreload.stop();
        vrDepth.stop();
        vrAi.value = false;
        for (final f in files) {
          final path = vrCache.file(vrDepth.cacheKey(await f.key()));
          if (await path.exists()) await path.delete();
        }
        await tmp.delete(recursive: true);
      }
    });
  }, skip: dir == null, timeout: const Timeout(Duration(minutes: 3)));
}
