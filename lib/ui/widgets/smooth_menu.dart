import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Пункт меню нового вида. Один список пунктов показывается по-разному:
/// на компьютере — компактным меню у курсора (с подменю сбоку),
/// на телефоне — шторкой снизу.
class HMenuItem<T> {
  const HMenuItem(this.value, this.icon, this.text, {this.danger = false})
      : children = null,
        divider = false;

  /// Пункт с подменю («Ещё»). На телефоне его пункты показываются в шторке сразу.
  const HMenuItem.sub(this.icon, this.text, this.children)
      : value = null,
        danger = false,
        divider = false;

  const HMenuItem.divider()
      : value = null,
        icon = null,
        text = '',
        danger = false,
        children = null,
        divider = true;

  final T? value;
  final IconData? icon;
  final String text;
  final bool danger;
  final List<HMenuItem<T>>? children;
  final bool divider;
}

const _menuBg = Color(0xFF242424);
const _danger = Color(0xFFFF7A7A);

/// Меню у точки [at] (координаты оверлея). Не помещается снизу — сдвигается
/// вверх ровно настолько, насколько нужно (а не переворачивается целиком).
Future<T?> showHMenu<T>(BuildContext context,
    {required Offset at, Offset? alt, required List<HMenuItem<T>> items}) {
  final nav = Navigator.of(context, rootNavigator: true);
  return nav.push<T>(_HMenuRoute<T>(
    at: at,
    alt: alt,
    items: items,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    capturedThemes: InheritedTheme.capture(from: context, to: nav.context),
  ));
}

/// Меню у виджета (кнопки «⋮»): под ним, а если не влезает — над ним.
Future<T?> showHMenuFor<T>(BuildContext context, {required List<HMenuItem<T>> items}) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay =
      Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
  if (box == null) return Future.value(null);
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final at = topLeft + Offset(box.size.width, box.size.height);
  return showHMenu<T>(context, at: at, alt: topLeft, items: items);
}

/// Шторка снизу: сверху [header] (обложка и название), ниже пункты.
/// Пункты подменю показываются сразу, отдельным блоком после черты.
Future<T?> showHSheet<T>(BuildContext context,
    {Widget? header, required List<HMenuItem<T>> items}) {
  final flat = <HMenuItem<T>>[];
  for (final i in items) {
    if (i.children != null) {
      flat.add(HMenuItem<T>.divider());
      flat.addAll(i.children!);
    } else {
      flat.add(i);
    }
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(ctx).bottom + 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (header != null) ...[
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 12), child: header),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
            const SizedBox(height: 6),
          ],
          for (final (n, i) in flat.indexed)
            if (i.divider)
              // Черта между группами, но не первой строкой и не две подряд.
              (n == 0 || flat[n - 1].divider)
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
                      child: Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)))
            else
              _SheetRow(item: i, onTap: () => Navigator.pop(ctx, i.value)),
        ]),
      ),
    ),
  );
}

/// Шапка шторки: обложка, название и подпись.
class HSheetHeader extends StatelessWidget {
  const HSheetHeader({super.key, required this.art, required this.title, this.subtitle});
  final Widget art;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox.square(dimension: 52, child: art),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: HutredTheme.muted)),
          ]),
        ),
      ]);
}

class _SheetRow extends StatefulWidget {
  const _SheetRow({required this.item, required this.onTap});
  final HMenuItem item;
  final VoidCallback onTap;

  @override
  State<_SheetRow> createState() => _SheetRowState();
}

class _SheetRowState extends State<_SheetRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.item.danger ? _danger : HutredTheme.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        color: Colors.white.withValues(alpha: _down ? 0.06 : 0),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        child: Row(children: [
          Icon(widget.item.icon, size: 22, color: widget.item.danger ? _danger : const Color(0xFFCFCFCF)),
          const SizedBox(width: 18),
          Expanded(child: Text(widget.item.text, style: TextStyle(fontSize: 16, color: c))),
        ]),
      ),
    );
  }
}

class _HMenuRoute<T> extends PopupRoute<T> {
  _HMenuRoute({
    required this.at,
    required this.alt,
    required this.items,
    required this.barrierLabel,
    required this.capturedThemes,
  });

  final Offset at;
  final Offset? alt;
  final List<HMenuItem<T>> items;
  final CapturedThemes capturedThemes;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 130);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 80);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondary) {
    final menu = Material(
      color: _menuBg,
      elevation: 16,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HutredStyle.of(context).sharp ? 0 : 12),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
        child: IntrinsicWidth(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final i in items)
                if (i.divider)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                    child: Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
                  )
                else
                  _MenuRow<T>(item: i),
            ]),
          ),
        ),
      ),
    );
    return capturedThemes.wrap(
      MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: CustomSingleChildLayout(
          delegate: _MenuPosition(at, alt, MediaQuery.paddingOf(context)),
          child: _Appear(animation: animation, child: menu),
        ),
      ),
    );
  }
}

class _MenuRow<T> extends StatefulWidget {
  const _MenuRow({required this.item});
  final HMenuItem<T> item;

  @override
  State<_MenuRow<T>> createState() => _MenuRowState<T>();
}

class _MenuRowState<T> extends State<_MenuRow<T>> {
  bool _hover = false;

  Future<void> _activate() async {
    final i = widget.item;
    if (i.children == null) {
      Navigator.pop(context, i.value);
      return;
    }
    // Подменю — сбоку от строки: справа, а если не влезает — слева.
    final box = context.findRenderObject() as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final tl = box.localToGlobal(Offset.zero, ancestor: overlay);
    final v = await showHMenu<T>(context,
        at: tl + Offset(box.size.width + 6, -4), alt: tl + const Offset(-6, -4), items: i.children!);
    if (v != null && mounted) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    final c = i.danger ? _danger : HutredTheme.text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _activate,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _hover ? 0.08 : 0),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            Icon(i.icon, size: 18, color: i.danger ? _danger : const Color(0xFFBDBDBD)),
            const SizedBox(width: 12),
            Expanded(child: Text(i.text, style: TextStyle(fontSize: 14, color: c))),
            if (i.children != null)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF9A9A9A)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Меню у точки, но целиком на экране. По горизонтали не влезает справа —
/// встаёт слева от [alt] (или от точки). По вертикали не переворачивается,
/// а сдвигается вверх ровно на сколько нужно — так меню остаётся у курсора.
class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.at, this.alt, this.padding);
  final Offset at;
  final Offset? alt;
  final EdgeInsets padding;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(Size(
        math.max(0, c.maxWidth - _margin * 2),
        math.max(0, c.maxHeight - padding.vertical - _margin * 2),
      ));

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = at.dx;
    if (x + child.width > size.width - _margin) x = (alt?.dx ?? at.dx) - child.width;
    final maxY = size.height - padding.bottom - child.height - _margin;
    var y = math.min(at.dy, maxY);
    x = x.clamp(_margin, math.max(_margin, size.width - child.width - _margin));
    y = y.clamp(padding.top + _margin, math.max(padding.top + _margin, maxY));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuPosition old) =>
      old.at != at || old.alt != alt || old.padding != padding;
}

/// Проявление: прозрачность и масштаб 0.97 → 1.
class _Appear extends StatelessWidget {
  const _Appear({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved =
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.97, end: 1).animate(curved),
        alignment: Alignment.topLeft,
        child: child,
      ),
    );
  }
}

/// Всплывающее окошко над кнопкой [anchor] (или под ней, если сверху мало места) —
/// как «Устройства» в Spotify. Закрывается кликом мимо или Esc.
Future<T?> showHPopover<T>(BuildContext anchor, {required Widget child, double width = 340}) {
  final nav = Navigator.of(anchor, rootNavigator: true);
  final overlay = nav.overlay!.context.findRenderObject() as RenderBox;
  final box = anchor.findRenderObject() as RenderBox;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  return nav.push<T>(_PopoverRoute<T>(
    rect: rect,
    width: width,
    child: child,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    capturedThemes: InheritedTheme.capture(from: anchor, to: nav.context),
  ));
}

class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({
    required this.rect,
    required this.width,
    required this.child,
    required this.barrierLabel,
    required this.capturedThemes,
  });

  final Rect rect;
  final double width;
  final Widget child;
  final CapturedThemes capturedThemes;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 90);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondary) {
    final panel = Material(
      color: _menuBg,
      elevation: 18,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HutredStyle.of(context).sharp ? 0 : 16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
      ),
    );
    final curved =
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
    return capturedThemes.wrap(CustomSingleChildLayout(
      delegate: _PopoverPosition(rect),
      child: FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(curved),
          child: panel,
        ),
      ),
    ));
  }
}

class _PopoverPosition extends SingleChildLayoutDelegate {
  _PopoverPosition(this.rect);
  final Rect rect;
  static const _gap = 10.0, _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(
      Size(c.maxWidth - _margin * 2, math.max(120, c.maxHeight - _margin * 2)));

  @override
  Offset getPositionForChild(Size size, Size child) {
    // По центру кнопки, но в пределах окна.
    final x = (rect.center.dx - child.width / 2)
        .clamp(_margin, math.max(_margin, size.width - child.width - _margin));
    final above = rect.top - _gap - child.height;
    final y = above >= _margin
        ? above
        : math.min(rect.bottom + _gap, size.height - child.height - _margin);
    return Offset(x.toDouble(), y);
  }

  @override
  bool shouldRelayout(_PopoverPosition old) => old.rect != rect;
}
