import 'dart:io';
import 'dart:ui' as ui; // ignore: unused_import

import 'package:flutter/material.dart';

/// Свой фон (картинка или GIF), сильно размытый и затемнённый,
/// чтобы не мешать читать список.
class BlurredBackground extends StatelessWidget {
  const BlurredBackground({super.key, required this.imagePath, required this.child});

  final String? imagePath;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final path = imagePath;
    if (path == null) return child;
    final ink = Theme.of(context).canvasColor;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Маленькая копия картинки, растянутая с плавной интерполяцией, —
        // мягкое пятно света без фильтра размытия (он давал квадраты).
        Image.file(File(path),
            cacheWidth: 32,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                ink.withValues(alpha: 0.55),
                ink.withValues(alpha: 0.75),
                ink.withValues(alpha: 0.9),
              ],
            ),
          ),
        ),
        child,
      ],
    );
  }
}
