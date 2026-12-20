import 'dart:async';
import 'dart:math' as math;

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
    // ~30 кадров в секунду: фону больше не нужно, а батарея и игры скажут спасибо.
    if (_t - _clock.value >= 1 / 30) _clock.value = _t;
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
            child: CustomPaint(painter: _LivePainter(_clock, () => _energy, () => (_level, _kick))),
          ),
        ),
        Positioned.fill(child: widget.child),
      ]),
    );
  }
}

class _LivePainter extends CustomPainter {
  _LivePainter(this.clock, this.energy, this.music) : super(repaint: clock);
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
      final paint = Paint()
        ..shader = RadialGradient(colors: [
          color.withValues(alpha: 0.30),
          color.withValues(alpha: 0.12),
          color.withValues(alpha: 0),
        ], stops: const [0, 0.45, 1])
            .createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    // Эквалайзер внизу: столбики ~ каждые 14 px, высота до трети экрана.
    final e = energy();
    final (lvl, kick) = music();
    final real = lvl >= 0;
    final zone = size.height * 0.34;
    final count = (size.width / 14).clamp(16, 120).round();
    const gap = 6.0;
    final w = (size.width - gap * (count + 1)) / count;
    if (w <= 0) return;
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [Colors.white.withValues(alpha: 0.14), Colors.white.withValues(alpha: 0)],
      ).createShader(Rect.fromLTWH(0, size.height - zone, size.width, zone));
    for (var i = 0; i < count; i++) {
      // Несколько синусов с разными частотами — похоже на живой спектр.
      final a = math.sin(t * 2.1 + i * 0.55) * 0.5 + 0.5;
      final b = math.sin(t * 3.7 + i * 1.31 + 1.7) * 0.5 + 0.5;
      final c = math.sin(t * 0.9 + i * 0.21) * 0.5 + 0.5;
      final shape = 0.45 * a + 0.35 * b + 0.2 * c;
      // По треку: общая высота — громкость, удары подбрасывают середину.
      final center = 1 - ((i / (count - 1)) - 0.5).abs() * 1.2;
      final active = real
          ? 0.06 + 0.86 * (lvl * (0.35 + 0.65 * shape)) + 0.25 * kick * center * b
          : 0.12 + 0.78 * shape;
      // На паузе — низкие, едва дышащие.
      final idle = 0.08 + 0.04 * c;
      final h = zone * (idle + (active.clamp(0.0, 1.0) - idle) * e);
      final x = gap + i * (w + gap);
      canvas.drawRRect(
        RRect.fromRectAndCorners(Rect.fromLTWH(x, size.height - h, w, h),
            topLeft: const Radius.circular(4), topRight: const Radius.circular(4)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) => false;
}
