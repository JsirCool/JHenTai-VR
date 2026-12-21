import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

final vrDepth = DepthManager();

class DepthPage extends StatefulWidget {
  final ui.Image image;
  final Widget child;
  const DepthPage(this.image, this.child, {super.key});
  @override
  State<DepthPage> createState() => _DepthPageState();
}

class _DepthPageState extends State<DepthPage> {
  Uint8List? map;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    vrDepth.pages.add(this);
  }

  @override
  void didUpdateWidget(DepthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.image, oldWidget.image)) {
      map = null;
      failed = false;
    }
  }

  @override
  void dispose() {
    vrDepth.pages.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class DepthManager {
  final pages = <_DepthPageState>{};
  final status = ValueNotifier('等待读取漫画页');
  Process? worker;
  StreamIterator<List<int>>? stream;
  bool busy = false, enabled = false;
  Uint8List? sent;
  int generation = 0;
  void stop() {
    generation++;
    enabled = false;
    worker?.kill();
    worker = null;
    stream = null;
    sent = null;
    for (final page in pages) {
      page.map = null;
      page.failed = false;
    }
    status.value = '等待读取漫画页';
  }

  Future<void> infer(_DepthPageState page) async {
    busy = true;
    final id = generation;
    final original = page.widget.image;
    final source = original.clone();
    try {
      status.value = 'DA3 正在计算深度';
      if (worker == null) {
        final exe = File(Platform.resolvedExecutable)
            .parent
            .uri
            .resolve('depth/DA3.exe')
            .toFilePath();
        final process = await Process.start(exe, []);
        if (id != generation) {
          process.kill();
          return;
        }
        worker = process;
        unawaited(process.stderr.drain<void>());
        stream = StreamIterator(process.stdout);
      }
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
          source,
          Rect.fromLTWH(
              0, 0, source.width.toDouble(), source.height.toDouble()),
          const Rect.fromLTWH(0, 0, 518, 518),
          Paint()..filterQuality = FilterQuality.medium);
      final pic = recorder.endRecording();
      final small = await pic.toImage(518, 518);
      pic.dispose();
      final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      small.dispose();
      if (id != generation) return;
      final input = worker!.stdin;
      final output = stream!;
      input.add(Uint8List.sublistView(data!));
      await input.flush().timeout(const Duration(seconds: 60));
      final map = Uint8List(518 * 518);
      int n = 0;
      while (n < map.length) {
        if (!await output.moveNext().timeout(const Duration(seconds: 60)))
          throw StateError('DA3 stopped');
        final bytes = output.current;
        map.setRange(n, n + bytes.length, bytes);
        n += bytes.length;
      }
      if (id != generation ||
          !page.mounted ||
          !identical(page.widget.image, original)) return;
      page.map = map;
      status.value = '深度已就绪';
    } catch (_) {
      if (id == generation) {
        worker?.kill();
        worker = null;
        stream = null;
        page.failed = true;
        status.value = '推理失败，已保留 2D。关闭后可重试';
      }
    } finally {
      source.dispose();
      busy = false;
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  // Only the most visible page is displaced. Toolbars and settings stay flat.
  Uint8List packet(
      ByteData header, RenderBox boundary, double strength, bool hide) {
    if (!enabled || hide || strength <= 0) return header.buffer.asUint8List();
    _DepthPageState? best;
    Rect? rect;
    double area = 0;
    final bounds = Offset.zero & boundary.size;
    for (final page in pages) {
      if (!page.mounted) continue;
      final box = page.context.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          box.size.isEmpty) continue;
      if (ModalRoute.of(page.context)?.isCurrent == false) continue;
      final r = MatrixUtils.transformRect(
          box.getTransformTo(boundary), Offset.zero & box.size);
      final visible = r.intersect(bounds);
      if (!r.isFinite ||
          visible.isEmpty ||
          visible.width * visible.height <= area) continue;
      best = page;
      rect = r;
      area = visible.width * visible.height;
    }
    if (best == null || rect == null) return header.buffer.asUint8List();
    final map = best.map;
    if (map == null) {
      if (!busy && !best.failed) unawaited(infer(best));
      return header.buffer.asUint8List();
    }
    final w = bounds.width, h = bounds.height;
    header.setFloat32(48, rect.left / w, Endian.little);
    header.setFloat32(52, rect.top / h, Endian.little);
    header.setFloat32(56, rect.width / w, Endian.little);
    header.setFloat32(60, rect.height / h, Endian.little);
    header.setFloat32(64, strength, Endian.little);
    if (identical(sent, map)) return header.buffer.asUint8List();
    sent = map;
    header.setUint32(68, 1, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(map))
        .takeBytes();
  }
}
