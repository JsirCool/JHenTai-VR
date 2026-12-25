import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_depth.dart';

void main() {
  final sharp = Platform.environment['JHVR_TEST_SHARP'] == '1';
  final mogeDir = Platform.environment['JHVR_TEST_MOGE'];
  testWidgets(
      'Real ${mogeDir == null ? "DA3" : sharp ? "SHARP" : "MoGe-3"} page inference, visible rectangle and 2D fallback',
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
      if (mogeDir != null) {
        final dir = Directory(mogeDir).absolute.uri;
        vrDepth.depthDir = dir;
        if (sharp) {
          expect(vrDepth.hasSharp, isTrue);
          final profile = vrDepth.profile;
          vrDepth.selectSharp(
              scene: Platform.environment['JHVR_TEST_GS'] == '1');
          expect(vrDepth.profile, isNot(profile));
          final fastProfile = vrDepth.profile;
          vrDepth.setSharpFast(false);
          expect(vrDepth.profile, isNot(fastProfile));
          vrDepth.setSharpFast(Platform.environment['JHVR_ORIGINAL'] != '1');
        } else if (Platform.environment['JHVR_TEST_G'] == '1') {
          expect(vrDepth.hasGiant, isTrue);
          expect(vrDepth.giant, isTrue);
        } else {
          vrDepth.configure(useG: false, refine: 3, resolution: 7);
        }
        vrDepth.selectMoge(true);
        expect(vrDepth.useMoge, isTrue);
      } else {
        vrDepth.depthDir = Directory('pcvr/depth').absolute.uri;
      }
      vrDepth.enabled = true;
      vrDepth.warmup();
      try {
        expect(vrDepth.packet(ByteData(76), box, .32, false).length, 76);
        for (int i = 0; i < 1200 && vrDepth.busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final packet = vrDepth.packet(ByteData(76), box, .32, false);
        final giant = vrDepth.sideLength == 840;
        expect(packet.length, 76 + vrDepth.payloadSize);
        expect(
            ByteData.sublistView(packet).getUint32(68, Endian.little),
            vrDepth.gs
                ? 841
                : giant
                    ? 840
                    : 1);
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
        if (mogeDir != null) {
          expect(
              vrDepth.status.value,
              contains(sharp
                  ? 'Apple SHARP'
                  : vrDepth.giant
                      ? '5/5'
                      : '3/3'));
          print(vrDepth.status.value);
          vrDepth.selectMoge(false);
          expect(vrDepth.enabled, isTrue);
          expect(vrDepth.worker, isNull);
          expect(vrDepth.sent, isNull);
        }
        vrDepth.stop();
      }
    });
    await tester.pumpWidget(const SizedBox());
    image.dispose();
  }, skip: !Platform.isWindows);
}
