import 'dart:async';
import 'vr_upscale.dart';
import 'vr_depth.dart';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// The same Navigator, account and image cache serve desktop and headset.
class Pcvr extends StatefulWidget {
  final Widget child;
  final bool autoStart;
  const Pcvr({super.key, required this.child, this.autoStart = false});

  static Widget button() => ValueListenableBuilder<bool>(
        valueListenable: _PcvrState.active,
        builder: (_, on, __) => Row(mainAxisSize: MainAxisSize.min, children: [
          if (on)
            TextButton(
                onPressed: () => _PcvrState.instance?.settings(),
                child: const Text('VR 设置')),
          Tooltip(
            message: on ? '退出 PCVR (F9)' : '进入 PCVR (F9)',
            child: TextButton(
              onPressed: () => _PcvrState.instance?.toggle(),
              child: Text(on ? '退出 VR' : 'PCVR'),
            ),
          )
        ]),
      );

  @override
  State<Pcvr> createState() => _PcvrState();
}

class _PcvrState extends State<Pcvr> {
  static final active = ValueNotifier(false);
  static _PcvrState? instance;
  final boundary = GlobalKey();
  final clock = Stopwatch()..start();
  Process? process;
  int buttons = 0;
  int pointer = 900000;
  bool keyboard = false;
  String? error;
  Timer? dismiss;

  @override
  void initState() {
    super.initState();
    instance = this;
    loadPreferences();
    HardwareKeyboard.instance.addHandler(hotkey);
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) toggle();
      });
    }
  }

  bool hotkey(KeyEvent event) {
    if (active.value && event.logicalKey == LogicalKeyboardKey.f6) {
      if (event is KeyDownEvent) {
        setState(() {
          if (vrDepth.enabled) {
            vrDepth.stop();
          } else {
            vrDepth.enabled = true;
          }
        });
      }
      return true;
    }
    if (active.value && event.logicalKey == LogicalKeyboardKey.f8) {
      if (event is KeyDownEvent) settings();
      return true;
    }
    if (active.value && event.logicalKey == LogicalKeyboardKey.f7) {
      if (event is KeyDownEvent) setState(recenter);
      return true;
    }
    if (event.logicalKey != LogicalKeyboardKey.f9) return false;
    if (event is KeyDownEvent) toggle();
    return true;
  }

  Future<void> toggle() async {
    if (active.value) {
      process?.kill();
      return;
    }
    active.value = true;
    setState(() => error = null);
    try {
      final exe = File(Platform.resolvedExecutable)
          .parent
          .uri
          .resolve('JHVR.exe')
          .toFilePath();
      final child = await Process.start(exe, ['--client', pid.toString()]);
      process = child;
      if (!mounted) {
        child.kill();
        return;
      }
      final stderr = child.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(child.stdin.done.catchError((Object _) {}));
      await for (final line in child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (!mounted) break;
        final fields = line.split(' ');
        if (fields.first == 'gpu') {
          startDirect(child, int.parse(fields[1]));
        } else if (fields.first == 'still' && direct) {
          unawaited(sendFrame(child, int.parse(fields[1])));
        } else if (fields.first == 'stats' && fields.length == 8) {
          metrics =
              '头显 ${fields[1]} Hz    合成 ${fields[2]} fps    内容 ${fields[3]} fps    ${fields[4] == "1" ? (fields[5] == "1" ? "GPU 动态" : "高清静态") : "兼容模式"}';
          if (panel) setState(() {});
          if (Platform.environment['JHVR_METRICS'] == '1') {
            File('${Directory.systemTemp.path}/jhvr-metrics.txt')
                .writeAsStringSync('$line\n', mode: FileMode.append);
          }
        } else if (fields.first == 'geometry' && fields.length == 3) {
          setState(() {
            width = double.parse(fields[1]).clamp(.6, 4.5);
            distance = double.parse(fields[2]).clamp(.6, 4.0);
          });
          savePreferences();
        } else if (fields.first == 'adjust' && fields.length == 3) {
          setState(() {
            width = (width + double.parse(fields[1])).clamp(.6, 4.5);
            distance = (distance + double.parse(fields[2])).clamp(.6, 4.0);
          });
        } else if (fields.first == 'hands' && fields.length == 5) {
          final label =
              '左手 ${fields[1] == "1" ? "在线" : "未激活"}  ·  右手 ${fields[2] == "1" ? "在线" : "未激活"}';
          if (hands != label || cylinder != (fields[4] == '1'))
            setState(() {
              hands = label;
              cylinder = fields[4] == '1';
            });
        } else if (fields.first == 'focus' && fields.last == '0') {
          setState(() => hands = '等待 VR 焦点');
        } else if (fields.first == 'centered') {
          setState(() => lift = 0);
        } else if (fields.first == 'frame') {
          if (direct) {
            direct = false;
            epoch++;
            settleTimer?.cancel();
          }
          unawaited(sendFrame(child, int.parse(fields[1])));
        } else if (fields.first == 'input' && fields.length == 5) {
          input(double.parse(fields[1]), double.parse(fields[2]),
              double.parse(fields[3]), int.parse(fields[4]));
        }
      }
      final message = await stderr;
      if (await child.exitCode != 0 && message.isNotEmpty)
        throw Exception(message);
    } catch (e) {
      report('$e');
    } finally {
      process?.kill();
      direct = false;
      epoch++;
      settleTimer?.cancel();
      process = null;
      if (mounted) savePreferences();
      active.value = false;
      vrAi.value = false;
      vrDepth.stop();
      panel = false;
      if (mounted) {
        if (buttons & 1 != 0) {
          GestureBinding.instance.handlePointerEvent(PointerCancelEvent(
              pointer: pointer, position: globalPoint, device: 9000));
        }
        buttons = 0;
        setState(() {
          keyboard = false;
        });
      }
    }
  }

  void report(String message) {
    if (!mounted) return;
    setState(() => error = message);
    dismiss?.cancel();
    dismiss = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => error = null);
    });
  }

  bool direct = false;
  Timer? settleTimer;
  int epoch = 0;
  bool reading = false;
  String metrics = '等待帧率统计';
  double damping = .94,
      brightness = 1,
      contrast = 1,
      saturation = 1,
      sharpness = .22;

  double strength = .32, trim = 0;
  Uint8List header(int w, int h, bool moving) {
    final flags = (smooth ? 1 : 0) +
        (ray ? 2 : 0) +
        (moving ? 4 : 0) +
        ((damping * 100).round() << 8);
    final data = ByteData(76);
    final values = [
      w,
      h,
      (width * 1000).round(),
      (distance * 1000).round(),
      (arc * pi / 180 * 1000).round(),
      ((lift + 2) * 1000).round(),
      center,
      flags,
      for (final v in [brightness, contrast, saturation, sharpness])
        (v * 1000).round()
    ];
    for (int i = 0; i < values.length; i++) {
      data.setUint32(i * 4, values[i], Endian.little);
    }
    data.setFloat32(72, trim, Endian.little);
    return vrDepth.packet(
        data,
        boundary.currentContext!.findRenderObject() as RenderBox,
        strength,
        panel || keyboard);
  }

  // In direct mode Windows supplies the moving Flutter window as a GPU
  // texture. Send only layout settings while it changes. A single supersampled
  // readback replaces it when the view settles.
  void startDirect(Process child, int limit) {
    direct = true;
    if (Platform.environment['JHVR_BENCH'] == '1') {
      // Exercise the real client after a long static interval, without
      // navigating away from the current page or changing the account.
      Future<void>.delayed(const Duration(seconds: 16), () {
        if (mounted && process == child && !panel) settings();
      });
      Future<void>.delayed(const Duration(seconds: 22), () {
        if (mounted && process == child && panel) settings();
      });
    }
    void afterPaint(Duration time) {
      if (!mounted || process != child || !direct) return;
      WidgetsBinding.instance.addPostFrameCallback(afterPaint);
      final box =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (box == null || !box.hasSize || box.size.isEmpty) return;
      final scale = min(texture, limit) / box.size.longestSide;
      final w = (box.size.width * scale).round(),
          h = (box.size.height * scale).round();
      pixels = '$w × $h';
      child.stdin.add(header(w, h, true));
    }

    WidgetsBinding.instance.addPostFrameCallback(afterPaint);
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> sendFrame(Process child, int limit) async {
    if (reading) {
      if (child == process && mounted) {
        settleTimer?.cancel();
        settleTimer = Timer(
            const Duration(milliseconds: 50), () => sendFrame(child, limit));
      }
      return;
    }
    reading = true;
    final id = epoch;
    try {
      if (!direct) await WidgetsBinding.instance.endOfFrame;
      if (!mounted || child != process) return;
      final box =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      if (box.size.isEmpty) {
        settleTimer = Timer(
            const Duration(milliseconds: 150), () => sendFrame(child, limit));
        return;
      }
      final target = min(texture, limit);
      final scale = target / box.size.longestSide;
      final aa = smooth ? min(1.4, 6144 / target) : 1.0;
      final w = (box.size.width * scale).round(),
          h = (box.size.height * scale).round();
      var image = await box.toImage(pixelRatio: scale * aa);
      try {
        if (aa > 1) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawImageRect(
              image,
              Rect.fromLTWH(
                  0, 0, image.width.toDouble(), image.height.toDouble()),
              Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
              Paint()..filterQuality = FilterQuality.medium);
          final pic = recorder.endRecording();
          final source = image;
          try {
            image = await pic.toImage(w, h);
          } finally {
            pic.dispose();
          }
          source.dispose();
        }
        if (child != process || !mounted || id != epoch) return;
        final bytes =
            await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (child != process || !mounted || id != epoch) return;
        pixels = '${image.width} × ${image.height}';
        child.stdin.add(header(image.width, image.height, false));
        child.stdin.add(Uint8List.sublistView(bytes!));
        await child.stdin.flush();
      } finally {
        image.dispose();
      }
    } catch (e) {
      if (child == process && child.kill()) report('$e');
    } finally {
      reading = false;
    }
  }

  void input(double x, double y, double scroll, int next) {
    final box = boundary.currentContext!.findRenderObject() as RenderBox;
    final position = Offset(x * box.size.width, y * box.size.height);
    final global = box.localToGlobal(position);
    final delta = global - globalPoint;
    globalPoint = global;
    final tap = next & ~buttons;
    final released = buttons & ~next;
    final time = clock.elapsed;
    final dispatch = GestureBinding.instance.handlePointerEvent;
    buttons = next;
    if (tap & 68 != 0)
      setState(() {
        if (tap & 64 != 0) {
          panel = !panel;
          keyboard = false;
        }
        if (tap & 4 != 0) {
          keyboard = !keyboard;
          panel = false;
        }
      });
    if (tap & 64 != 0 && !panel && active.value) savePreferences();
    if (tap & 2 != 0) {
      if (panel) {
        settings();
      } else if (keyboard) {
        setState(() => keyboard = false);
      } else {
        unawaited(WidgetsBinding.instance.handlePopRoute());
      }
    }
    if (tap & 1 != 0) {
      dispatch(PointerDownEvent(
          timeStamp: time,
          pointer: ++pointer,
          device: 9000,
          position: globalPoint));
    } else if (released & 1 != 0) {
      dispatch(PointerUpEvent(
          timeStamp: time,
          pointer: pointer,
          device: 9000,
          position: globalPoint));
    } else if (next & 1 != 0 && delta != Offset.zero) {
      dispatch(PointerMoveEvent(
          timeStamp: time,
          pointer: pointer,
          device: 9000,
          position: globalPoint,
          delta: delta,
          buttons: 1));
    }
    if (scroll != 0) {
      dispatch(PointerScrollEvent(
          timeStamp: time,
          device: 9001,
          kind: PointerDeviceKind.mouse,
          position: globalPoint,
          scrollDelta: Offset(0, scroll)));
    }
  }

  void type(String key) {
    final focus = FocusManager.instance.primaryFocus?.context;
    final edit = focus?.findAncestorStateOfType<EditableTextState>();
    if (edit == null) return;
    if (key == 'GO') {
      edit.performAction(edit.widget.textInputAction ?? TextInputAction.done);
      setState(() => keyboard = false);
      return;
    }
    final value = edit.currentTextEditingValue;
    final selection = value.selection;
    final end = selection.isValid ? selection.end : value.text.length;
    int start = selection.isValid ? selection.start : end;
    if (key == 'DEL' && start == end && start > 0) {
      start -= value.text.substring(0, start).characters.last.length;
    }
    final text = key == 'DEL'
        ? ''
        : key == 'SPACE'
            ? ' '
            : key;
    edit.userUpdateTextEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(start, end, text),
          selection: TextSelection.collapsed(offset: start + text.length),
        ),
        SelectionChangedCause.keyboard);
  }

  bool panel = false, smooth = true, ray = true;
  double width = 2.45,
      distance = 1.45,
      lift = 0,
      arc = 0,
      aspect = 16 / 9,
      zoom = 1.2;
  int texture = 5120, center = 0;
  String hands = '等待 OpenXR 手柄';
  String pixels = '';
  bool cylinder = true;
  Offset globalPoint = Offset.zero;
  File get preferences =>
      File('${Platform.environment["LOCALAPPDATA"]}/JHVR/settings.json');
  void loadPreferences() {
    try {
      if (!preferences.existsSync()) return;
      final map = jsonDecode(preferences.readAsStringSync());
      double get(String key, double min, double max) =>
          (map[key] as num).toDouble().clamp(min, max);
      width = get('width', .6, 4.5);
      distance = get('distance', .6, 4);
      aspect = get('aspect', .65, 2.6);
      zoom = get('zoom', .85, 1.6);
      arc = get('arc', 0, 150);
      if ([1536, 2048, 2560, 3072, 4096, 5120, 6144].contains(map['texture']))
        texture = map['texture'];
      if (map['stabilizer'] != 2 && texture == 4096) texture = 5120;
      smooth = map['smooth'] != false;
      ray = map['ray'] != false;
      if (map['damping'] != null) {
        damping = map['stabilizer'] == 2 ? get('damping', 0, 1) : .94;
        if (map['trim'] != null) trim = get('trim', -10, 10);
        if (map['strength'] != null) strength = get('strength', 0, 1);
        brightness = get('brightness', .6, 1.4);
        contrast = get('contrast', .6, 1.5);
        saturation = get('saturation', 0, 1.7);
        sharpness = get('sharpness', 0, 1.5);
      }
    } catch (_) {/* Fall back to defaults on damaged preferences. */}
  }

  void savePreferences() {
    try {
      preferences.parent.createSync(recursive: true);
      preferences.writeAsStringSync(jsonEncode({
        'width': width,
        'distance': distance,
        'aspect': aspect,
        'zoom': zoom,
        'arc': arc,
        'texture': texture,
        'smooth': smooth,
        'ray': ray,
        'damping': damping,
        'stabilizer': 2,
        'trim': trim,
        'strength': strength,
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'sharpness': sharpness
      }));
    } on FileSystemException {
      report('未能保存 VR 设置');
    }
  }

  void recenter() {
    lift = 0;
    center++;
  }

  void settings() {
    if (panel && active.value) savePreferences();
    setState(() {
      panel = !panel;
      keyboard = false;
    });
  }

  Widget controls() {
    Widget slider(String label, double value, double lo, double hi,
            void Function(double) change) =>
        Row(children: [
          SizedBox(width: 110, child: Text(label)),
          Expanded(
              child: Slider(
                  value: value,
                  min: lo,
                  max: hi,
                  onChanged: (v) => setState(() => change(v)))),
          SizedBox(width: 62, child: Text(value.toStringAsFixed(2))),
        ]);
    return Center(
        child: Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
          width: 600,
          child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  TextButton(
                      onPressed: () => setState(() {
                            panel = false;
                            keyboard = true;
                          }),
                      child: const Text('键盘')),
                  const Text('VR 阅读设置',
                      style:
                          TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  FilledButton(
                      onPressed: () => setState(recenter),
                      child: const Text('视线居中')),
                  const SizedBox(width: 10),
                  IconButton(
                      onPressed: settings, icon: const Icon(Icons.close)),
                ]),
                Text('$hands  ·  $pixels',
                    style: const TextStyle(fontSize: 14)),
                Text(metrics, style: const TextStyle(fontSize: 14)),
                SwitchListTile(
                    title: const Text('立体漫画 · DA3 Mono Large'),
                    subtitle: ValueListenableBuilder<String>(
                        valueListenable: vrDepth.status,
                        builder: (_, s, __) => Text(vrDepth.enabled
                            ? '$s · 关掉面板后生效'
                            : '2D 原图 · 开启后在本机估计深度')),
                    value: vrDepth.enabled,
                    onChanged: (v) => setState(() {
                          if (v) {
                            vrDepth.enabled = true;
                          } else {
                            vrDepth.stop();
                          }
                        })),
                if (vrDepth.enabled)
                  slider('立体强度', strength, 0, 1, (v) => strength = v),
                slider('中心校准 °', trim, -10, 10, (v) {
                  trim = v.abs() < .25 ? 0 : v;
                  lift = 0;
                }),
                slider('握柄防抖', damping, 0, 1, (v) => damping = v),
                slider('屏幕宽度 m', width, .6, 4.5, (v) => width = v),
                slider('观看距离 m', distance, .6, 4, (v) => distance = v),
                slider('上下位置 m', lift, -1, 1, (v) => lift = v),
                if (cylinder)
                  slider('曲度 °', arc, 0, 150, (v) => arc = v)
                else
                  const Text('当前运行时不支持曲面'),
                slider('宽高比', aspect, .65, 2.6, (v) => aspect = v),
                Wrap(spacing: 8, children: [
                  for (final r in {
                    '2:3': 2 / 3,
                    '3:4': 3 / 4,
                    '1:1': 1.0,
                    '4:3': 4 / 3,
                    '16:9': 16 / 9,
                    '21:9': 21 / 9
                  }.entries)
                    ChoiceChip(
                        label: Text(r.key),
                        selected: (aspect - r.value).abs() < .001,
                        onSelected: (_) => setState(() => aspect = r.value)),
                ]),
                slider('界面放大', zoom, .85, 1.6, (v) => zoom = v),
                Wrap(
                    spacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('纹理长边'),
                      for (final n in [
                        1536,
                        2048,
                        2560,
                        3072,
                        4096,
                        5120,
                        6144
                      ])
                        ChoiceChip(
                            label: Text('$n'),
                            selected: texture == n,
                            onSelected: (_) => setState(() => texture = n)),
                    ]),
                slider('亮度', brightness, .6, 1.4, (v) => brightness = v),
                slider('对比度', contrast, .6, 1.5, (v) => contrast = v),
                slider('色彩饱和度', saturation, 0, 1.7, (v) => saturation = v),
                slider('清晰度 / 锐化', sharpness, 0, 1.5, (v) => sharpness = v),
                TextButton(
                    onPressed: () => setState(() {
                          brightness = contrast = saturation = 1;
                          sharpness = .22;
                          damping = .94;
                        }),
                    child: const Text('恢复推荐色彩和防抖')),
                SwitchListTile(
                    title: const Text('抗闪烁超采样'),
                    subtitle: const Text('高分辨率绘制后滤波缩小，增加 GPU 开销'),
                    value: smooth,
                    onChanged: (v) => setState(() => smooth = v)),
                SwitchListTile(
                    title: const Text('漫画 AI 超分 · Real-CUGAN 2×'),
                    subtitle: ValueListenableBuilder<String>(
                        valueListenable: vrAiStatus,
                        builder: (_, s, __) =>
                            Text(vrAi.value ? s : '原图 · 开启后在本机处理阅读页')),
                    value: vrAi.value,
                    onChanged: (v) => setState(() => vrAi.value = v)),
                SwitchListTile(
                    title: const Text('双手指向光标'),
                    subtitle: const Text('左手蓝点 · 右手橙点 · 关闭后用左摇杆移动'),
                    value: ray,
                    onChanged: (v) => setState(() => ray = v)),
                const Text('双击左摇杆居中 · 按右摇杆设置 · 按住握柄拖屏'),
              ]))),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final w = max(780.0, max(1320.0, aspect * 610) / zoom);
    final size = active.value ? Size(w, w / aspect) : media.size;
    return FittedBox(
        fit: BoxFit.contain,
        child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
                data: media.copyWith(size: size), child: surface(size))));
  }

  Widget surface(Size size) => RepaintBoundary(
        key: boundary,
        child: Stack(fit: StackFit.expand, children: [
          widget.child,
          if (keyboard)
            Align(
                alignment: Alignment.bottomCenter,
                child: TextFieldTapRegion(
                  child: ExcludeFocus(
                      child: Material(
                          color: const Color(0xff17202e),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            for (final row in [
                              '1234567890',
                              'qwertyuiop',
                              'asdfghjkl:',
                              'zxcvbnm-_"',
                              'DEL SPACE GO'
                            ])
                              SizedBox(
                                  width: 660,
                                  height: 42,
                                  child: Row(children: [
                                    for (final key in row
                                        .split(row.contains(' ') ? ' ' : ''))
                                      Expanded(
                                          child: TextButton(
                                              onPressed: () => type(key),
                                              child: Text(key,
                                                  style: const TextStyle(
                                                      color: Colors.white)))),
                                  ])),
                          ]))),
                )),
          if (panel) _SettingsLayer(child: controls()),
          if (panel && Platform.environment['JHVR_BENCH'] == '1')
            const Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(minHeight: 8)),
          if (error != null)
            Center(
                child: Material(
                    child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('PCVR · $error')))),
        ]),
      );

  @override
  void dispose() {
    dismiss?.cancel();
    settleTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(hotkey);
    instance = null;
    process?.kill();
    super.dispose();
  }
}

class _SettingsLayer extends StatefulWidget {
  final Widget child;
  const _SettingsLayer({required this.child});
  @override
  State<_SettingsLayer> createState() => _SettingsLayerState();
}

class _SettingsLayerState extends State<_SettingsLayer> {
  late final entry = OverlayEntry(builder: (_) => widget.child);
  @override
  void didUpdateWidget(_SettingsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [entry]);
  @override
  void dispose() {
    entry.remove();
    entry.dispose();
    super.dispose();
  }
}
