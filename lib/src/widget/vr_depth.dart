import 'dart:async';
import 'vr_work.dart';
import 'vr_upscale.dart';
import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

class _LowVram implements Exception {
  const _LowVram();
}

final vrDepth = DepthManager();

class DepthPage extends StatefulWidget {
  final ui.Image image;
  final Widget child;
  final VrSource? source;
  const DepthPage(this.image, this.child, {this.source, super.key});
  @override
  State<DepthPage> createState() => _DepthPageState();
}

class _DepthPageState extends State<DepthPage> {
  Object? loading;
  Uint8List? map;
  String? receipt;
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
      loading = null;
      receipt = null;
      map = null;
      failed = false;
    }
  }

  @override
  void dispose() {
    if (identical(vrDepth._target, this)) vrDepth._target = null;
    vrDepth.pages.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class DepthManager {
  final pages = <_DepthPageState>{};
  final status = ValueNotifier('等待读取漫画页');
  @visibleForTesting
  Uri depthDir = File(Platform.resolvedExecutable).parent.uri.resolve('depth/');
  late final mogeConfig = File.fromUri(depthDir.resolve('moge3/python.txt'));
  late final hasMoge = mogeConfig.existsSync() &&
      File.fromUri(depthDir.resolve('moge3/model.pt')).existsSync() &&
      File.fromUri(depthDir.resolve('moge_worker.py')).existsSync();
  late bool useMoge = hasMoge;
  late final hasGiant =
      hasMoge && File.fromUri(depthDir.resolve('moge3/vitg.pt')).existsSync();
  late final hasSharp = const bool.fromEnvironment('JHVR_RESEARCH') &&
      mogeConfig.existsSync() &&
      [
        'sharp_worker.py',
        'sharp/model.pt',
        'sharp/src/sharp/models/__init__.py'
      ].every((path) => File.fromUri(depthDir.resolve(path)).existsSync());
  bool sharp = false;
  bool _gs = false;
  bool sharpFast = true;
  void setSharpFast(bool value) {
    if (sharpFast == value) return;
    final active = enabled;
    if (sharp) stop(reuseSharp: true);
    sharpFast = value;
    enabled = active;
  }

  bool get gs => sharp && _gs;
  int get payloadSize =>
      sideLength * sideLength + (gs ? 384 * 384 * 2 * 32 : 0);
  void selectSharp({bool scene = false}) {
    if (!hasSharp || (sharp && scene == gs)) return;
    final active = enabled;
    stop(reuseSharp: true);
    sharp = true;
    _gs = scene;
    useMoge = true;
    enabled = active;
  }

  late bool giant = hasGiant;
  late int steps = giant ? 5 : 3;
  late int level = giant ? 9 : 7;
  String get variant => gs
      ? 'GS'
      : sharp
          ? 'S'
          : giant
              ? 'G'
              : 'L';
  String get modelName => gs
      ? "SHARP 3DGS"
      : sharp
          ? "Apple SHARP"
          : useMoge
              ? 'MoGe-3 ViT-$variant (K=$steps)'
              : 'DA3 Mono Large';

  void configure(
      {required bool useG, required int refine, required int resolution}) {
    if (!hasMoge || (useG && !hasGiant)) return;
    if (!sharp &&
        useMoge &&
        useG == giant &&
        steps == refine &&
        level == resolution) return;
    final running = enabled;
    stop();
    sharp = false;
    giant = useG;
    useMoge = true;
    steps = refine.clamp(0, 7);
    level = resolution.clamp(0, 9);
    enabled = running;
  }

  void selectMoge(bool value) {
    if (value == useMoge || (value && !hasMoge)) return;
    final active = enabled;
    stop();
    sharp = false;
    useMoge = value;
    enabled = active;
  }

  Process? worker;
  StreamIterator<List<int>>? stream;
  int _pendingPages = 0;
  bool get busy => _pendingPages > 0;
  _DepthPageState? _target;
  bool enabled = false;
  Uint8List? sent;
  int generation = 0;
  bool _inFlight = false;
  Future<void>? _retired;
  void _retire() {
    final old = worker;
    worker = null;
    stream = null;
    if (old == null) return;
    old.kill();
    _retired = old.exitCode
        .timeout(const Duration(seconds: 5), onTimeout: () => -1)
        .then<void>((_) {});
  }

  void leaveBook() {
    final wasEnabled = enabled;
    stop(keepIdle: true);
    enabled = wasEnabled;
    VrWork.visible.value = {};
  }

  void stop({bool reuseSharp = false, bool keepIdle = false}) {
    generation++;
    enabled = false;
    if (_inFlight || !(keepIdle || (reuseSharp && sharp))) _retire();
    _starting = null;
    sent = null;
    for (final page in pages) {
      page.loading = null;
      page.map = null;
      page.receipt = null;
      page.failed = false;
    }
    status.value = '等待读取漫画页';
  }

  String get profile => sharp && sharpFast
      ? (gs ? 'sharp-gs-fast-v1' : 'sharp-reference-fast-v1')
      : gs
          ? "sharp-gs-v2"
          : sharp
              ? "sharp-reference-v2"
              : useMoge
                  ? 'moge3-$variant-$steps-$level-v2'
                  : 'da3-mono-v1';
  int get sideLength => useMoge && (giant || sharp) ? 840 : 518;
  String cacheKey(String key) => '$profile:$key';
  Future<Uint8List?> cached(String key) =>
      vrCache.read(cacheKey(key), payloadSize);

  Future<void>? _starting;
  Future<void> _ensureWorker(int id) async {
    if (worker != null) return;
    final task = _starting ??= _launch(id);
    try {
      await task;
    } finally {
      if (identical(_starting, task)) _starting = null;
    }
  }

  void warmup() {
    if (!enabled || !useMoge || worker != null) return;
    unawaited(_ensureWorker(generation).catchError((Object _) {}));
  }

  Future<void> _launch(int id) async {
    if (_retired != null) await _retired;
    if (id != generation) throw StateError('superseded worker');
    final process = useMoge
        ? await Process.start((await mogeConfig.readAsString()).trim(), [
            '-I',
            if (sharp) ...[
              depthDir.resolve('sharp_worker.py').toFilePath(),
              if (sharpFast) '--fast',
              if (gs) '--gs'
            ] else ...[
              depthDir.resolve('moge_worker.py').toFilePath(),
              variant,
              '$steps',
              '$level'
            ]
          ])
        : await Process.start(depthDir.resolve('DA3.exe').toFilePath(), []);
    if (id != generation) {
      process.kill();
      throw StateError("stale worker");
    }
    worker = process;
    unawaited(process.stdin.done.catchError((Object _) {}));
    unawaited(process.stderr.drain<void>());
    stream = StreamIterator(process.stdout);
  }

  Future<(Uint8List, String)> _compute(ui.Image source, int id,
      {bool foreground = false}) async {
    if (id != generation) throw StateError('cancelled page');
    _inFlight = true;
    try {
      await _ensureWorker(id);
      if (id != generation) throw StateError('stale worker');
      final moge = useMoge;
      final side = sideLength;
      final ratio =
          moge ? (source.width / source.height).clamp(1 / 3, 3.0) : 1.0;
      final w = (side * math.sqrt(ratio)).round(),
          h = (side / math.sqrt(ratio)).round();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
          source,
          Rect.fromLTWH(
              0, 0, source.width.toDouble(), source.height.toDouble()),
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..filterQuality = FilterQuality.medium);
      final pic = recorder.endRecording();
      final small = await pic.toImage(w, h);
      pic.dispose();
      final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      small.dispose();
      if (id != generation) throw StateError("stale frame");
      final input = worker!.stdin;
      final output = stream!;
      if (moge) {
        final dims = ByteData(8)
          ..setUint32(
              0,
              w |
                  (sharp
                      ? (4 |
                              (foreground ? 8 : 0) |
                              (gs ? 2 : 0) |
                              (sharpFast ? 1 : 0)) <<
                          16
                      : 0),
              Endian.little)
          ..setUint32(4, h, Endian.little);
        input.add(dims.buffer.asUint8List());
      }
      input.add(Uint8List.sublistView(data!));
      await input.flush().timeout(const Duration(seconds: 120));
      final map = Uint8List(payloadSize + (moge ? 16 : 0));
      int n = 0;
      while (n < map.length) {
        if (!await output.moveNext().timeout(const Duration(seconds: 120)))
          throw StateError('$modelName stopped');
        final bytes = output.current;
        map.setRange(n, n + bytes.length, bytes);
        if (sharp &&
            n < 4 &&
            n + bytes.length >= 4 &&
            String.fromCharCodes(map.take(4)) == 'LOWM') {
          throw const _LowVram();
        }
        n += bytes.length;
      }
      if (id != generation) throw StateError('superseded result');
      if (moge) {
        final info = ByteData.sublistView(map);
        if (String.fromCharCodes(map.take(4)) !=
                (gs
                    ? 'GS3D'
                    : sharp
                        ? 'SHRP'
                        : 'MG3$variant') ||
            map[4] != (sharp ? (sharpFast ? 1 : 0) : steps) ||
            (sharp ? map[5] > (foreground ? 1 : 0) : map[5] != level) ||
            info.getUint16(6, Endian.little) != side) {
          throw StateError('Depth worker settings mismatch');
        }
        return (
          Uint8List.sublistView(map, 16),
          (sharp
                  ? 'Apple SHARP · ${map[5] == 1 ? '同页复用 · ' : ''}${gs ? '3DGS' : '参考视角'} · ${sharpFast ? '快速' : '原画质'}'
                  : 'ViT-$variant · 细化 $steps/$steps · 等级 $level') +
              ' · ${info.getUint32(8, Endian.little)} ms · ${info.getUint32(12, Endian.little)} MiB'
        );
      } else {
        return (map, 'DA3 Mono Large · DirectML · 518²');
      }
    } catch (_) {
      if (id == generation) _retire();
      rethrow;
    } finally {
      _inFlight = false;
    }
  }

  Future<bool> prepare(
      ui.Image image, String key, bool Function() valid) async {
    final id = generation;
    final dst = cacheKey(key);
    return VrWork.serial(() async {
      if (!valid() || !enabled || generation != id) return false;
      if (await cached(key) != null) return true;
      if (!valid() || generation != id) return false;
      final result = await _compute(image, id);
      if (id != generation) return false;
      await vrCache.store(dst, result.$1);
      return true;
    });
  }

  Future<void> infer(_DepthPageState page) async {
    final ticket = Object();
    page.loading = ticket;
    _pendingPages++;
    final id = generation;
    final original = page.widget.image;
    final source = original.clone();
    final asset = page.widget.source;
    bool valid() =>
        id == generation &&
        identical(page.loading, ticket) &&
        page.mounted &&
        identical(page.widget.image, original);
    try {
      String? key;
      try {
        key = await asset?.key();
      } on FileSystemException {
        key = null;
      }
      if (!valid()) return;
      final dst = key == null ? null : cacheKey(key);
      Future<bool> restore() async {
        if (key == null) return false;
        final hit = await cached(key);
        if (!valid()) return true;
        if (hit == null) return false;
        page.map = hit;
        status.value = page.receipt =
            '$modelName · 缓存命中 · ${sharp ? (sharpFast ? '快速' : '原画质') : (useMoge ? variant : 'DA3')}';
        WidgetsBinding.instance.scheduleFrame();
        return true;
      }

      if (await restore() || !valid()) return;
      status.value = '$modelName 正在计算深度';
      // Let the visible page submit its short SR request before a cold depth model.
      if (vrAi.value && vrUpscale.resident && asset != null) {
        await Future<void>.delayed(const Duration(milliseconds: 8));
        if (!valid() || !identical(page, _target)) return;
      }
      await VrWork.serial(() async {
        if (!valid() ||
            !identical(page, _target) ||
            await restore() ||
            !valid() ||
            !identical(page, _target)) return;
        if (asset != null && !VrWork.visible.value.contains(asset.id)) return;
        final result = await _compute(source, id, foreground: true);
        if (valid()) {
          page.map = result.$1;
          page.receipt = result.$2;
          if (identical(page, _target)) status.value = result.$2;
          WidgetsBinding.instance.scheduleFrame();
        }
        if (dst != null && valid()) {
          try {
            await vrCache.store(dst, result.$1);
          } on FileSystemException {
            if (valid()) status.value = page.receipt = '深度已就绪，磁盘缓存写入失败';
          }
        }
      });
    } catch (error) {
      if (valid()) {
        page.failed = true;
        status.value = error is _LowVram
            ? 'SHARP 显存余量不足，保留 2D。释放显存后切换模型重试'
            : '$modelName 失败，保留 2D。可切换模型重试';
      }
    } finally {
      source.dispose();
      if (identical(page.loading, ticket)) page.loading = null;
      _pendingPages--;
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  // Only the most visible page is displaced. Toolbars and settings stay flat.
  Uint8List packet(
      ByteData header, RenderBox boundary, double strength, bool hide) {
    if (hide) {
      _target = null;
      return header.buffer.asUint8List();
    }
    final visibleKeys = <String>{};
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
      if (r.isFinite && !visible.isEmpty && page.widget.source != null)
        visibleKeys.add(page.widget.source!.id);
      if (!r.isFinite ||
          visible.isEmpty ||
          visible.width * visible.height <= area) continue;
      best = page;
      rect = r;
      area = visible.width * visible.height;
    }
    final last = VrWork.visible.value;
    if (last.length != visibleKeys.length || !last.containsAll(visibleKeys))
      VrWork.visible.value = visibleKeys;
    _target = enabled && strength > 0 ? best : null;
    if (!enabled || strength <= 0 || best == null || rect == null)
      return header.buffer.asUint8List();
    final map = best.map;
    if (map == null) {
      if (best.loading == null && !best.failed) unawaited(infer(best));
      return header.buffer.asUint8List();
    }
    if (best.receipt != null) status.value = best.receipt!;
    final w = bounds.width, h = bounds.height;
    header.setFloat32(48, rect.left / w, Endian.little);
    header.setFloat32(52, rect.top / h, Endian.little);
    header.setFloat32(56, rect.width / w, Endian.little);
    header.setFloat32(60, rect.height / h, Endian.little);
    header.setFloat32(64, strength, Endian.little);
    if (identical(sent, map)) return header.buffer.asUint8List();
    sent = map;
    header.setUint32(
        68,
        gs
            ? 841
            : map.length == 840 * 840
                ? 840
                : 1,
        Endian.little);
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(map))
        .takeBytes();
  }
}
