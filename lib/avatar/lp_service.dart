// Avatares con LivePortrait (IA local): descarga de los modelos, cola de
// atlas por preparar (uno a la vez, en otro isolate) y atlas ya preparados.
// El avatar clásico sigue funcionando igual y es el que se ve mientras tanto
// o si algo falla.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/downloader.dart';
import 'face.dart';
import 'liveportrait.dart';

/// Cómo va el atlas de un personaje.
class LpProgress {
  LpProgress(this.done, this.total, {this.error});
  final int done, total;
  final String? error;
  bool get finished => total > 0 && done >= total;
}

class LpAvatars {
  LpAvatars({required this.modelDir, required this.cacheDir, required this.onChange});

  /// Carpeta de los modelos (datos/modelos/liveportrait).
  final String modelDir;

  /// Carpeta de los atlas (datos/avatares_ia).
  final String cacheDir;
  final VoidCallback onChange;

  // ------------------------------------------------------------ modelos

  bool? _ready;
  bool get modelsReady => _ready ??= lpModelsReady(modelDir);

  /// Descarga en curso (0–1) o null.
  double? downloading;
  String? downloadError;

  Future<void> download() async {
    if (downloading != null) return;
    downloading = 0;
    downloadError = null;
    onChange();
    try {
      Directory(modelDir).createSync(recursive: true);
      final total = lpModelBytes;
      var before = 0;
      for (final f in lpModelFiles) {
        final dest = File(p.join(modelDir, f.name));
        if (dest.existsSync() && dest.lengthSync() == f.bytes) {
          before += f.bytes;
          continue;
        }
        final part = File('${dest.path}.part');
        var lastShown = 0.0;
        await ResumableDownloader().download(Uri.parse(f.url), part, onProgress: (frac) {
          final now = (before + (frac ?? 0) * f.bytes) / total;
          if (now - lastShown > .005) {
            lastShown = now;
            downloading = now;
            onChange();
          }
        });
        if (part.lengthSync() != f.bytes) {
          part.deleteSync();
          throw DownloadException('${f.name} llegó incompleto');
        }
        if (dest.existsSync()) dest.deleteSync();
        part.renameSync(dest.path);
        before += f.bytes;
      }
    } catch (e) {
      downloadError = ResumableDownloader.describe(e);
    } finally {
      downloading = null;
      _ready = null;
      onChange();
    }
  }

  void deleteModels() {
    final d = Directory(modelDir);
    if (d.existsSync()) d.deleteSync(recursive: true);
    _ready = null;
    _atlases.clear();
    onChange();
  }

  /// Borra todos los atlas preparados (se rehacen cuando hagan falta).
  void clearAtlases() {
    final d = Directory(cacheDir);
    if (d.existsSync()) d.deleteSync(recursive: true);
    _atlases.clear();
    _progress.clear();
    onChange();
  }

  /// Espacio que ocupan los atlas preparados.
  int atlasBytes() {
    final d = Directory(cacheDir);
    if (!d.existsSync()) return 0;
    var n = 0;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      n += f.lengthSync();
    }
    return n;
  }

  // ------------------------------------------------------------ atlas

  final Map<String, LpProgress> _progress = {};
  final Map<String, Future<LpAtlas?>> _atlases = {};
  final List<(String, LpJob)> _queue = [];
  String? _running;

  /// Carpeta del atlas de un retrato con unas marcas de la cara.
  String atlasDir(int campaignId, String name, File source, FaceMarks face, bool moods) {
    final stamp = source.statSync().modified.millisecondsSinceEpoch;
    final key = '${source.path}|$stamp|${face.toJson()}|$lpAtlasVersion|$moods';
    var h = 0xcbf29ce484222325;
    for (final c in key.codeUnits) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFF;
    }
    final safe = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    return p.join(cacheDir, 'c$campaignId', '${safe}_${h.toRadixString(16)}');
  }

  LpProgress? progressOf(String dir) => _progress[dir];

  bool isComplete(String dir) => File(p.join(dir, 'atlas.json')).existsSync();

  /// El atlas (lo que haya ya preparado) o null; si falta, lo pone en cola.
  Future<LpAtlas?> atlas(String dir, File source, FaceMarks face, {required bool moods, bool start = true}) {
    if (!modelsReady) return Future.value(null);
    final complete = isComplete(dir);
    if (!complete && start) enqueue(dir, source, face, moods: moods);
    final key = '$dir|${_progress[dir]?.done ?? (complete ? -1 : 0)}';
    final known = _atlases[key];
    if (known != null) return known;
    _atlases.removeWhere((k, _) => k.startsWith('$dir|'));
    if (_atlases.length > 16) _atlases.remove(_atlases.keys.first);
    return _atlases[key] = _load(dir, face);
  }

  static Future<LpAtlas?> _load(String dir, FaceMarks face) => Isolate.run(() => LpAtlas.load(dir, face)).catchError((Object e) {
        debugPrint('Atlas de LivePortrait: $e');
        return null;
      });

  void enqueue(String dir, File source, FaceMarks face, {required bool moods}) {
    if (_running == dir || _queue.any((q) => q.$1 == dir)) return;
    if (_progress[dir]?.error != null) return; // ya falló: no se reintenta solo
    final job = LpJob(
      imageBytes: source.readAsBytesSync(),
      face: face,
      outDir: dir,
      modelDir: modelDir,
      moods: moods,
    );
    _queue.add((dir, job));
    _progress[dir] ??= LpProgress(0, lpPlan(moods: moods).length);
    onChange();
    _next();
  }

  /// Vuelve a intentar un atlas que falló.
  void retry(String dir, File source, FaceMarks face, {required bool moods}) {
    _progress.remove(dir);
    enqueue(dir, source, face, moods: moods);
  }

  Future<void> _next() async {
    if (_running != null || _queue.isEmpty) return;
    final (dir, job) = _queue.removeAt(0);
    _running = dir;
    final port = ReceivePort();
    final done = Completer<void>();
    port.listen((m) {
      if (m is List && m.length == 2) {
        _progress[dir] = LpProgress(m[0] as int, m[1] as int);
        onChange();
      } else if (m is String) {
        _progress[dir] = LpProgress(_progress[dir]?.done ?? 0, _progress[dir]?.total ?? 0, error: m);
        onChange();
      } else if (m == null) {
        if (!done.isCompleted) done.complete();
      }
    });
    try {
      await Isolate.spawn(_worker, (job, port.sendPort), onExit: port.sendPort, debugName: 'liveportrait');
      await done.future;
    } catch (e) {
      _progress[dir] = LpProgress(0, 0, error: '$e');
    } finally {
      port.close();
      _running = null;
      onChange();
      unawaited(_next());
    }
  }

  static void _worker((LpJob, SendPort) args) {
    final (job, out) = args;
    try {
      lpBuildAtlas(job, (d, t, _) => out.send([d, t]));
    } catch (e) {
      out.send('$e');
    }
  }
}
