import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../services/audio_levels.dart';

/// Живой фон стиля «Моно» — как на сайте Hutred: по чёрному медленно плывут
/// размытые серые пятна света, внизу — полупрозрачный «эквалайзер».
/// Пока играет музыка, столбики двигаются; на паузе плавно затихают.
/// Рисуется одним CustomPainter без размытия (градиенты), поэтому дёшев;
/// когда окно не в фокусе или анимации выключены — замирает.
class MonoLiveBackdrop extends StatefulWidget {
  const MonoLiveBackdrop(
      {super.key, required this.ink, required this.playing, required this.child, this.levels});
  final Color ink;
  final bool playing;
  final Widget child;

  /// Громкость и «удар» трека прямо сейчас (0..1) — столбики идут за музыкой.
  /// null — данных нет, столбики двигаются сами.
  final (double, double)? Function()? levels;

  @override
  State<MonoLiveBackdrop> createState() => _MonoLiveBackdropState();
}

class _MonoLiveBackdropState extends State<MonoLiveBackdrop> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _clock = ValueNotifier<double>(0);
  Duration _last = Duration.zero;
  double _t = 0;
  // 0 — тишина, 1 — музыка: столбики разгоняются и затихают плавно.
  double _energy = 0;
  // Громкость трека (сглаженная) и удары; < 0 — данных о треке нет.
  double _level = -1;
  double _kick = 0;
  double _sinceRefresh = 0;
  final _bars = _Bars();
  bool _still = false;

  @override
  void initState() {
    super.initState();
    _energy = widget.playing ? 1 : 0;
    _ticker = createTicker(_tick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.of(context).disableAnimations;
    _sync();
  }

  @override
  void didUpdateWidget(MonoLiveBackdrop old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_still) {
      if (_ticker.isActive) _ticker.stop();
      _last = Duration.zero;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 0.0 : (now - _last).inMicroseconds / 1e6;
    _last = now;
    _t += dt.clamp(0.0, 0.1);
    final want = widget.playing ? 1.0 : 0.0;
    _energy += (want - _energy) * (dt * 1.6).clamp(0.0, 1.0);
    final lv = widget.playing ? widget.levels?.call() : null;
    if (lv == null) {
      _level = -1;
      _kick = 0;
    } else {
      final (l, k) = lv;
      if (_level < 0) _level = l;
      // Быстрая атака, плавный спад — как у стрелочного индикатора.
      _level += (l - _level) * (dt * (l > _level ? 18 : 6)).clamp(0.0, 1.0);
      _kick = math.max(k, _kick - dt * 3.5);
    }
    // Растущий файл (YouTube докачивается) — время от времени перечитываем.
    _sinceRefresh += dt;
    if (_sinceRefresh > 4) {
      _sinceRefresh = 0;
      unawaited(AudioLevels.refresh());
    }
    _clock.value = _t;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: widget.ink,
      child: Stack(children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
                painter: _LivePainter(_clock, () => _energy, () => (_level, _kick), _bars,
                    MediaQuery.paddingOf(context).bottom)),
          ),
        ),
        Positioned.fill(child: widget.child),
      ]),
    );
  }
}

class _LivePainter extends CustomPainter {
  _LivePainter(this.clock, this.energy, this.music, this.bars, this.safeBottom)
      : super(repaint: clock);

  /// Системный отступ снизу (полоска жестов на телефоне).
  final double safeBottom;
  final _Bars bars;
  final ValueNotifier<double> clock;
  final double Function() energy;
  final (double, double) Function() music;

  // Пятна: центр, куда плывёт, размер (доля большей стороны), цвет, период.
  static const _blobs = [
    (Offset(-0.05, -0.1), Offset(0.15, 0.06), 0.62, Color(0xFF5A5A5A), 26.0),
    (Offset(1.0, 0.25), Offset(0.78, 0.43), 0.52, Color(0xFF3D3D3D), 32.0),
    (Offset(0.45, 1.05), Offset(0.33, 0.85), 0.47, Color(0xFF2C2C2C), 38.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    final big = math.max(size.width, size.height);

    for (final (from, to, r, color, period) in _blobs) {
      // Туда-обратно с мягким разгоном, как ease-in-out alternate на сайте.
      final phase = (t / period) % 2;
      final k = 0.5 - 0.5 * math.cos(math.pi * (phase <= 1 ? phase : 2 - phase));
      final c = Offset.lerp(from, to, k)!;
      final center = Offset(c.dx * size.width, c.dy * size.height);
      final radius = big * r * (0.95 + 0.1 * k);
      // Пятно — маленькая готовая картинка, растянутая с плавной интерполяцией.
      // Огромный радиальный градиент на части телефонов (и в эмуляторе)
      // рисовался с «зубцами» по краю.
      final img = _blob(color);
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromCircle(center: center, radius: radius),
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    // Эквалайзер внизу: реже и тише, чем раньше, и гаснет кверху —
    // фон, а не «забор» за списком.
    final e = energy();
    final (lvl, kick) = music();
    final phone = size.width < 700;
    // На телефоне столбики выше и заметнее — их видно за списком, как в макете.
    final zone = size.height * (phone ? 0.62 : 0.4);
    final count = (size.width / 24).clamp(12, 90).round();
    final gap = phone ? 9.0 : 12.0;
    final w = (size.width - gap * (count + 1)) / count;
    if (w <= 0) return;
    final heights = bars.step(t, count, e, lvl, kick);
    // Столбики стоят на верхнем крае нижней панели (на телефоне — над
    // мини-плеером и меню), а не уходят под неё: так их видно, как в макете.
    final base = size.height - (phone ? 138 + safeBottom : 84);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          // Тише, как в макете: фон, а не яркие полосы за списком.
          Colors.white.withValues(alpha: phone ? 0.10 : 0.07),
          Colors.white.withValues(alpha: phone ? 0.035 : 0.022),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0, 0.55, 1],
      ).createShader(Rect.fromLTWH(0, base - zone, size.width, zone));
    for (var i = 0; i < count; i++) {
      final h = zone * heights[i];
      final x = gap + i * (w + gap);
      canvas.drawRRect(
        RRect.fromRectAndCorners(Rect.fromLTWH(x, base - h, w, h + (size.height - base)),
            topLeft: const Radius.circular(4), topRight: const Radius.circular(4)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) => false;

  static final _blobCache = <int, ui.Image>{};

  /// Мягкое пятно 96×96: плавный спад почти по Гауссу.
  static ui.Image _blob(Color color) => _blobCache.putIfAbsent(color.toARGB32(), () {
        const n = 96.0;
        final rec = ui.PictureRecorder();
        final cv = Canvas(rec);
        cv.drawCircle(
          const Offset(n / 2, n / 2),
          n / 2,
          Paint()
            ..shader = RadialGradient(colors: [
              color.withValues(alpha: 0.26),
              color.withValues(alpha: 0.21),
              color.withValues(alpha: 0.14),
              color.withValues(alpha: 0.07),
              color.withValues(alpha: 0.025),
              color.withValues(alpha: 0),
            ], stops: const [0, 0.2, 0.4, 0.6, 0.8, 1])
                .createShader(const Rect.fromLTWH(0, 0, n, n)),
        );
        return rec.endRecording().toImageSync(n.toInt(), n.toInt());
      });
}


/// Высоты столбиков с «инерцией», как в анализаторах звука: вверх — быстро,
/// вниз — плавно (атака и спад), соседние столбики сглажены между собой.
/// Считается по реальному времени кадра, поэтому одинаково плавно при любой
/// частоте кадров.
class _Bars {
  Float64List _h = Float64List(0);
  Float64List _tmp = Float64List(0);
  double _last = -1;

  Float64List step(double t, int count, double energy, double lvl, double kick) {
    if (_h.length != count) {
      _h = Float64List(count)..fillRange(0, count, 0.5);
      _tmp = Float64List(count);
    }
    final dt = _last < 0 ? 0.016 : (t - _last).clamp(0.0, 0.1);
    _last = t;
    final real = lvl >= 0;
    for (var i = 0; i < count; i++) {
      // Плавные «волны» по ширине: медленные синусы, без дёрганья.
      final a = math.sin(t * 1.7 + i * 0.37) * 0.5 + 0.5;
      final b = math.sin(t * 2.9 + i * 0.83 + 1.7) * 0.5 + 0.5;
      final c = math.sin(t * 0.6 + i * 0.13) * 0.5 + 0.5;
      final shape = 0.5 * a + 0.3 * b + 0.2 * c;
      final center = 1 - ((i / (count - 1)) - 0.5).abs() * 1.4;
      // Под музыкой: от 40% до 100% зоны; удары подбрасывают середину.
      final playing = real
          ? 0.4 + 0.42 * lvl * (0.35 + 0.65 * shape) + 0.2 * kick * center.clamp(0.0, 1.0) * b
          : 0.4 + 0.4 * shape;
      // На паузе — низкие, чуть дышащие.
      final idle = 0.32 + 0.06 * c;
      _tmp[i] = idle + (playing - idle) * energy;
    }
    for (var i = 0; i < count; i++) {
      // Соседи сглаживают друг друга — получается волна, а не «расчёска».
      final l = _tmp[i > 0 ? i - 1 : i], r = _tmp[i < count - 1 ? i + 1 : i];
      final target = (0.25 * l + 0.5 * _tmp[i] + 0.25 * r).clamp(0.0, 1.0);
      final speed = target > _h[i] ? 14.0 : 4.0; // атака / спад
      _h[i] += (target - _h[i]) * (1 - math.exp(-speed * dt));
    }
    return _h;
  }
}
