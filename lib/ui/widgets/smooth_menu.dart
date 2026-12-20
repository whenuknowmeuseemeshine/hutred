import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Контекстное меню в точке клика — без «андроидного» раскрытия по высоте:
/// панель мягко проявляется и чуть подрастает от места клика, как в macOS/iOS.
/// Пункты — обычные PopupMenuItem/PopupMenuDivider (их же показывает «⋮»).
Future<T?> showSmoothMenu<T>(BuildContext context,
    {required Offset at, required List<PopupMenuEntry<T>> items}) {
  return Navigator.of(context).push<T>(_SmoothMenuRoute<T>(
    at: at,
    items: items,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    capturedThemes: InheritedTheme.capture(from: context, to: Navigator.of(context).context),
  ));
}

class _SmoothMenuRoute<T> extends PopupRoute<T> {
  _SmoothMenuRoute({
    required this.at,
    required this.items,
    required this.barrierLabel,
    required this.capturedThemes,
  });

  final Offset at;
  final List<PopupMenuEntry<T>> items;
  final CapturedThemes capturedThemes;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 90);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondary) {
    final theme = Theme.of(context);
    final menu = Material(
      color: theme.popupMenuTheme.color ?? const Color(0xFF1E1E1E),
      elevation: 12,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
        child: IntrinsicWidth(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: ListBody(children: items),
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
          delegate: _MenuPosition(at, MediaQuery.paddingOf(context)),
          child: _Appear(animation: animation, at: at, child: menu),
        ),
      ),
    );
  }
}

/// Меню у точки клика, но целиком на экране: не влезает справа — левее,
/// снизу — выше.
class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.at, this.padding);
  final Offset at;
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
    var y = at.dy;
    if (x + child.width > size.width - _margin) x = at.dx - child.width;
    if (y + child.height > size.height - padding.bottom - _margin) y = at.dy - child.height;
    x = x.clamp(_margin, math.max(_margin, size.width - child.width - _margin));
    y = y.clamp(padding.top + _margin,
        math.max(padding.top + _margin, size.height - padding.bottom - child.height - _margin));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuPosition old) => old.at != at || old.padding != padding;
}

/// Проявление: прозрачность и масштаб 0.96 → 1 от угла, ближнего к клику.
class _Appear extends StatelessWidget {
  const _Appear({required this.animation, required this.at, required this.child});
  final Animation<double> animation;
  final Offset at;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
        alignment: Alignment.topLeft,
        child: child,
      ),
    );
  }
}
