import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'vr_depth.dart';
import 'vr_page_turn.dart';
import 'vr_upscale.dart';
import 'vr_work.dart';

final vrPreload = VrPreload();

Iterable<int> workOrder(int current, int count, int ahead, bool whole) sync* {
  if (current < 0 || current >= count) return;
  for (int i = current + 1; i < min(count, current + 1 + ahead); i++) yield i;
  if (whole) {
    yield current;
    for (int i = current + 1 + ahead; i < count; i++) yield i;
    for (int i = 0; i < current; i++) yield i;
  }
}

class VrPreload {
  Object? owner;
  late int Function() position;
  late Future<VrSource?> Function(int, bool Function()) resolve;
  int count = 0, ahead = 5;
  bool focused = true, grabbing = false;
  Timer? _cleanup;
  bool full = false, paused = false, overlay = false;
  int completedDepth = 0, completedSr = 0;
  final note = ValueNotifier('等待读取漫画');
  final _keys = <int, String>{};
  final _batch = <int, SrInput>{};
  final _single = <int>{};
  final _done = <int>{}, _failed = <int>{};
  String _profile = '';
  int _epoch = 0, _last = -1;
  final _clock = Stopwatch()..start();
  int get _now => _clock.elapsedMilliseconds;
  int _goodReports = 0;
  int _resume = 0, _stats = -10000, _badUntil = 0;
  Timer? _timer, _next;
  bool _working = false;
  void attach(Object reader, int total, int Function() current,
      Future<VrSource?> Function(int, bool Function()) loader) {
    if (!identical(owner, reader)) {
      if (owner != null) {
        vrDepth.leaveBook();
        vrUpscale.cancelCurrent();
      }
      reset();
    }
    owner = reader;
    count = total;
    position = current;
    resolve = loader;
  }

  void detach(Object reader) {
    if (identical(owner, reader)) {
      owner = null;
      vrDepth.leaveBook();
      vrUpscale.cancelCurrent();
      reset();
    }
  }

  void reset() {
    _epoch++;
    full = false;
    paused = false;
    completedDepth = completedSr = 0;
    _last = -1;
    _keys.clear();
    _batch.clear();
    _single.clear();
    _done.clear();
    _failed.clear();
    _profile = profile;
  }

  String get profile =>
      '${vrDepth.enabled ? vrDepth.profile : "2d"}:${vrAi.value}';
  void start() {
    reset();
    if (vrAi.value) unawaited(VrWork.serial(vrUpscale.warmup));
    _stats = -10000;
    focused = true;
    grabbing = false;
    _cleanup?.cancel();
    unawaited(vrCache.expire(7));
    _cleanup = Timer.periodic(
        const Duration(hours: 1), (_) => unawaited(vrCache.expire(7)));
    _goodReports = 0;
    _badUntil = 0;
    overlay = false;
    _next?.cancel();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 60), (_) => _tick());
  }

  void stop() {
    vrUpscale.cancelCurrent();
    _cleanup?.cancel();
    _next?.cancel();
    _timer?.cancel();
    _timer = null;
    reset();
    VrWork.visible.value = {};
    unawaited(VrWork.serial(vrUpscale.clear).catchError((Object _) {}));
  }

  void interact() {
    _resume = max(_resume, _now + 240);
  }

  void report(int hz, int fps, bool moving) {
    _stats = _now;
    // Window animation is not input. Grab, turn and scroll suspend separately.
    if (fps < (hz > 0 ? hz * (vrDepth.sharp ? .97 : .90) : 55)) {
      _goodReports = 0;
      _badUntil = _now + (vrDepth.sharp ? 8000 : 4000);
    } else if (++_goodReports >= 4) {
      _badUntil = 0;
    }
  }

  void whole() {
    reset();
    full = true;
    note.value = '关闭设置后开始，在线漫画会消耗流量和访问额度';
  }

  void cancel() {
    reset();
    paused = true;
    note.value = '已停止，已完成的缓存保留';
  }

  void togglePause() {
    paused = !paused;
    if (!paused) _failed.clear();
    _epoch++;
    interact();
  }

  bool get ready =>
      owner != null &&
      _timer != null &&
      !paused &&
      focused &&
      !grabbing &&
      !overlay &&
      VrPageTurn.available(false) &&
      _now >= _resume &&
      _now >= _badUntil &&
      _now - _stats < 4000 &&
      count > 0;
  Future<void> _tick() async {
    if (_working || _timer == null) return;
    if (owner == null) {
      note.value = '等待读取漫画';
      return;
    }
    if (profile != _profile) {
      final keepPaused = paused, keepWhole = full;
      reset();
      paused = keepPaused;
      full = keepWhole;
    }
    final current = position();
    if (current != _last) {
      if (_last >= 0 && vrAi.value && ahead > 0) {
        for (int i = current + 1; i <= current + min(ahead, 3); i++) {
          final key = _keys[i];
          if (key != null && _done.contains(i)) {
            unawaited(vrUpscale.prime(key).catchError((Object _) {}));
          }
        }
      }
      _last = current;
      interact();
    }
    if (!vrDepth.enabled && !vrAi.value) {
      note.value = '请先开启立体漫画或 AI 超分';
      return;
    }
    if (paused) {
      note.value = '已暂停 · 已处理 ${_done.length} 页';
      return;
    }
    final order = workOrder(current, count, ahead, full);
    _batch
        .removeWhere((i, _) => !full && (i <= current || i > current + ahead));
    final todo = order.where((i) =>
        !_batch.containsKey(i) && !_done.contains(i) && !_failed.contains(i));
    final label = full
        ? '整本 ${_done.length}/$count'
        : '后续 ${order.where(_done.contains).length}/${order.length}';
    final failed = _failed.isEmpty ? '' : ' · 跳过 ${_failed.length}';
    if (todo.isEmpty && _batch.isEmpty) {
      note.value = '$label$failed · 本轮结束';
      return;
    }
    if (!ready || VrWork.pending > 0 || vrDepth.busy) {
      final reason = overlay
          ? '关闭面板后继续'
          : _now < _badUntil
              ? '帧率保护'
              : grabbing
                  ? '拖动中'
                  : !focused
                      ? '等待 VR 焦点'
                      : _now - _stats >= 4000
                          ? '等待帧率报告'
                          : !VrPageTurn.available(false)
                              ? '等待读图界面'
                              : '等待空闲';
      note.value = '$label$failed · $reason';
      return;
    }
    final epoch = _epoch;
    if (_batch.isNotEmpty &&
        (todo.isEmpty ||
            _batch.length >= 5 ||
            _batch.values.fold<int>(0, (n, x) => n + x.bytes.length) >=
                24 * 1024 * 1024)) {
      _working = true;
      final jobs = Map.of(_batch);
      bool active() =>
          epoch == _epoch &&
          !vrDepth.busy &&
          profile == _profile &&
          ready &&
          position() == current &&
          jobs.keys.every((i) => full || i <= current + ahead);
      note.value = '$label · AI 2× · ${jobs.length}';
      var done = <int>{};
      try {
        done = await VrWork.serial(() => vrUpscale.batch(jobs, active));
      } catch (_) {
        // Retry individually if directory processing is unsupported.
      } finally {
        _working = false;
        if (epoch == _epoch) {
          completedSr += done.length;
          _done.addAll(done);
          for (final i in done) {
            _batch.remove(i);
          }
          if (active()) {
            _single.addAll(_batch.keys);
            _batch.clear();
          }
        }
      }
      return;
    }
    final i = todo.first;
    final taskProfile = profile;
    bool valid() =>
        epoch == _epoch &&
        taskProfile == profile &&
        ready &&
        position() == current &&
        (full || i <= current + ahead);
    _working = true;
    note.value = '$label$failed · 正在处理第 ${i + 1} 页';
    ui.Image? source;
    try {
      final asset = await resolve(i, valid);
      if (!valid()) return;
      if (asset == null) throw StateError('Page unavailable');
      final key = await asset.key();
      if (!valid()) return;
      if (vrAi.value) _keys[i] = key;
      final depth = vrDepth.enabled && await vrDepth.cached(key) == null;
      var sr = vrAi.value && await vrUpscale.find(key) == null;
      final near = i > current && i <= current + 3;
      if (!sr && vrAi.value && near) await vrUpscale.prime(key);
      if (!valid()) return;
      if (depth || sr) {
        final bytes = asset.local
            ? await File(asset.location).readAsBytes()
            : await getNetworkImageData(asset.location, useCache: true);
        if (!valid()) return;
        if (bytes == null) throw StateError('No image');
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          if (codec.frameCount != 1) throw StateError('Animated page');
          source = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
        final image = source;
        if (!valid() || VrWork.pending > 0) return;
        if (sr && vrUpscale.resident && vrUpscale.eligible(image)) {
          final file = await VrWork.serial(
              () => vrUpscale.generate(image, key, valid, encoded: bytes));
          if (file == null || epoch != _epoch) return;
          completedSr++;
          sr = false;
          // The readback/decoding of the completed SR file can overlap depth.
          if (near) unawaited(vrUpscale.prime(key).catchError((Object _) {}));
          if (!valid() || VrWork.pending > 0) return;
        }
        if (depth) {
          if (!await vrDepth.prepare(image, key, valid)) return;
          if (epoch == _epoch) completedDepth++;
        }
        if (!valid() || VrWork.pending > 0) return;
        if (sr && vrUpscale.eligible(image)) {
          final ext = vrUpscale.extension(bytes);
          if (ext != null && !_single.contains(i)) {
            _batch[i] = (key: key, bytes: bytes, ext: ext);
            return;
          }
          if (await VrWork.serial(() =>
                  vrUpscale.generate(image, key, valid, encoded: bytes)) ==
              null) return;
          if (epoch == _epoch) completedSr++;
        }
      }
      if (epoch == _epoch) {
        _done.add(i);
        _failed.remove(i);
      }
    } catch (_) {
      if (valid()) {
        _failed.add(i);
        if (_failed.length >= 3) paused = true;
        note.value = '第 ${i + 1} 页失败，已保留完成项';
      }
    } finally {
      source?.dispose();
      _working = false;
      if (epoch == _epoch && ready && _done.contains(i)) {
        _next?.cancel();
        _next = Timer(const Duration(milliseconds: 4), _tick);
      }
    }
  }

  bool assetIsLocal = true;
}
