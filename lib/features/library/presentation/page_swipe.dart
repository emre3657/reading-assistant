import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class PageSwipe extends StatefulWidget {
  const PageSwipe({
    super.key,
    required this.child,
    required this.onSwipe,
    this.pageIdentity,
    this.canStart,
    this.canComplete,
  });

  final Widget child;
  final ValueChanged<int> onSwipe;
  final Object? pageIdentity;
  final bool Function(Offset position)? canStart;
  final bool Function()? canComplete;

  @override
  State<PageSwipe> createState() => _PageSwipeState();
}

class _PageSwipeState extends State<PageSwipe> {
  final _pointers = <int>{};
  int? _pointer;
  Offset? _origin;
  Duration? _startTime;
  bool _moved = false;
  bool _cancelled = false;
  double _maxVertical = 0;

  @override
  void didUpdateWidget(PageSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageIdentity != widget.pageIdentity) _cancelled = true;
  }

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _pointers.add(event.pointer);
    if (_pointers.length != 1) {
      _cancelled = true;
      return;
    }
    _pointer = event.pointer;
    _origin = event.position;
    _startTime = event.timeStamp;
    _moved = false;
    _maxVertical = 0;
    _cancelled = !(widget.canStart?.call(event.position) ?? true);
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer || _cancelled) return;
    final delta = event.position - _origin!;
    if (!_moved && delta.distance > kTouchSlop) {
      _moved = true;
      if (event.timeStamp - _startTime! >= kLongPressTimeout) {
        _cancelled = true;
        return;
      }
    }
    if (delta.dy.abs() > _maxVertical) _maxVertical = delta.dy.abs();
  }

  void _up(PointerUpEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    if (event.pointer == _pointer && !_cancelled && _moved) {
      final delta = event.position - _origin!;
      if (delta.dx.abs() >= 64 &&
          delta.dx.abs() > _maxVertical * 1.5 &&
          (widget.canComplete?.call() ?? true)) {
        widget.onSwipe(delta.dx < 0 ? 1 : -1);
      }
    }
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) _pointer = null;
  }

  void _cancel(PointerCancelEvent event) {
    if (!_pointers.contains(event.pointer)) return;
    _pointers.remove(event.pointer);
    _cancelled = true;
    if (_pointers.isEmpty) _pointer = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _cancel,
    child: widget.child,
  );
}
