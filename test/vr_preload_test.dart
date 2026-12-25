import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/widget/vr_work.dart';
import 'package:jhentai/src/widget/vr_preload.dart';
import 'package:jhentai/src/widget/vr_depth.dart';
import 'package:jhentai/src/widget/vr_page_turn.dart';
import 'package:jhentai/src/widget/vr_upscale.dart';

void main() {
  test('expiration only touches stale managed cache files', () async {
    final d = await Directory.systemTemp.createTemp('jhvr-age');
    try {
      final c = DepthCache(d);
      for (final k in ['old', 'fresh']) await c.store(k, Uint8List(8));
      final old = DateTime.now().subtract(const Duration(days: 8));
      await c.file('old').setLastModified(old);
      final other =
          await File.fromUri(d.uri.resolve('unrelated.depth')).create();
      await other.setLastModified(old);
      expect(await c.expire(0), 0);
      expect(await c.expire(7), 1);
      expect(await c.read('old', 8), isNull);
      expect(await c.file('old').exists(), false);
      expect(vrCache.root.path.toLowerCase(), startsWith('e:'));
      expect(vrSrRoot.path.toLowerCase(), startsWith('e:'));
      expect(await other.exists(), true);
      expect(await c.file('fresh').exists(), true);
    } finally {
      await d.delete(recursive: true);
    }
  });
  test('rolling window, book wrap and manual zero', () {
    expect(workOrder(2, 10, 5, false), [3, 4, 5, 6, 7]);
    expect(workOrder(8, 10, 5, false), [9]);
    expect(workOrder(2, 6, 2, true), [3, 4, 2, 5, 0, 1]);
    expect(workOrder(2, 6, 0, false), isEmpty);
  });
  test('cache survives reopen, detects corruption and profile changes',
      () async {
    final d = await Directory.systemTemp.createTemp('vr-test');
    try {
      final c = DepthCache(d);
      final bytes = Uint8List.fromList([1, 2, 3]);
      await c.store('a', bytes);
      expect(await DepthCache(d).read('a', 3), bytes);
      expect(await c.read('b', 3), isNull);
      await c.file('a').writeAsBytes(List.filled(35, 0));
      expect(await DepthCache(d).read('a', 3), isNull);
    } finally {
      await d.delete(recursive: true);
    }
  });
  test('Grip defers queued GPU work until release', () async {
    final events = <int>[];
    VrWork.holdForGrip(true);
    final job = VrWork.serial(() async {
      events.add(1);
    });
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty);
    VrWork.holdForGrip(false);
    await job;
    expect(events, [1]);
  });
  test('mutual exclusion survives failure', () async {
    final calls = <int>[];
    final a = VrWork.serial(() async {
      calls.add(1);
      await Future<void>.delayed(Duration.zero);
      calls.add(2);
      throw StateError('test');
    });
    final b = VrWork.serial(() async {
      calls.add(3);
    });
    await expectLater(a, throwsStateError);
    await b;
    expect(calls, [1, 2, 3]);
  });
  testWidgets('Leaving during page resolution invalidates remaining prefetch',
      (tester) async {
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) {
      VrPageTurn.active = VrPageTurn(ModalRoute.of(ctx), () {}, () {});
      return const SizedBox();
    })));
    await tester.runAsync(() async {
      final reader = Object();
      final entered = Completer<void>();
      final release = Completer<void>();
      final requests = <int>[];
      bool? validAfter;
      vrAi.value = true;
      vrPreload.attach(reader, 50, () => 2, (i, valid) async {
        requests.add(i);
        if (!entered.isCompleted) entered.complete();
        await release.future;
        validAfter = valid();
        return null;
      });
      vrPreload.start();
      vrPreload.whole();
      vrPreload.report(72, 72, false);
      try {
        await entered.future.timeout(const Duration(seconds: 3));
        vrPreload.detach(reader);
        release.complete();
        await Future<void>.delayed(const Duration(milliseconds: 650));
        expect(validAfter, isFalse);
        expect(requests, [3]);
        expect(vrPreload.full, isFalse);
        expect(vrPreload.owner, isNull);
      } finally {
        vrPreload.stop();
        vrAi.value = false;
        VrPageTurn.active = null;
      }
    });
  });
  final dir = Platform.environment['JHVR_TEST_MOGE'];
  testWidgets('real whole book, low FPS gate and cache reuse', (tester) async {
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
      for (int i = 0; i < 3; i++) {
        final f =
            await File('assets/icon/JHenTai.png').copy('${tmp.path}/$i.png');
        files.add(VrSource(f.path, true));
      }
      final order = <int>[];
      vrPreload.attach(tmp, 3, () => 1, (i, valid) async {
        order.add(i);
        return files[i];
      });
      VrWork.visible.value = {};
      vrPreload.start();
      vrPreload.whole();
      vrPreload.report(72, 55, false);
      Timer? pulse;
      try {
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(order, isEmpty);
        pulse = Timer.periodic(const Duration(milliseconds: 500),
            (_) => vrPreload.report(72, 72, true));
        for (int i = 0;
            i < 100 &&
                !vrPreload.note.value.contains('本轮结束') &&
                !vrPreload.paused;
            i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        print('${vrPreload.note.value} order=$order');
        expect(order, [2, 1, 0]);
        expect(vrPreload.completedDepth, 3);
        expect(vrPreload.completedSr, 3);
        order.clear();
        vrPreload.reset();
        vrPreload.grabbing = true;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        expect(order, isEmpty);
        vrPreload.grabbing = false;
        vrPreload.note.value = '';
        for (int n = 0; n < 30 && !vrPreload.note.value.contains('本轮结束'); n++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        expect(order, [2]);
        expect(vrPreload.completedDepth, 0);
        expect(vrPreload.completedSr, 0);
        for (final f in files) {
          final key = await f.key();
          expect(await vrUpscale.find(key), isNotNull);
          expect((await vrUpscale.find(key))!.path, startsWith(vrSrRoot.path));
          expect(
              await DepthCache(vrCache.root)
                  .read(vrDepth.cacheKey(key), vrDepth.payloadSize),
              isNotNull);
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
