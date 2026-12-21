import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

final vrAi = ValueNotifier(false);
final vrAiStatus = ValueNotifier('等待漫画页');

class VrUpscale extends StatefulWidget {
  final ui.Image image;
  final Widget original;
  final Size size;
  final BoxFit fit;
  const VrUpscale(this.image, this.original, this.size, this.fit, {super.key});
  @override
  State<VrUpscale> createState() => _VrUpscaleState();
}

class _VrUpscaleState extends State<VrUpscale> {
  static Future<void> queue = Future.value();
  ui.Image? result;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(VrUpscale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.image, oldWidget.image)) {
      result?.dispose();
      result = null;
      schedule();
    }
  }

  void schedule() {
    final ticket = ++generation;
    queue = queue.then((_) async {
      if (!mounted || ticket != generation || !vrAi.value) return;
      Directory? dir;
      ui.Image? image;
      try {
        image = widget.image.clone();
        if (image.width * image.height > 4194304 ||
            image.width > 4096 ||
            image.height > 4096) {
          vrAiStatus.value = '大图保留原图';
          return;
        }
        vrAiStatus.value = 'GPU 处理中';
        dir = await Directory.systemTemp.createTemp('jhvr-');
        final src = File.fromUri(dir.uri.resolve('in.png'));
        final dst = File.fromUri(dir.uri.resolve('out.png'));
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await src.writeAsBytes(bytes!.buffer.asUint8List());
        final exe = File(Platform.resolvedExecutable)
            .parent
            .uri
            .resolve('ai/realcugan-ncnn-vulkan.exe')
            .toFilePath();
        final job = await Process.run(
            exe,
            [
              '-i',
              src.path,
              '-o',
              dst.path,
              '-s',
              '2',
              '-n',
              '0',
              '-m',
              'models-se',
              '-t',
              '256'
            ],
            stdoutEncoding: null,
            stderrEncoding: null);
        if (job.exitCode != 0 || !await dst.exists())
          throw StateError('Real-CUGAN');
        if (!mounted || generation != ticket || !vrAi.value) return;
        final codec = await ui.instantiateImageCodec(await dst.readAsBytes());
        try {
          final frame = await codec.getNextFrame();
          if (!mounted || generation != ticket) {
            frame.image.dispose();
            return;
          }
          setState(() => result = frame.image);
          vrAiStatus.value =
              '已放大至 ${frame.image.width} × ${frame.image.height}';
        } finally {
          codec.dispose();
        }
      } catch (_) {
        vrAiStatus.value = '处理失败，使用原图';
      } finally {
        image?.dispose();
        if (dir != null) {
          try {
            await dir.delete(recursive: true);
          } on FileSystemException {/* Best effort. */}
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => result == null
      ? widget.original
      : RawImage(
          image: result,
          width: widget.size.width,
          height: widget.size.height,
          fit: widget.fit,
          filterQuality: FilterQuality.medium);

  @override
  void dispose() {
    result?.dispose();
    super.dispose();
  }
}
