import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// «Громкость» трека во времени — для эквалайзера живого фона.
///
/// Плеер не отдаёт спектр, а декодировать звук самим дорого. Зато сжатый звук
/// (AAC в m4a, Opus в webm, MP3 с переменным битрейтом) кодирует громкие и
/// насыщенные места бо́льшими кадрами, а тишину — крошечными. Размеры кадров
/// лежат прямо в контейнере, поэтому огибающая трека читается за миллисекунды:
/// вступления, тихие куплеты и «дропы» видны честно, по самому треку.
class AudioLevels {
  AudioLevels._();

  static String? _path;
  static int _parsedBytes = -1;
  static Float32List? _level; // 0..1, сглаженная громкость по кадрам
  static Float32List? _kick; // 0..1, резкие подъёмы (удары)
  static bool _busy = false;
  static double? _fps; // кадров в секунду у текущего файла
  static final Map<String, (int, Float32List?, Float32List?, double?)> _cache = {};

  /// Плеер открыл файл: читаем его огибающую (в фоне, не мешая UI).
  /// Растущий файл (YouTube качается во время игры) перечитываем по мере загрузки.
  static Future<void> use(String? path) async {
    if (path == null) {
      _path = null;
      _level = _kick = null;
      return;
    }
    if (path != _path) {
      _path = path;
      _parsedBytes = -1;
      final c = _cache[path];
      _level = c?.$2;
      _kick = c?.$3;
      _fps = c?.$4;
      if (c != null) _parsedBytes = c.$1;
    }
    await refresh();
  }

  /// Перечитать, если файл с прошлого раза вырос (докачивается).
  static Future<void> refresh() async {
    final path = _path;
    if (path == null || _busy) return;
    final int size;
    try {
      size = await File(path).length();
    } catch (_) {
      return;
    }
    if (size == _parsedBytes || size < 64 * 1024) return;
    _busy = true;
    try {
      final r = await Isolate.run(() => _analyze(path));
      if (_path != path) return;
      _parsedBytes = size;
      _level = r?.$1;
      _kick = r?.$2;
      _fps = r?.$3;
      _cache[path] = (size, _level, _kick, _fps);
      if (_cache.length > 40) _cache.remove(_cache.keys.first);
    } catch (e) {
      debugPrint('[Эквалайзер] $path: $e');
    } finally {
      _busy = false;
    }
  }

  /// Громкость и удар в момент [pos] трека длиной [duration]. null — нет данных
  /// (формат без кадров переменного размера: FLAC, WAV, MP3 с постоянным битрейтом).
  static (double, double)? at(Duration pos, Duration? duration) {
    final level = _level, kick = _kick;
    if (level == null || kick == null || duration == null || duration.inMilliseconds <= 0) {
      return null;
    }
    // Файл ещё докачивается — кадры покрывают только начало трека.
    final total = level.length;
    final f = pos.inMilliseconds / duration.inMilliseconds * _framesFor(duration, total);
    final i = f.floor();
    if (i < 0 || i >= total - 1) return null;
    // Между кадрами — плавно, без ступенек.
    final k = f - i;
    return (level[i] + (level[i + 1] - level[i]) * k, kick[i] + (kick[i + 1] - kick[i]) * k);
  }

  // Сколько кадров во всём треке: у растущего файла их меньше, чем будет.
  // Кадр AAC ~23 мс, Opus ~20 мс, MP3 ~26 мс — берём по частоте кадров файла.
  static double _framesFor(Duration d, int have) {
    final fps = _fps;
    return fps == null ? have.toDouble() : d.inMilliseconds / 1000 * fps;
  }

  // ---------------------------------------------------------------- разбор

  static (Float32List, Float32List, double)? _analyze(String path) {
    final bytes = File(path).readAsBytesSync();
    List<int>? sizes;
    double fps = 0;
    final ext = path.toLowerCase();
    if (_isMp4(bytes)) {
      sizes = _mp4Sizes(bytes);
      fps = 44100 / 1024;
    } else if (bytes.length > 4 && bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3) {
      sizes = _webmSizes(bytes);
      fps = 50; // Opus — кадры по 20 мс
    } else if (ext.endsWith('.mp3') || _looksMp3(bytes)) {
      final r = _mp3Sizes(bytes);
      sizes = r?.$1;
      fps = r?.$2 ?? 38.28;
    }
    if (sizes == null || sizes.length < 200) return null;
    final (level, kick) = _envelope(sizes, fps);
    return (level, kick, fps);
  }

  static bool _isMp4(Uint8List b) =>
      b.length > 12 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70; // ftyp

  static bool _looksMp3(Uint8List b) =>
      b.length > 3 && ((b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) || (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0));

  static int _u32(Uint8List b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  /// MP4/M4A: размеры кадров из stsz (обычный файл) или trun (фрагменты, как у YouTube).
  static List<int>? _mp4Sizes(Uint8List b) {
    final out = <int>[];
    const containers = {'moov', 'trak', 'mdia', 'minf', 'stbl', 'moof', 'traf'};
    void walk(int start, int end) {
      var o = start;
      while (o + 8 <= end) {
        var size = _u32(b, o);
        final type = String.fromCharCodes(b, o + 4, o + 8);
        var header = 8;
        if (size == 1 && o + 16 <= end) {
          // 64-битный размер: старшая часть почти всегда 0
          size = (_u32(b, o + 8) << 32) | _u32(b, o + 12);
          header = 16;
        } else if (size == 0) {
          size = end - o;
        }
        if (size < header || o + size > end) {
          if (o + size > end && containers.contains(type)) walk(o + header, end);
          return; // обрезанный хвост растущего файла
        }
        if (containers.contains(type)) {
          walk(o + header, o + size);
        } else if (type == 'stsz' && size >= header + 12) {
          final p = o + header;
          final fixed = _u32(b, p + 4);
          final count = _u32(b, p + 8);
          if (fixed == 0) {
            for (var i = 0; i < count && p + 12 + i * 4 + 4 <= o + size; i++) {
              out.add(_u32(b, p + 12 + i * 4));
            }
          }
        } else if (type == 'trun' && size >= header + 8) {
          final p = o + header;
          final flags = _u32(b, p) & 0xFFFFFF;
          final count = _u32(b, p + 4);
          var q = p + 8;
          if (flags & 0x1 != 0) q += 4;
          if (flags & 0x4 != 0) q += 4;
          final hasDur = flags & 0x100 != 0, hasSize = flags & 0x200 != 0;
          final hasFlags = flags & 0x400 != 0, hasCto = flags & 0x800 != 0;
          if (hasSize) {
            for (var i = 0; i < count; i++) {
              if (hasDur) q += 4;
              if (q + 4 > o + size) break;
              out.add(_u32(b, q));
              q += 4;
              if (hasFlags) q += 4;
              if (hasCto) q += 4;
            }
          }
        }
        o += size;
      }
    }

    walk(0, b.length);
    return out.isEmpty ? null : out;
  }

  /// WebM (Opus): размеры SimpleBlock/Block в кластерах.
  static List<int>? _webmSizes(Uint8List b) {
    final out = <int>[];
    // (значение, длина) переменной длины EBML; маска — для размеров.
    (int, int)? vint(int o, {bool mask = true}) {
      if (o >= b.length) return null;
      final first = b[o];
      var len = 1;
      while (len <= 8 && (first & (0x80 >> (len - 1))) == 0) {
        len++;
      }
      if (len > 8 || o + len > b.length) return null;
      var v = mask ? first & (0xFF >> len) : first;
      for (var i = 1; i < len; i++) {
        v = (v << 8) | b[o + i];
      }
      return (v, len);
    }

    void walk(int start, int end) {
      var o = start;
      while (o < end) {
        final id = vint(o, mask: false);
        if (id == null) return;
        final sz = vint(o + id.$2);
        if (sz == null) return;
        final dataStart = o + id.$2 + sz.$2;
        // «Неизвестный размер» (все единицы) — до конца родителя.
        final unknown = sz.$1 == (1 << (7 * sz.$2)) - 1;
        final dataEnd = unknown ? end : math.min(end, dataStart + sz.$1);
        switch (id.$1) {
          case 0x18538067 || 0x1F43B675 || 0xA0: // Segment, Cluster, BlockGroup
            walk(dataStart, dataEnd);
          case 0xA3 || 0xA1: // SimpleBlock, Block
            out.add(dataEnd - dataStart);
        }
        if (unknown) return;
        o = dataEnd;
      }
    }

    walk(0, b.length);
    return out.isEmpty ? null : out;
  }

  /// MP3: длины кадров по заголовкам. Постоянный битрейт ничего не даёт — null.
  static (List<int>, double)? _mp3Sizes(Uint8List b) {
    const rates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0];
    const rates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0];
    var o = 0;
    if (b.length > 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
      o = 10 + ((b[6] & 0x7F) << 21 | (b[7] & 0x7F) << 14 | (b[8] & 0x7F) << 7 | (b[9] & 0x7F));
    }
    final out = <int>[];
    var sr = 44100, perFrame = 1152;
    while (o + 4 <= b.length) {
      if (b[o] != 0xFF || (b[o + 1] & 0xE0) != 0xE0) {
        o++;
        continue;
      }
      final mpeg1 = (b[o + 1] & 0x18) == 0x18;
      final layer3 = (b[o + 1] & 0x06) == 0x02;
      final br = (mpeg1 ? rates : rates2)[(b[o + 2] >> 4) & 0xF];
      final srIdx = (b[o + 2] >> 2) & 0x3;
      if (br == 0 || srIdx == 3 || !layer3) {
        o++;
        continue;
      }
      sr = (mpeg1 ? const [44100, 48000, 32000] : const [22050, 24000, 16000])[srIdx];
      perFrame = mpeg1 ? 1152 : 576;
      final pad = (b[o + 2] >> 1) & 1;
      final len = (perFrame ~/ 8) * br * 1000 ~/ sr + pad;
      if (len < 24) {
        o++;
        continue;
      }
      out.add(len);
      o += len;
    }
    if (out.length < 200) return null;
    final distinct = out.toSet().length;
    if (distinct <= 3) return null; // постоянный битрейт
    return (out, sr / perFrame);
  }

  /// Размеры кадров → сглаженная громкость 0..1 и «удары» 0..1.
  static (Float32List, Float32List) _envelope(List<int> sizes, double fps) {
    final n = sizes.length;
    double smooth(int i, int half) {
      var s = 0.0, c = 0;
      for (var j = math.max(0, i - half); j <= math.min(n - 1, i + half); j++) {
        s += sizes[j];
        c++;
      }
      return s / c;
    }

    final short = math.max(1, (fps * 0.06).round()); // ~60 мс
    final long = math.max(2, (fps * 0.8).round()); // ~0.8 с
    final env = Float32List(n);
    final base = Float32List(n);
    for (var i = 0; i < n; i++) {
      env[i] = smooth(i, short);
      base[i] = smooth(i, long);
    }
    // Нормируем по перцентилям, чтобы тихий и громкий треки двигались одинаково живо.
    final sorted = Float32List.fromList(env)..sort();
    final lo = sorted[(n * 0.08).floor()];
    final hi = sorted[math.min(n - 1, (n * 0.97).floor())];
    final span = math.max(1.0, hi - lo);
    final level = Float32List(n);
    final kick = Float32List(n);
    for (var i = 0; i < n; i++) {
      level[i] = ((env[i] - lo) / span).clamp(0.0, 1.0);
      kick[i] = ((env[i] - base[i]) / (span * 0.35)).clamp(0.0, 1.0);
    }
    return (level, kick);
  }
}
