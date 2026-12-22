import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

typedef P = Pointer<Void>;
typedef S = Pointer<Utf8>;

class Job {
  final String input, lang;
  final SendPort port;
  Job(this.input, this.lang, this.port);
}

/// Runs in a separate isolate so the UI never freezes.
Future<void> transcribe(Job job) async {
  final dir = File(Platform.resolvedExecutable).parent.path;
  Directory? tmp;
  try {
    job.port.send({'status': 'در حال استخراج صدا…'});
    tmp = await Directory.systemTemp.createTemp('goftar');
    final raw = '${tmp.path}\\a.raw';
    final r = await Process.run('$dir\\ffmpeg.exe', [
      '-v', 'error', '-y', '-i', job.input,
      '-vn', '-ac', '1', '-ar', '16000', '-f', 'f32le', raw
    ], stderrEncoding: utf8);
    if (r.exitCode != 0) throw 'صدای این فایل خوانده نشد:\n${r.stderr}';

    job.port.send({'status': 'در حال تبدیل گفتار به متن…'});
    final lib = DynamicLibrary.open('$dir\\tinyasr.dll');
    final load = lib.lookupFunction<P Function(S, S, S, IntPtr),
        P Function(S, S, S, int)>('tinyasr_load_file');
    final para = lib.lookupFunction<Int32 Function(P, S, S, IntPtr),
        int Function(P, S, S, int)>('tinyasr_set_para_file');
    final threads = lib.lookupFunction<Void Function(P, Uint32),
        void Function(P, int)>('tinyasr_set_threads');
    final fileNew = lib.lookupFunction<P Function(P, S, Uint32),
        P Function(P, S, int)>('tinyasr_file_new');
    final push = lib.lookupFunction<Void Function(P, Pointer<Float>, IntPtr),
        void Function(P, Pointer<Float>, int)>('tinyasr_file_push');
    final finish = lib.lookupFunction<Void Function(P), void Function(P)>(
        'tinyasr_file_finish');
    final next =
        lib.lookupFunction<S Function(P), S Function(P)>('tinyasr_file_next');
    final fileFree = lib.lookupFunction<Void Function(P), void Function(P)>(
        'tinyasr_file_free');
    final free =
        lib.lookupFunction<Void Function(P), void Function(P)>('tinyasr_free');

    final err = calloc<Uint8>(512).cast<Utf8>();
    final models = load('$dir\\models\\en-fa.tzf'.toNativeUtf8(),
        '$dir\\models\\silero_vad.onnx'.toNativeUtf8(), err, 512);
    if (models == nullptr) throw 'مدل بارگذاری نشد: ${err.toDartString()}';
    para(models, '$dir\\models\\tinypar.tpar'.toNativeUtf8(), err, 512);
    threads(models, (Platform.numberOfProcessors ~/ 2).clamp(1, 4));
    final f = fileNew(models, job.lang.toNativeUtf8(), 4);

    void drain() {
      for (var s = next(f); s != nullptr; s = next(f)) {
        final words = jsonDecode(s.toDartString()) as List;
        if (words.isNotEmpty) job.port.send({'words': words});
      }
    }

    const chunk = 16000 * 10;
    final buf = calloc<Float>(chunk);
    final input = await File(raw).open();
    final total = await input.length();
    var done = 0;
    while (done < total) {
      final bytes = await input.read(chunk * 4);
      if (bytes.isEmpty) break;
      done += bytes.length;
      final n = bytes.length ~/ 4;
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i < n; i++) {
        buf[i] = data.getFloat32(i * 4, Endian.little);
      }
      push(f, buf, n);
      drain();
      job.port.send({'progress': done / total});
    }
    await input.close();
    finish(f);
    drain();
    fileFree(f);
    free(models);
    calloc.free(buf);
    calloc.free(err);
    job.port.send({'done': true});
  } catch (e) {
    job.port.send({'error': '$e'});
  } finally {
    try {
      await tmp?.delete(recursive: true);
    } catch (_) {}
  }
}

void start(Job job) => Isolate.spawn(transcribe, job);
