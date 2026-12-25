import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_work.dart';

import 'package:jhentai/src/widget/vr_depth.dart';

void main() {
  testWidgets(
      'Rapid turns restore the final cached page while GPU work is blocked',
      (tester) async {
    final key = GlobalKey();
    final image = (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
          await File('assets/icon/JHenTai.png').readAsBytes());
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    }))!;
    final sources = List.generate(6, (i) => VrSource('burst-$pid-$i', false));
    vrDepth.enabled = true;
    final lastKey = vrDepth.cacheKey(await sources.last.key());
    final gate = Completer<void>();
    final blocker = VrWork.serial(() => gate.future);
    try {
      await tester.runAsync(() =>
          vrCache.store(lastKey, Uint8List(vrDepth.payloadSize)..[0] = 111));
      for (final src in sources) {
        await tester.pumpWidget(MaterialApp(
            home: RepaintBoundary(
                key: key,
                child: DepthPage(image, RawImage(image: image),
                    source: src, key: ValueKey(src.id)))));
        final box = key.currentContext!.findRenderObject() as RenderBox;
        vrDepth.packet(ByteData(76), box, .4, false);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
      }
      final packet = vrDepth.packet(ByteData(76),
          key.currentContext!.findRenderObject() as RenderBox, .4, false);
      expect(packet.length, 76 + vrDepth.payloadSize);
      expect(packet[76], 111);
      expect(vrDepth.worker, isNull);
    } finally {
      vrDepth.stop();
      gate.complete();
      await tester.runAsync(() async {
        await blocker;
        await vrCache.file(lastKey).delete();
      });
      await tester.pumpWidget(const SizedBox());
      image.dispose();
    }
  });
}
