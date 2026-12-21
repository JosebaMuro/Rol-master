// Acceso mínimo a ONNX Runtime por FFI (su API en C), para ejecutar los
// modelos de LivePortrait en el propio equipo.
//
// No se añade ningún motor nuevo: se usa la librería de ONNX Runtime que ya
// trae sherpa-onnx para las voces y Whisper (libonnxruntime.so en Android y
// Linux, onnxruntime.dll en Windows; versión 1.28, que ya sabe hacer el
// GridSample en 5 dimensiones que necesita LivePortrait).
//
// La tabla OrtApi es una lista de punteros a función que sólo crece al final,
// así que los índices de abajo valen para cualquier versión igual o posterior
// a la pedida ([_apiVersion]).

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

final class _OrtApiBase extends Struct {
  external Pointer<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>> getApi;
  external Pointer<NativeFunction<Pointer<Utf8> Function()>> getVersionString;
}

// Índices en la tabla OrtApi (onnxruntime_c_api.h).
const _iGetErrorMessage = 2;
const _iCreateEnv = 3;
const _iCreateSession = 7;
const _iRun = 9;
const _iCreateSessionOptions = 10;
const _iSetGraphOptimizationLevel = 23;
const _iSetIntraOpNumThreads = 24;
const _iSetInterOpNumThreads = 25;
const _iCreateTensorWithData = 49;
const _iGetTensorMutableData = 51;
const _iGetTensorShapeElementCount = 64;
const _iGetTensorTypeAndShape = 65;
const _iCreateCpuMemoryInfo = 69;
const _iReleaseStatus = 93;
const _iReleaseMemoryInfo = 94;
const _iReleaseSession = 95;
const _iReleaseValue = 96;
const _iReleaseTypeAndShape = 99;
const _iReleaseSessionOptions = 100;

/// Versión de la API que se pide (la de ONNX Runtime 1.16; la librería que
/// trae la app es más nueva y la acepta).
const _apiVersion = 16;

typedef _Status = Pointer<Void>;

class OrtException implements Exception {
  OrtException(this.message);
  final String message;
  @override
  String toString() => 'ONNX Runtime: $message';
}

/// Un tensor de entrada o salida (sólo float32, que es lo que usan los
/// modelos de LivePortrait).
class OrtTensor {
  OrtTensor(this.data, this.shape);
  final Float32List data;
  final List<int> shape;
}

class Ort {
  Ort._(this._lib, this._api);

  final DynamicLibrary _lib;
  final Pointer<Pointer<Void>> _api;
  Pointer<Void> _env = nullptr;

  static Ort? _instance;

  /// Abre ONNX Runtime (una vez por isolate). [libraryPath] para pruebas.
  static Ort open({String? libraryPath}) {
    final known = _instance;
    if (known != null) return known;
    final lib = _openLibrary(libraryPath);
    final base = lib.lookupFunction<Pointer<_OrtApiBase> Function(), Pointer<_OrtApiBase> Function()>('OrtGetApiBase')();
    final getApi = base.ref.getApi.asFunction<Pointer<Pointer<Void>> Function(int)>();
    final api = getApi(_apiVersion);
    if (api == nullptr) throw OrtException('la librería es demasiado antigua');
    return _instance = Ort._(lib, api);
  }

  static DynamicLibrary _openLibrary(String? path) {
    final tries = <String>[
      ?path,
      ?Platform.environment['DIRECTOR_ORT_LIB'],
      if (Platform.isWindows) ...[
        p.join(p.dirname(Platform.resolvedExecutable), 'onnxruntime.dll'),
        'onnxruntime.dll',
      ] else if (Platform.isLinux) ...[
        p.join(p.dirname(Platform.resolvedExecutable), 'lib', 'libonnxruntime.so'),
        'libonnxruntime.so',
      ] else if (Platform.isMacOS) ...[
        'libonnxruntime.dylib',
      ] else
        'libonnxruntime.so',
    ];
    Object? last;
    for (final t in tries) {
      if (p.isAbsolute(t) && !File(t).existsSync()) continue;
      try {
        return DynamicLibrary.open(t);
      } catch (e) {
        last = e;
      }
    }
    throw OrtException('no se encuentra la librería de ONNX Runtime ($last)');
  }

  /// Versión de la librería (p. ej. 1.28.2).
  String get version {
    final base = _lib.lookupFunction<Pointer<_OrtApiBase> Function(), Pointer<_OrtApiBase> Function()>('OrtGetApiBase')();
    return base.ref.getVersionString.asFunction<Pointer<Utf8> Function()>()().toDartString();
  }

  Pointer<NativeFunction<T>> _fn<T extends Function>(int i) => _api[i].cast<NativeFunction<T>>();

  void _check(_Status s) {
    if (s == nullptr) return;
    final msg = _fn<Pointer<Utf8> Function(_Status)>(_iGetErrorMessage).asFunction<Pointer<Utf8> Function(_Status)>()(s).toDartString();
    _fn<Void Function(_Status)>(_iReleaseStatus).asFunction<void Function(_Status)>()(s);
    throw OrtException(msg);
  }

  void _release(int index, Pointer<Void> ptr) {
    if (ptr == nullptr) return;
    _fn<Void Function(Pointer<Void>)>(index).asFunction<void Function(Pointer<Void>)>()(ptr);
  }

  Pointer<Void> get env {
    if (_env != nullptr) return _env;
    final out = calloc<Pointer<Void>>();
    final id = 'amo-del-calabozo'.toNativeUtf8();
    try {
      // 3 = sólo errores. Si sherpa-onnx ya creó el entorno, se comparte.
      _check(_fn<_Status Function(Int32, Pointer<Utf8>, Pointer<Pointer<Void>>)>(_iCreateEnv)
          .asFunction<_Status Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>)>()(3, id, out));
      return _env = out.value;
    } finally {
      calloc.free(out);
      calloc.free(id);
    }
  }

  /// Carga un modelo .onnx. [threads]: hilos para cada operación (0 = todos).
  OrtSession load(String modelPath, {int threads = 0}) {
    final opts = calloc<Pointer<Void>>();
    final out = calloc<Pointer<Void>>();
    final Pointer<Void> path = Platform.isWindows ? modelPath.toNativeUtf16().cast() : modelPath.toNativeUtf8().cast();
    try {
      _check(_fn<_Status Function(Pointer<Pointer<Void>>)>(_iCreateSessionOptions)
          .asFunction<_Status Function(Pointer<Pointer<Void>>)>()(opts));
      _check(_fn<_Status Function(Pointer<Void>, Int32)>(_iSetGraphOptimizationLevel)
          .asFunction<_Status Function(Pointer<Void>, int)>()(opts.value, 99));
      _check(_fn<_Status Function(Pointer<Void>, Int32)>(_iSetIntraOpNumThreads)
          .asFunction<_Status Function(Pointer<Void>, int)>()(opts.value, threads));
      _check(_fn<_Status Function(Pointer<Void>, Int32)>(_iSetInterOpNumThreads)
          .asFunction<_Status Function(Pointer<Void>, int)>()(opts.value, 1));
      _check(_fn<_Status Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>(_iCreateSession)
          .asFunction<_Status Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>()(env, path, opts.value, out));
      return OrtSession._(this, out.value);
    } finally {
      _release(_iReleaseSessionOptions, opts.value);
      calloc.free(opts);
      calloc.free(out);
      calloc.free(path);
    }
  }
}

class OrtSession {
  OrtSession._(this._ort, this._session);

  final Ort _ort;
  Pointer<Void> _session;

  /// Ejecuta el modelo con [inputs] (nombre → tensor) y devuelve las salidas
  /// pedidas en [outputs], en el mismo orden.
  List<Float32List> run(Map<String, OrtTensor> inputs, List<String> outputs) {
    if (_session == nullptr) throw OrtException('el modelo ya se cerró');
    final o = _ort;
    final arena = Arena();
    final values = <Pointer<Void>>[];
    final outVals = arena<Pointer<Void>>(outputs.length);
    for (var k = 0; k < outputs.length; k++) {
      outVals[k] = nullptr;
    }
    var memInfo = nullptr.cast<Void>();
    try {
      final memInfoOut = arena<Pointer<Void>>();
      // 0 = memoria normal (sin arena), 0 = tipo por defecto.
      o._check(o._fn<_Status Function(Int32, Int32, Pointer<Pointer<Void>>)>(_iCreateCpuMemoryInfo)
          .asFunction<_Status Function(int, int, Pointer<Pointer<Void>>)>()(0, 0, memInfoOut));
      memInfo = memInfoOut.value;
      {
        final inNames = arena<Pointer<Utf8>>(inputs.length);
        final inVals = arena<Pointer<Void>>(inputs.length);
        var i = 0;
        for (final e in inputs.entries) {
          inNames[i] = e.key.toNativeUtf8(allocator: arena);
          final t = e.value;
          final buf = arena<Float>(t.data.length);
          buf.asTypedList(t.data.length).setAll(0, t.data);
          final shape = arena<Int64>(t.shape.length);
          for (var k = 0; k < t.shape.length; k++) {
            shape[k] = t.shape[k];
          }
          final vOut = arena<Pointer<Void>>();
          o._check(o._fn<_Status Function(Pointer<Void>, Pointer<Void>, Size, Pointer<Int64>, Size, Int32, Pointer<Pointer<Void>>)>(_iCreateTensorWithData)
              .asFunction<_Status Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int64>, int, int, Pointer<Pointer<Void>>)>()(
                  memInfo, buf.cast(), t.data.length * 4, shape, t.shape.length, 1, vOut));
          values.add(vOut.value);
          inVals[i] = vOut.value;
          i++;
        }
        final outNames = arena<Pointer<Utf8>>(outputs.length);
        for (var k = 0; k < outputs.length; k++) {
          outNames[k] = outputs[k].toNativeUtf8(allocator: arena);
        }
        o._check(o._fn<
                    _Status Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>, Pointer<Pointer<Void>>, Size, Pointer<Pointer<Utf8>>,
                        Size, Pointer<Pointer<Void>>)>(_iRun)
            .asFunction<
                _Status Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>, Pointer<Pointer<Void>>, int, Pointer<Pointer<Utf8>>, int,
                    Pointer<Pointer<Void>>)>()(_session, nullptr, inNames, inVals, inputs.length, outNames, outputs.length, outVals));
        final result = <Float32List>[];
        for (var k = 0; k < outputs.length; k++) {
          final v = outVals[k];
          final info = arena<Pointer<Void>>();
          o._check(o._fn<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>(_iGetTensorTypeAndShape)
              .asFunction<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>()(v, info));
          final count = arena<Size>();
          try {
            o._check(o._fn<_Status Function(Pointer<Void>, Pointer<Size>)>(_iGetTensorShapeElementCount)
                .asFunction<_Status Function(Pointer<Void>, Pointer<Size>)>()(info.value, count));
          } finally {
            o._release(_iReleaseTypeAndShape, info.value);
          }
          final data = arena<Pointer<Void>>();
          o._check(o._fn<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>(_iGetTensorMutableData)
              .asFunction<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>()(v, data));
          result.add(Float32List.fromList(data.value.cast<Float>().asTypedList(count.value)));
        }
        return result;
      }
    } finally {
      for (final v in values) {
        o._release(_iReleaseValue, v);
      }
      for (var k = 0; k < outputs.length; k++) {
        o._release(_iReleaseValue, outVals[k]);
      }
      o._release(_iReleaseMemoryInfo, memInfo);
      arena.releaseAll();
    }
  }

  void close() {
    _ort._release(_iReleaseSession, _session);
    _session = nullptr;
  }
}
