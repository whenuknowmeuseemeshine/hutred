import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Телефон или планшет: закрываем шторки смахиванием, без стрелок.
bool get isTouchPlatform =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.android;

/// Шторка, которая закрывается смахиванием вниз, как в iOS:
/// - тянешь за неподвижную часть (шапку, кнопки) — шторка едет за пальцем;
/// - тянешь список, который уже в самом верху, — дальше едет шторка, а не список;
/// - отпустил далеко или смахнул быстро — закрылась, иначе плавно вернулась.
///
/// Работает и с вложенным списком: пока шторку тянут, список стоит на месте,
/// а если повести палец обратно вверх — шторка встаёт на место и список
/// снова прокручивается тем же движением.
class SwipeDownToClose extends StatefulWidget {
  const SwipeDownToClose({
    super.key,
    required this.child,
    this.onClose,
    this.enabled = true,
  });

  final Widget child;

  /// Что сделать при закрытии. По умолчанию — `Navigator.maybePop`.
  final VoidCallback? onClose;

  final bool enabled;

  @override
  State<SwipeDownToClose> createState() => _SwipeDownToCloseState();
}

class _SwipeDownToCloseState extends State<SwipeDownToClose>
    with SingleTickerProviderStateMixin {
  /// Закрываем, если протащили дальше этой доли высоты…
  static const _closeFraction = 0.22;

  /// …или смахнули быстрее (точек в секунду).
  static const _closeVelocity = 700.0;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(() {
      final a = _settleAnim;
      if (a != null) setState(() => _offset = a.value);
    });
  Animation<double>? _settleAnim;

  final _pull = _PullState();
  late final ScrollPhysics _physics = _PullPhysics(
    _pull,
    parent: defaultTargetPlatform == TargetPlatform.iOS
        ? const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics())
        : const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
  );

  /// Один и тот же объект между перестройками: иначе списки внутри
  /// пересоздавали бы прокрутку на каждом кадре, пока тянешь.
  ScrollBehavior? _behavior;

  double _offset = 0;
  int? _pointer;
  VelocityTracker? _tracker;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _behavior = ScrollConfiguration.of(context)
        .copyWith(physics: _physics, overscroll: false);
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _stopSettle() {
    if (_settle.isAnimating) _settle.stop();
  }

  void _animateTo(double target) {
    _settleAnim = Tween<double>(begin: _offset, end: target)
        .animate(CurvedAnimation(parent: _settle, curve: Curves.easeOutCubic));
    _settle.forward(from: 0);
  }

  void _moveBy(double dy) {
    _stopSettle();
    setState(() => _offset = math.max(0.0, _offset + dy));
  }

  /// Палец отпустили: закрыть или вернуть на место.
  void _release(double velocity) {
    if (_offset <= 0) return;
    final h = context.size?.height ?? 600;
    if (_offset > h * _closeFraction || velocity > _closeVelocity) {
      _close();
    } else {
      _animateTo(0);
    }
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    Navigator.of(context).maybePop().then((popped) {
      // Закрыть не дали (например, PopScope) — возвращаем шторку.
      if (!popped && mounted) {
        _closing = false;
        _animateTo(0);
      }
    });
  }

  /// Список упёрся в верх и его тянут дальше вниз — начинаем тянуть шторку.
  bool _onScroll(ScrollNotification n) {
    if (_pull.active || n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      _pull.active = true;
      _moveBy(-n.overscroll);
    }
    return false;
  }

  void _pointerDown(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _tracker = VelocityTracker.withKind(e.kind)..addPosition(e.timeStamp, e.position);
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    _tracker?.addPosition(e.timeStamp, e.position);
    if (!_pull.active) return;
    _moveBy(e.delta.dy);
    // Шторка вернулась на место — дальше палец снова крутит список.
    if (_offset <= 0) _pull.active = false;
  }

  void _pointerEnd(PointerEvent e, {required bool cancelled}) {
    if (e.pointer != _pointer) return;
    final v = cancelled ? 0.0 : (_tracker?.getVelocity().pixelsPerSecond.dy ?? 0.0);
    _pointer = null;
    _tracker = null;
    if (!_pull.active) return;
    _pull.active = false;
    if (cancelled) {
      _animateTo(0);
    } else {
      _release(v);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Transform.translate(
      offset: Offset(0, _offset),
      child: Listener(
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: (e) => _pointerEnd(e, cancelled: false),
        onPointerCancel: (e) => _pointerEnd(e, cancelled: true),
        // Неподвижные части (шапка, кнопки снизу). Списки забирают
        // вертикальные движения себе — для них работает _onScroll.
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          onVerticalDragUpdate: (d) => _moveBy(d.primaryDelta ?? 0),
          onVerticalDragEnd: (d) => _release(d.primaryVelocity ?? 0),
          onVerticalDragCancel: () => _release(0),
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ScrollConfiguration(
              // Наверху список не «пружинит», а отдаёт движение шторке.
              behavior: _behavior!,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Общее состояние для физики: тянут ли сейчас шторку.
/// Один и тот же объект на всё время жизни шторки, поэтому смена
/// состояния не пересоздаёт прокрутку посреди движения пальца.
class _PullState {
  bool active = false;
}

class _PullPhysics extends ScrollPhysics {
  const _PullPhysics(this.pull, {super.parent});

  final _PullState pull;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(pull, parent: buildParent(ancestor));

  /// Пока тянут шторку — список стоит на месте.
  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (pull.active && position.axis == Axis.vertical) return 0;
    return super.applyPhysicsToUserOffset(position, offset);
  }

  /// Вверху вертикального списка — жёсткий край: лишнее движение
  /// уходит в OverscrollNotification, и его подхватывает шторка.
  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (position.axis == Axis.vertical) {
      if (value < position.pixels && position.pixels <= position.minScrollExtent) {
        return value - position.pixels;
      }
      if (value < position.minScrollExtent && position.minScrollExtent < position.pixels) {
        return value - position.minScrollExtent;
      }
    }
    return super.applyBoundaryConditions(position, value);
  }

  /// После того как шторку отпустили, список не должен «улететь»
  /// по инерции от того же движения пальца.
  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if (pull.active) return null;
    return super.createBallisticSimulation(position, velocity);
  }
}

/// Открыть экран-шторку. На телефоне он выезжает снизу поверх текущего
/// (предыдущий экран виден, пока тянешь) и закрывается смахиванием вниз;
/// на компьютере — обычный переход, закрывается кнопкой.
Future<T?> pushSwipeSheet<T>(BuildContext context, WidgetBuilder builder,
    {bool rootNavigator = true}) {
  final nav = Navigator.of(context, rootNavigator: rootNavigator);
  if (!isTouchPlatform) return nav.push(MaterialPageRoute<T>(builder: builder));
  return nav.push(PageRouteBuilder<T>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, _, __) => SwipeDownToClose(child: builder(ctx)),
    transitionsBuilder: (_, anim, __, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero)
          .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ));
}
