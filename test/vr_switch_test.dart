import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_depth.dart';
import 'package:jhentai/src/widget/vr_preload.dart';

void main() {
  final dir = Platform.environment['JHVR_TEST_MOGE'];
  testWidgets('Live worker changes and cancellation on one uncached page',
      (tester) async {
    final image = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
          await File('assets/icon/JHenTai.png').readAsBytes());
      final result = (await codec.getNextFrame()).image;
      codec.dispose();
      return result;
    });
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
        home: RepaintBoundary(
            key: key, child: DepthPage(image!, RawImage(image: image)))));
    final box = key.currentContext!.findRenderObject() as RenderBox;
    await tester.runAsync(() async {
      vrDepth.depthDir = Directory(dir!).absolute.uri;
      vrDepth.enabled = true;
      final signatures = <String>{};
      Future<String> measure() async {
        final t = Stopwatch()..start();
        expect(vrDepth.packet(ByteData(76), box, .4, false).length, 76);
        for (int n = 0; n < 5000 && vrDepth.busy; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final packet = vrDepth.packet(ByteData(76), box, .4, false);
        expect(packet.length, 76 + vrDepth.payloadSize,
            reason: vrDepth.status.value);
        final id = sha256
            .convert(Uint8List.sublistView(
                packet, 76, 76 + vrDepth.sideLength * vrDepth.sideLength))
            .toString()
            .substring(0, 12);
        print(
            '${vrDepth.profile} pid=${vrDepth.worker!.pid} depth=$id bytes=${packet.length - 76} wall=${t.elapsedMilliseconds} ms ${vrDepth.status.value}');
        return id;
      }

      try {
        vrDepth.selectMoge(false);
        signatures.add(await measure());
        vrDepth.configure(useG: false, refine: 3, resolution: 7);
        signatures.add(await measure());
        vrDepth.configure(useG: true, refine: 5, resolution: 9);
        signatures.add(await measure());
        vrDepth.selectSharp();
        final reference = await measure();
        signatures.add(reference);
        expect(signatures.length, 4);
        final worker = vrDepth.worker!;
        vrDepth.selectSharp(scene: true);
        expect(await measure(), reference);
        expect(vrDepth.status.value, contains("同页复用"));
        expect(vrDepth.worker, same(worker));
        vrDepth.selectSharp();
        vrDepth.setSharpFast(false);
        await measure();
        expect(vrDepth.worker, same(worker));
        final book = Object();
        vrPreload.attach(book, 12, () => 1, (_, __) async => null);
        vrDepth.setSharpFast(true);
        vrDepth.packet(ByteData(76), box, .4, false);
        await Future<void>.delayed(const Duration(milliseconds: 65));
        expect(vrDepth.busy, isTrue);
        vrPreload.detach(book);
        expect(vrDepth.worker, isNull);
        await worker.exitCode.timeout(const Duration(seconds: 8));
        expect(vrDepth.sent, isNull);
        expect(vrPreload.owner, isNull);
        print('Exit during generation: worker stopped, packet cleared');
      } finally {
        vrDepth.stop();
      }
    });
    await tester.pumpWidget(const SizedBox());
    image.dispose();
  },
      skip: dir == null || Platform.environment['JHVR_TEST_SHARP'] != '1',
      timeout: const Timeout(Duration(minutes: 5)));
}
