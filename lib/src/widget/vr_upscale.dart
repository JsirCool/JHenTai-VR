import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'vr_work.dart';

final vrAi = ValueNotifier(false);
final vrAiStatus = ValueNotifier('等待漫画页');
final vrUpscale = UpscaleStore();

typedef SrInput = ({String key, Uint8List bytes, String ext});

class UpscaleStore {
  @visibleForTesting
  String? testExe;
  Process? _resident;
  StreamIterator<List<int>>? _ack;
  bool get resident => _resident != null;
  final _raw = <String, (int, int)>{};
  final _hot = <String, ui.Image>{};
  final primed = ValueNotifier<String?>(null);
  int _memory = 0;
  void _shutdown() {
    _resident?.kill();
    _resident = null;
    _ack = null;
  }

  // Called in the shared queue when the VR session starts.
  Future<void> warmup() async {
    if (resident) return;
    try {
      final ai = File(testExe ??
              File(Platform.resolvedExecutable)
                  .parent
                  .uri
                  .resolve('ai/realcugan-ncnn-vulkan.exe')
                  .toFilePath())
          .parent;
      final exe = File.fromUri(ai.uri.resolve('JhSr.exe'));
      if (!await exe.exists()) return;
      await vrSrRoot.create(recursive: true);
      final dir = _dir ??= await vrSrRoot.createTemp('jhvr-sr-');
      final worker = await Process.start(
          exe.path, [ai.uri.resolve('models-se/up2x-no-denoise').toFilePath()],
          workingDirectory: dir.path);
      _resident = worker;
      _ack = StreamIterator(worker.stdout);
      unawaited(worker.stdin.done.catchError((Object _) {}));
      unawaited(worker.stderr.drain<void>());
      unawaited(worker.exitCode.then((_) {
        if (identical(worker, _resident)) _shutdown();
      }));
    } catch (_) {
      _shutdown();
    }
  }

  Future<File?> _process(
      ui.Image image, String key, bool Function() valid) async {
    final dir = _dir!;
    final worker = _resident!;
    final response = _ack!;
    final src = File.fromUri(dir.uri.resolve('page.rgba'));
    final dst = File.fromUri(dir.uri.resolve('page.bgra'));
    final w = image.width, h = image.height;
    try {
      final data =
          await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (!valid()) return null;
      await src.writeAsBytes(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (!valid()) return null;
      final size = ByteData(8)
        ..setUint32(0, w, Endian.little)
        ..setUint32(4, h, Endian.little);
      worker.stdin.add(size.buffer.asUint8List());
      // Finish a single submitted page even when the user turns to it.
      if (!await response.moveNext().timeout(const Duration(seconds: 20)) ||
          response.current.length != 1 ||
          response.current.first != 1 ||
          await dst.length() != w * h * 16) throw StateError('Bad SR response');
      final file = await dst.rename(dir.uri.resolve('$key.bgra').toFilePath());
      _raw[key] = (w * 2, h * 2);
      await _publish(dir, key, file);
      return file;
    } finally {
      if (await src.exists()) await src.delete();
    }
  }

  ui.Image? hot(String key) => _hot[key]?.clone();
  Future<ui.Image> decode(String key, File file) async {
    final hit = hot(key);
    if (hit != null) return hit;
    final shape = _raw[key];
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    try {
      final desc = shape == null
          ? await ui.ImageDescriptor.encoded(buffer)
          : ui.ImageDescriptor.raw(buffer,
              width: shape.$1,
              height: shape.$2,
              pixelFormat: ui.PixelFormat.bgra8888);
      try {
        final codec = await desc.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        desc.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> prime(String key) async {
    if (_hot.containsKey(key)) return;
    final dir = _dir;
    final file = await find(key);
    if (file == null) return;
    final image = await decode(key, file);
    if (dir != _dir || _hot.containsKey(key)) {
      image.dispose();
      return;
    }
    _hot[key] = image;
    _memory += image.width * image.height * 4;
    primed.value = key;
    while (_hot.length > 4 || _memory > 128 * 1024 * 1024) {
      final old = _hot.remove(_hot.keys.first)!;
      _memory -= old.width * old.height * 4;
      old.dispose();
    }
  }

  String _name(String key) => _raw.containsKey(key) ? '$key.bgra' : '$key.png';
  Directory? _dir;
  Process? _job;
  int _generation = 0;
  void cancelCurrent() {
    _generation++;
    _job?.kill();
  }

  final _sizes = <String, int>{};
  int _bytes = 0;
  Future<File?> find(String key) async {
    if (_dir == null || !_sizes.containsKey(key)) return null;
    final f = File.fromUri(_dir!.uri.resolve(_name(key)));
    if (!await f.exists()) return null;
    final size = _sizes.remove(key);
    if (size == null) return null;
    _sizes[key] = size;
    return f;
  }

  Future<void> clear() async {
    final dir = _dir;
    final exited = _resident?.exitCode;
    _shutdown();
    for (final image in _hot.values) {
      image.dispose();
    }
    primed.value = null;
    _hot.clear();
    _memory = 0;
    _raw.clear();
    _dir = null;
    _sizes.clear();
    _bytes = 0;
    // Windows holds the worker's current directory until the process exits.
    if (exited != null)
      await exited.timeout(const Duration(seconds: 3), onTimeout: () => -1);
    if (dir != null) {
      for (int attempt = 0; await dir.exists(); attempt++) {
        try {
          await dir.delete(recursive: true);
          break;
        } on FileSystemException {
          if (attempt >= 3) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    }
  }

  bool eligible(ui.Image image) =>
      image.width * image.height <= 4194304 &&
      image.width <= 4096 &&
      image.height <= 4096;

  String? extension(Uint8List? encoded) {
    final isPng = encoded != null &&
        encoded.length > 24 &&
        encoded[0] == 137 &&
        encoded[1] == 80 &&
        encoded[2] == 78 &&
        encoded[3] == 71;
    final isJfif = encoded != null &&
        encoded.length > 12 &&
        encoded[0] == 255 &&
        encoded[1] == 216 &&
        encoded[2] == 255 &&
        encoded[3] == 224 &&
        encoded[6] == 74 &&
        encoded[7] == 70 &&
        encoded[8] == 73 &&
        encoded[9] == 70 &&
        !String.fromCharCodes(encoded.take(65536)).contains('Exif');

    return isPng
        ? 'png'
        : isJfif
            ? 'jpg'
            : null;
  }

  Future<int> _run(
      String input, String output, int id, bool Function() valid) async {
    final exe = testExe ??
        File(Platform.resolvedExecutable)
            .parent
            .uri
            .resolve('ai/realcugan-ncnn-vulkan.exe')
            .toFilePath();
    final job = await Process.start(exe, [
      '-i',
      input,
      '-o',
      output,
      '-s',
      '2',
      '-n',
      '0',
      '-m',
      'models-se',
      '-t',
      '256',
      '-j',
      '1:1:1',
      '-f',
      'png'
    ]);
    unawaited(job.stdout.drain<void>());
    unawaited(job.stderr.drain<void>());
    _job = job;
    if (_generation != id || !valid()) job.kill();
    final watch = Timer.periodic(const Duration(milliseconds: 75), (_) {
      if (id != _generation || !valid()) job.kill();
    });
    try {
      return await job.exitCode.timeout(const Duration(seconds: 90),
          onTimeout: () {
        job.kill();
        return -1;
      });
    } finally {
      watch.cancel();
      _job = null;
    }
  }

  Future<void> _publish(Directory dir, String key, File dst) async {
    _bytes -= _sizes.remove(key) ?? 0;
    _bytes += _sizes[key] = await dst.length();
    while (_bytes > 2 * 1024 * 1024 * 1024 && _sizes.length > 1) {
      final old = _sizes.keys.first;
      final file = File.fromUri(dir.uri.resolve(_name(old)));
      if (await file.exists()) await file.delete();
      _bytes -= _sizes.remove(old)!;
      _raw.remove(old);
    }
  }

  Future<Set<int>> batch(Map<int, SrInput> jobs, bool Function() valid) async {
    final id = _generation;
    final done = <int>{};
    await vrSrRoot.create(recursive: true);
    final dir = _dir ??= await vrSrRoot.createTemp('jhvr-sr-');
    final temp = await dir.createTemp('batch-');
    try {
      final input = await Directory.fromUri(temp.uri.resolve('in/')).create();
      final output = await Directory.fromUri(temp.uri.resolve('out/')).create();
      for (final e in jobs.entries) {
        if (!valid()) return done;
        if (await find(e.value.key) != null) {
          done.add(e.key);
          continue;
        }
        await File.fromUri(input.uri.resolve('${e.key}.${e.value.ext}'))
            .writeAsBytes(e.value.bytes);
      }
      if (done.length == jobs.length || !valid()) return done;
      if (await _run(input.path, output.path, id, valid) != 0 ||
          id != _generation) return done;
      for (final e in jobs.entries) {
        if (done.contains(e.key)) continue;
        final file = File.fromUri(output.uri.resolve('${e.key}.png'));
        if (!await file.exists() || await file.length() == 0) continue;
        final key = e.value.key;
        final dst = await file.rename(dir.uri.resolve('$key.png').toFilePath());
        await _publish(dir, key, dst);
        done.add(e.key);
      }
      return done;
    } finally {
      await temp.delete(recursive: true);
    }
  }

  // Call only inside the shared GPU queue.
  Future<File?> generate(ui.Image image, String key, bool Function() valid,
      {Uint8List? encoded}) async {
    final id = _generation;
    final cached = await find(key);
    if (cached != null || !eligible(image) || !valid()) return cached;
    if (resident) {
      try {
        return await _process(image, key, valid);
      } catch (_) {
        _shutdown();
        _raw.remove(key);
        if (!valid()) return null;
      }
    }
    if (_dir == null) await vrSrRoot.create(recursive: true);
    final dir = _dir ??= await vrSrRoot.createTemp('jhvr-sr-');
    // Reuse bytes already fetched for preloading. Decode and re-encode for
    // formats with possible orientation metadata or unsupported containers.
    final ext = extension(encoded);
    final src =
        File.fromUri(dir.uri.resolve(ext == 'jpg' ? 'input.jpg' : 'input.png'));
    final dst = File.fromUri(dir.uri.resolve('$key.png'));
    try {
      final bytes = ext != null
          ? encoded!
          : (await image.toByteData(format: ui.ImageByteFormat.png))!
              .buffer
              .asUint8List();
      if (!valid()) return null;
      await src.writeAsBytes(bytes);
      if (!valid()) return null;
      final code = await _run(src.path, dst.path, id, valid);
      if (id != _generation || !valid()) return null;
      if (code != 0 || !await dst.exists()) throw StateError('Real-CUGAN');
      await _publish(dir, key, dst);
      return dst;
    } finally {
      _job = null;
      if (await src.exists()) await src.delete();
    }
  }
}

class VrUpscale extends StatefulWidget {
  final ui.Image image;
  final Widget original;
  final Size size;
  final BoxFit fit;
  final VrSource source;
  const VrUpscale(this.image, this.original, this.size, this.fit, this.source,
      {super.key});
  @override
  State<VrUpscale> createState() => _VrUpscaleState();
}

class _VrUpscaleState extends State<VrUpscale> {
  ui.Image? result;
  String? resolved;
  bool blend = false;
  int generation = 0;
  bool queued = false;
  bool get visible =>
      mounted && vrAi.value && VrWork.visible.value.contains(widget.source.id);
  @override
  void initState() {
    super.initState();
    vrUpscale.primed.addListener(onPrimed);
    VrWork.visible.addListener(schedule);
    hydrate();
  }

  @override
  void didUpdateWidget(VrUpscale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.image, oldWidget.image) ||
        widget.source.id != oldWidget.source.id ||
        widget.source.hash != oldWidget.source.hash) {
      generation++;
      queued = false;
      result?.dispose();
      result = null;
      hydrate();
    }
  }

  void onPrimed() {
    final key = resolved;
    if (!mounted ||
        result != null ||
        key == null ||
        key != vrUpscale.primed.value) return;
    final image = vrUpscale.hot(key);
    if (image != null)
      setState(() {
        blend = visible;
        result = image;
      });
  }

  void hydrate() {
    blend = false;
    resolved = null;
    final source = widget.source;
    if (!source.local) {
      resolved = source.networkKey;
      result = vrUpscale.hot(resolved!);
    } else {
      final ticket = generation;
      unawaited(source.key().then((key) {
        if (!mounted || generation != ticket || result != null) return;
        resolved = key;
        final image = vrUpscale.hot(key);
        if (image != null) setState(() => result = image);
      }).catchError((Object _) {}));
    }
    schedule();
  }

  void schedule() {
    if (!visible) return;
    if (result != null) {
      if (!blend)
        Future.microtask(() {
          if (visible && result != null)
            vrAiStatus.value = '预加载命中 · ${result!.width} × ${result!.height}';
        });
      return;
    }
    if (queued) return;
    queued = true;
    final ticket = generation;
    bool valid() => visible && ticket == generation && result == null;
    Future.microtask(() async {
      try {
        if (!valid()) return;
        if (!vrUpscale.eligible(widget.image)) {
          vrAiStatus.value = '大图保留原图';
          return;
        }
        final key = await widget.source.key();
        if (!valid()) return;
        var f = await vrUpscale.find(key);
        final hit = f != null;
        if (f == null && valid()) {
          // Give visible depth a chance to enter the shared queue before starting
          // a Vulkan process for a passing page.
          if (!vrUpscale.resident)
            await Future<void>.delayed(const Duration(milliseconds: 180));
          if (!valid()) return;
          vrAiStatus.value = 'GPU 处理中';
          f = await VrWork.serial(() async {
            if (!valid()) return null;
            final image = widget.image.clone();
            try {
              return await vrUpscale.generate(image, key, valid);
            } finally {
              image.dispose();
            }
          });
        }
        if (f == null || !valid()) return;
        final frame = await vrUpscale.decode(key, f);
        if (!valid()) {
          frame.dispose();
          return;
        }
        setState(() {
          blend = !hit;
          result = frame;
        });
        vrAiStatus.value =
            '${hit ? "预加载命中" : "已放大"} · ${frame.width} × ${frame.height}';
      } catch (_) {
        if (valid()) vrAiStatus.value = '处理失败，使用原图';
      } finally {
        if (ticket == generation) queued = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = result;
    if (image == null) return widget.original;
    final sharp = RawImage(
        image: image,
        width: widget.size.width,
        height: widget.size.height,
        fit: widget.fit,
        filterQuality: FilterQuality.medium);
    if (!blend) return sharp;
    return TweenAnimationBuilder<double>(
        key: ValueKey(generation),
        duration: const Duration(milliseconds: 110),
        tween: Tween(begin: 0.0, end: 1.0),
        child: sharp,
        builder: (_, opacity, child) => opacity >= 1
            ? child!
            : Stack(alignment: Alignment.center, children: [
                widget.original,
                Opacity(opacity: opacity, child: child)
              ]));
  }

  @override
  void dispose() {
    vrUpscale.primed.removeListener(onPrimed);
    VrWork.visible.removeListener(schedule);
    generation++;
    result?.dispose();
    super.dispose();
  }
}
