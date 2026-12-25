import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

String vrDigest(String value) => sha256.convert(utf8.encode(value)).toString();

class VrSource {
  final String location;
  final bool local;
  final String? hash;
  const VrSource(this.location, this.local, [this.hash]);
  String get id => '${local ? 'file' : 'web'}:$location';
  String get networkKey =>
      vrDigest(hash?.isNotEmpty == true ? 'web:$hash' : id);
  Future<String> key() async {
    if (!local) return networkKey;
    final stat = await File(location).stat();
    if (stat.type != FileSystemEntityType.file)
      throw const FileSystemException('Missing page');
    return vrDigest('$id:${stat.size}:${stat.modified.microsecondsSinceEpoch}');
  }
}

class VrWork {
  static final visible = ValueNotifier<Set<String>>({});
  static Future<void> _tail = Future.value();
  static int pending = 0;
  static Completer<void>? _grip;
  static void holdForGrip(bool held) {
    if (held) {
      _grip ??= Completer<void>();
    } else {
      _grip?.complete();
      _grip = null;
    }
  }

  static Future<T> serial<T>(Future<T> Function() work) {
    pending++;
    final result = _tail.then((_) async {
      while (_grip != null) {
        await _grip!.future;
      }
      return work();
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      pending--;
    });
    return result;
  }
}

class DepthCache {
  final Directory root;
  final int capacity;
  final _recent = LinkedHashMap<String, Uint8List>();
  DepthCache(this.root, {this.capacity = 32});
  File file(String key) =>
      File.fromUri(root.uri.resolve('${vrDigest(key)}.depth'));
  void _remember(String key, Uint8List data) {
    _recent.remove(key);
    _recent[key] = data;
    while (_recent.length > capacity ||
        (_recent.length > 1 &&
            _recent.values.fold<int>(0, (sum, e) => sum + e.length) >
                96 * 1024 * 1024)) {
      _recent.remove(_recent.keys.first);
    }
  }

  Future<int> expire(int days) async {
    if (days <= 0) return 0;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    int count = 0;
    try {
      await for (final f in root.list(followLinks: false)) {
        if (f is! File ||
            !RegExp(r'^[a-f0-9]{64}\.depth$').hasMatch(f.uri.pathSegments.last))
          continue;
        try {
          if ((await f.lastModified()).isBefore(cutoff)) {
            _recent.removeWhere((k, _) => file(k).path == f.path);
            await f.delete();
            count++;
          }
        } on FileSystemException {
          continue;
        }
      }
    } on FileSystemException {
      return count;
    }
    return count;
  }

  Future<Uint8List?> read(String key, int size) async {
    final hot = _recent[key];
    if (hot != null && hot.length == size) {
      _remember(key, hot);
      return hot;
    }
    try {
      final f = file(key);
      if (!await f.exists() || await f.length() != size + 32) return null;
      final raw = await f.readAsBytes();
      if (raw.length != size + 32) return null;
      final data = Uint8List.sublistView(raw, 32);
      if (!listEquals(raw.sublist(0, 32), await compute(_hash, data)))
        return null;
      _remember(key, data);

      return data;
    } on FileSystemException {
      return null;
    }
  }

  static List<int> _hash(Uint8List bytes) => sha256.convert(bytes).bytes;
  Future<void> store(String key, Uint8List data) async {
    await root.create(recursive: true);
    final dest = file(key);
    final tmp = File('${dest.path}.$pid.tmp');
    try {
      final packed = BytesBuilder(copy: false)
        ..add(await compute(_hash, data))
        ..add(data);
      await tmp.writeAsBytes(packed.takeBytes());
      await tmp.rename(dest.path);
      _remember(key, data);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }
}

Directory _makeVrCacheRoot() {
  final configured = Platform.environment['JHVR_CACHE_DIR'];
  if (configured != null && configured.trim().isNotEmpty) {
    return Directory(configured);
  }
  // Keep the existing machine's cache on E:, while using a portable default
  // on a fresh clone or a PC that does not have this workspace path.
  if (Directory('E:/game/AI').existsSync()) {
    return Directory('E:/game/AI/JHVR-Cache/');
  }
  final local = Platform.environment['LOCALAPPDATA'];
  final base = local == null ? Directory.systemTemp : Directory(local);
  return Directory.fromUri(base.uri.resolve('JHenTai-VR/Cache/'));
}

final vrCacheRoot = _makeVrCacheRoot();
final vrCache =
    DepthCache(Directory.fromUri(vrCacheRoot.uri.resolve('DepthCache/v2/')));
final vrSrRoot = Directory.fromUri(vrCacheRoot.uri.resolve('Upscale/'));
