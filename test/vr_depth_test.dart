import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_depth.dart';

void main() {
  testWidgets('Real DA3 page inference, visible rectangle and 2D fallback',
      (tester) async {
    final key = GlobalKey();
    final image = await tester.runAsync(() async {
      final bytes = await File('assets/icon/JHenTai.png').readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    });
    await tester.pumpWidget(MaterialApp(
        builder: (_, child) => RepaintBoundary(key: key, child: child),
        home: Center(
            child: SizedBox(
                width: 400,
                height: 400,
                child: DepthPage(image!, RawImage(image: image))))));
    final box = key.currentContext!.findRenderObject() as RenderBox;
    await tester.runAsync(() async {
      final p =
          await Process.start(File('pcvr/depth/DA3.exe').absolute.path, []);
      vrDepth.enabled = true;
      vrDepth.worker = p;
      vrDepth.stream = StreamIterator(p.stdout);
      try {
        expect(vrDepth.packet(ByteData(76), box, .32, false).length, 76);
        for (int i = 0; i < 300 && vrDepth.busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final packet = vrDepth.packet(ByteData(76), box, .32, false);
        expect(packet.length, 76 + 518 * 518);
        expect(packet.buffer.asByteData().getFloat32(48, Endian.little),
            closeTo(.25, .001));
        expect(packet.sublist(76).toSet().length, greaterThan(20));
        expect(vrDepth.packet(ByteData(76), box, .32, false).length, 76);
        expect(
            vrDepth
                .packet(ByteData(76), box, .32, true)
                .buffer
                .asByteData()
                .getFloat32(64, Endian.little),
            0);
      } finally {
        vrDepth.stop();
      }
    });
    await tester.pumpWidget(const SizedBox());
    image.dispose();
  }, skip: !Platform.isWindows);
}
