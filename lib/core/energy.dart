import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
// ignore: implementation_imports
import 'package:media_kit/generated/libmpv/bindings.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// One frame every 40 ms. Each byte: bit 7 = a beat starts here, bits 0-6 = loudness 0..127.
const energyFrameMs = 40;

/// Loudness and beats for a whole song, computed once and cached on disk.
///
/// The song is decoded with the OS's own decoder (Media Foundation on Windows,
/// MediaCodec on Android, the system libmpv on Linux) to ~8 kHz mono PCM.
/// No microphone, no audio-capture permission. Returns null if the format can't be decoded.
Future<Uint8List?> loadEnergy(String file, String cacheDir) async {
  final stat = File(file).statSync();
  if (stat.type == FileSystemEntityType.notFound) return null;
  // Stable across runs (String.hashCode is not guaranteed to be).
  final key = md5.convert(utf8.encode('$file|${stat.size}|${stat.modified.millisecondsSinceEpoch}')).toString();
  final cached = File(p.join(cacheDir, '$key.nrg'));
  if (cached.existsSync()) return cached.readAsBytesSync();
  // Private scratch folder inside the app's own data, never the shared temp dir,
  // so another user can't plant a symlink where the decoder writes.
  final work = Directory(p.join(cacheDir, 'work'))..createSync(recursive: true);
  final tmp = p.join(work.path, '$key.pcm');
  Uint8List? map;
  try {
    if (Platform.isWindows) {
      map = await Isolate.run(() => _windows(file, tmp));
    } else if (Platform.isAndroid) {
      final ok = await const MethodChannel('lumora/decode').invokeMethod<bool>('decode', {'in': file, 'out': tmp});
      map = ok == true ? await Isolate.run(() => _readRaw(tmp)) : null;
    } else {
      final lib = NativeLibrary.path;
      map = await Isolate.run(() => _mpvEncode(lib, file, tmp));
    }
  } finally {
    for (final f in [tmp, '$tmp.part']) {
      try {
        File(f).deleteSync();
      } catch (_) {}
    }
  }
  if (map == null) return null;
  cached.writeAsBytesSync(map);
  _prune(Directory(cacheDir));
  return map;
}

/// Keeps the cache to the most recent [_maxCached] songs (~6 KB each).
const _maxCached = 3000;
void _prune(Directory dir) {
  try {
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.nrg')).toList();
    if (files.length <= _maxCached) return;
    files.sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
    for (final f in files.take(files.length - _maxCached)) {
      f.deleteSync();
    }
  } catch (_) {}
}

/// Songs longer than this are only analysed up to here (audiobooks, DJ mixes);
/// the visuals fall back to a gentle sway after it. Keeps memory and disk bounded.
const maxAnalysedMinutes = 30;

typedef _DecodeC = ffi.Int32 Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>);
typedef _DecodeDart = int Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>);

Uint8List? _windows(String file, String tmp) {
  final _DecodeDart decode;
  try {
    decode = ffi.DynamicLibrary.executable().lookupFunction<_DecodeC, _DecodeDart>('lumora_decode_pcm');
  } catch (_) {
    return null; // e.g. running under a host that isn't Lumora's own runner
  }
  final a = file.toNativeUtf16(), b = tmp.toNativeUtf16();
  try {
    if (decode(a, b) != 0) return null;
    return _readRaw(tmp);
  } finally {
    calloc
      ..free(a)
      ..free(b);
  }
}

/// int32 rate, int32 channels(1), int16 samples.
Uint8List? _readRaw(String path) {
  final f = File(path);
  if (!f.existsSync()) return null;
  final bytes = f.readAsBytesSync();
  if (bytes.length < 16) return null;
  final head = ByteData.sublistView(bytes, 0, 8);
  final rate = head.getInt32(0, Endian.little);
  if (rate < 2000 || rate > 200000) return null;
  final cap = rate * 60 * maxAnalysedMinutes * 2;
  final end = 8 + (math.min(bytes.length - 8, cap) & ~1);
  return energyFromPcm(ByteData.sublistView(bytes, 8, end), rate);
}

/// Linux: the distro libmpv has full FFmpeg, so its encode mode can write a WAV.
Uint8List? _mpvEncode(String lib, String file, String tmp) {
  final mpv = MPV(ffi.DynamicLibrary.open(lib));
  final h = mpv.mpv_create();
  if (h == ffi.nullptr) return null;
  void opt(String k, String v) {
    final a = k.toNativeUtf8(), b = v.toNativeUtf8();
    mpv.mpv_set_option_string(h, a.cast(), b.cast());
    calloc
      ..free(a)
      ..free(b);
  }

  try {
    for (final (k, v) in [
      ('config', 'no'), ('terminal', 'no'), ('idle', 'no'), ('vid', 'no'), ('sid', 'no'),
      ('audio-display', 'no'), ('replaygain', 'no'), ('load-scripts', 'no'),
      ('o', tmp), ('of', 'wav'), ('oac', 'pcm_s16le'),
      ('audio-channels', 'mono'), ('audio-samplerate', '8000'), ('audio-format', 's16'),
      ('length', '${maxAnalysedMinutes * 60}'),
    ]) {
      opt(k, v);
    }
    if (mpv.mpv_initialize(h) < 0) return null;
    final args = calloc<ffi.Pointer<ffi.Int8>>(3);
    final c0 = 'loadfile'.toNativeUtf8(), c1 = file.toNativeUtf8();
    args[0] = c0.cast();
    args[1] = c1.cast();
    args[2] = ffi.nullptr;
    mpv.mpv_command(h, args);
    calloc
      ..free(c0)
      ..free(c1)
      ..free(args);
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (DateTime.now().isBefore(deadline)) {
      final e = mpv.mpv_wait_event(h, 1).ref.event_id;
      if (e == mpv_event_id.MPV_EVENT_END_FILE || e == mpv_event_id.MPV_EVENT_SHUTDOWN) break;
    }
  } finally {
    mpv.mpv_terminate_destroy(h); // flushes and closes the WAV
  }
  final f = File(tmp);
  if (!f.existsSync()) return null;
  return energyFromWav(f.readAsBytesSync());
}

/// 8 kHz mono s16 WAV → energy map.
Uint8List? energyFromWav(Uint8List wav) {
  var data = -1;
  for (var i = 12; i + 8 < wav.length && i < 4096; i++) {
    if (wav[i] == 0x64 && wav[i + 1] == 0x61 && wav[i + 2] == 0x74 && wav[i + 3] == 0x61) {
      data = i + 8;
      break;
    }
  }
  if (data < 0) return null;
  return energyFromPcm(ByteData.sublistView(wav, data, data + ((wav.length - data) & ~1)), 8000);
}

/// Mono int16 little-endian PCM at [rate] Hz → energy map.
Uint8List? energyFromPcm(ByteData pcm, int rate) {
  if (rate < 2000) return null;
  final per = rate * energyFrameMs ~/ 1000;
  final frames = pcm.lengthInBytes ~/ 2 ~/ per;
  if (frames < 5) return null;
  final loud = Float64List(frames), bass = Float64List(frames);
  var lp = 0.0;
  final k = 1 - math.exp(-2 * math.pi * 150 / rate); // one-pole low-pass ≈ 150 Hz
  for (var f = 0; f < frames; f++) {
    var sum = 0.0, bsum = 0.0;
    for (var i = 0; i < per; i++) {
      final s = pcm.getInt16((f * per + i) * 2, Endian.little) / 32768;
      lp += (s - lp) * k;
      sum += s * s;
      bsum += lp * lp;
    }
    loud[f] = math.sqrt(sum / per);
    bass[f] = math.sqrt(bsum / per);
  }
  // Normalise loudness against this song's own loud parts so quiet songs still move.
  final sorted = Float64List.fromList(loud)..sort();
  final ref = math.max(sorted[(frames * .95).floor().clamp(0, frames - 1)], 1e-4);
  final out = Uint8List(frames);
  var last = -100;
  for (var f = 0; f < frames; f++) {
    final db = 20 * math.log(loud[f] / ref) / math.ln10; // 0 dB = loud part of this song
    final level = ((db + 30) / 30).clamp(0.0, 1.0);
    var v = (level * 127).round();
    // Beat: bass jumps well above its last second, is a local peak, and is ≥ 260 ms after the previous one.
    var mean = 0.0;
    final from = math.max(0, f - 25);
    for (var j = from; j < f; j++) {
      mean += bass[j];
    }
    mean = f > from ? mean / (f - from) : bass[f];
    final peak = f + 1 >= frames || bass[f] >= bass[f + 1];
    if (peak && bass[f] > mean * 1.35 && bass[f] > ref * .08 && f - last >= 7) {
      v |= 0x80;
      last = f;
    }
    out[f] = v;
  }
  return out;
}
