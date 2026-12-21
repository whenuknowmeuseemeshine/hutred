import 'package:flutter/material.dart';

import '../theme.dart';

/// Общие элементы нового вида (без «андроидного» Material):
/// переключатель как в iOS, строка с переключателем, сегменты, аватар-буква.

/// Переключатель 44×26: включён — белая дорожка и чёрный кружок,
/// выключен — серая дорожка. Кружок не меняет размер.
class HSwitch extends StatelessWidget {
  const HSwitch({super.key, required this.value, this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final on = st.mono ? const Color(0xFFF5F5F5) : accent;
    final onKnob = st.mono ? Colors.black : HutredTheme.onAccent(accent);
    final r = st.sharp ? 0.0 : 999.0;
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Opacity(
            opacity: enabled ? 1 : 0.4,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 44,
              height: 26,
              padding: const EdgeInsets.all(3),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? on : const Color(0xFF3A3A3A),
                borderRadius: BorderRadius.circular(r),
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: value ? onKnob : const Color(0xFFA0A0A0),
                  borderRadius: BorderRadius.circular(r),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Строка с переключателем — замена SwitchListTile: нажатие по всей строке,
/// подсветка вместо «круга».
class HSwitchTile extends StatelessWidget {
  const HSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.secondary,
    this.contentPadding,
    this.dense,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title;
  final Widget? subtitle;
  final Widget? secondary;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;

  @override
  Widget build(BuildContext context) {
    final lt = Theme.of(context).listTileTheme;
    final enabled = onChanged != null;
    return HPress(
      onTap: enabled ? () => onChanged!(!value) : null,
      radius: HutredStyle.of(context).radius,
      child: Padding(
        padding: contentPadding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          if (secondary != null) ...[
            IconTheme.merge(
                data: IconThemeData(color: lt.iconColor, size: 22), child: secondary!),
            const SizedBox(width: 16),
          ],
          Expanded(
            child: Opacity(
              opacity: enabled ? 1 : 0.5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (title != null)
                  DefaultTextStyle.merge(
                      style: lt.titleTextStyle ??
                          const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      child: title!),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                      style: lt.subtitleTextStyle ??
                          const TextStyle(fontSize: 13, color: HutredTheme.muted),
                      child: subtitle!),
                ],
              ]),
            ),
          ),
          const SizedBox(width: 12),
          HSwitch(value: value, onChanged: onChanged),
        ]),
      ),
    );
  }
}

/// Нажимаемая область: при наведении чуть светлее, при нажатии ещё светлее,
/// без «круга» от пальца.
class HPress extends StatefulWidget {
  const HPress({super.key, required this.child, this.onTap, this.onLongPress, this.radius = 8});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;

  @override
  State<HPress> createState() => _HPressState();
}

class _HPressState extends State<HPress> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final a = !enabled ? 0.0 : _down ? 0.08 : _hover ? 0.045 : 0.0;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: a),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Сегменты в одну строку (замена радиокнопок и выпадающих списков):
/// выбранный — белая плашка, остальные — серый текст.
class HSegmented<T> extends StatelessWidget {
  const HSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.expand = true,
  });

  /// Пары «значение — подпись».
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;

  /// true — на всю ширину поровну, false — по ширине подписей.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final sel = st.mono ? const Color(0xFFF5F5F5) : accent;
    final selFg = st.mono ? Colors.black : HutredTheme.onAccent(accent);
    final r = st.sharp ? 0.0 : 12.0;
    Widget seg((T, String) o) {
      final on = o.$1 == value;
      final w = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null || on ? null : () => onChanged!(o.$1),
        child: MouseRegion(
          cursor: onChanged == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: on ? sel : Colors.transparent,
              borderRadius: BorderRadius.circular(r - 2 < 0 ? 0 : r - 2),
            ),
            child: Text(o.$2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: on ? selFg : const Color(0xFFB0B0B0))),
          ),
        ),
      );
      return expand ? Expanded(child: w) : w;
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(r),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            seg(options[i]),
          ],
        ],
      ),
    );
  }
}

/// Круглый аватар без картинки: серый круг с первой буквой имени.
class HAvatar extends StatelessWidget {
  const HAvatar({super.key, required this.name, this.size = 40, this.image});
  final String name;
  final double size;
  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    final clean = name.replaceFirst('@', '').trim();
    final letter = clean.isEmpty ? '?' : clean.characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF2E2E2E),
        image: image == null ? null : DecorationImage(image: image!, fit: BoxFit.cover),
      ),
      child: image != null
          ? null
          : Text(letter,
              style: TextStyle(
                  fontSize: size * 0.42, fontWeight: FontWeight.w700, color: const Color(0xFFE0E0E0))),
    );
  }
}
