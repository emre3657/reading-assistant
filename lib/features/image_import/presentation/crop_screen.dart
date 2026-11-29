import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../services/crop_geometry.dart';

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.image,
    required this.quarterTurns,
  });

  final ImageProvider image;
  final int quarterTurns;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late final ImageProvider _preview = ResizeImage(
    widget.image,
    width: 1200,
    height: 1200,
    policy: ResizeImagePolicy.fit,
  );
  final _editorKey = GlobalKey();
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _imageSize;
  CropQuad _quad = const CropQuad.full();
  bool _error = false;
  int? _active;
  int? _dragPointer;
  Offset? _pointer;

  static const _left = CustomSemanticsAction(label: 'Sola taşı');
  static const _right = CustomSemanticsAction(label: 'Sağa taşı');
  static const _up = CustomSemanticsAction(label: 'Yukarı taşı');
  static const _down = CustomSemanticsAction(label: 'Aşağı taşı');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream != null) return;
    _listener = ImageStreamListener(
      (info, _) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (!mounted) return;
        setState(() {
          _imageSize = widget.quarterTurns.isOdd
              ? Size(size.height, size.width)
              : size;
          _error = false;
        });
      },
      onError: (error, stack) {
        debugPrint('Kırpma önizlemesi yüklenemedi: $error\n$stack');
        if (mounted) setState(() => _error = true);
      },
    );
    _stream = _preview.resolve(createLocalImageConfiguration(context));
    _stream!.addListener(_listener!);
  }

  Widget _actions({bool vertical = false}) {
    final buttons = [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: _imageSize == null || _error
            ? null
            : () => Navigator.of(context).pop(_quad),
        child: const Text('Uygula'),
      ),
    ];
    if (vertical) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [buttons[1], const SizedBox(height: 8), buttons[0]],
      );
    }
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: buttons,
    );
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    super.dispose();
  }

  void _move(int index, Offset delta, Size size) {
    final previous = _quad.points[index];
    final point = Offset(
      (previous.dx + delta.dx / size.width).clamp(0, 1),
      (previous.dy + delta.dy / size.height).clamp(0, 1),
    );
    final next = _quad.withPoint(index, point);
    if (next.isValid) setState(() => _quad = next);
  }

  void _moveSelection(Offset delta, Size size) {
    final points = _quad.points;
    final minX = points.map((point) => point.dx).reduce(math.min);
    final maxX = points.map((point) => point.dx).reduce(math.max);
    final minY = points.map((point) => point.dy).reduce(math.min);
    final maxY = points.map((point) => point.dy).reduce(math.max);
    final movement = Offset(
      (delta.dx / size.width).clamp(-minX, 1 - maxX),
      (delta.dy / size.height).clamp(-minY, 1 - maxY),
    );
    if (movement == Offset.zero) return;
    setState(() {
      _quad = CropQuad(
        _quad.topLeft + movement,
        _quad.topRight + movement,
        _quad.bottomRight + movement,
        _quad.bottomLeft + movement,
      );
    });
  }

  void _setPointer(Offset global) {
    final box = _editorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) _pointer = box.globalToLocal(global);
  }

  Widget _handle(int index, Size size, Offset origin) {
    final point = _quad.points[index];
    final labels = ['Sol üst', 'Sağ üst', 'Sağ alt', 'Sol alt'];
    void move(Offset delta) => _move(index, delta, size);
    return Positioned(
      left: origin.dx + point.dx * size.width - 24,
      top: origin.dy + point.dy * size.height - 24,
      child: Semantics(
        label: '${labels[index]} kırpma köşesi',
        customSemanticsActions: {
          _left: () => move(const Offset(-4, 0)),
          _right: () => move(const Offset(4, 0)),
          _up: () => move(const Offset(0, -4)),
          _down: () => move(const Offset(0, 4)),
        },
        child: Listener(
          key: ValueKey('crop-handle-$index'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            _dragPointer ??= event.pointer;
          },
          // Raw deltas retain both axes while the drag recognizers block scrolling.
          onPointerMove: (event) {
            if (_dragPointer != event.pointer) return;
            _active = index;
            _setPointer(event.position);
            _move(index, event.delta, size);
            setState(() {});
          },
          onPointerUp: (event) {
            if (_dragPointer != event.pointer) return;
            setState(() {
              _dragPointer = null;
              _active = null;
              _pointer = null;
            });
          },
          onPointerCancel: (event) {
            if (_dragPointer != event.pointer) return;
            setState(() {
              _dragPointer = null;
              _active = null;
              _pointer = null;
            });
          },
          child: GestureDetector(
            onVerticalDragUpdate: (_) {},
            onHorizontalDragUpdate: (_) {},
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.onPrimary,
                      width: 2,
                    ),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _magnifier(Size editor, Size image, Offset origin) {
    final point = _quad.points[_active!];
    final activePoint =
        origin + Offset(point.dx * image.width, point.dy * image.height);
    final finger = _pointer ?? activePoint;
    final side = math.min(112.0, math.min(editor.width, editor.height) / 3);
    final positions = [
      Offset.zero,
      Offset(editor.width - side, 0),
      Offset.zero.translate(0, editor.height - side),
      Offset(editor.width - side, editor.height - side),
    ];
    bool overlaps(Offset p) {
      final rect = (p & Size.square(side)).inflate(24);
      return rect.contains(activePoint) || rect.contains(finger);
    }

    positions.sort((a, b) {
      final aOverlaps = overlaps(a);
      final bOverlaps = overlaps(b);
      if (aOverlaps != bOverlaps) return aOverlaps ? 1 : -1;
      double distance(Offset p) {
        final center = p + Offset(side / 2, side / 2);
        return math.min(
          (center - activePoint).distance,
          (center - finger).distance,
        );
      }

      return distance(b).compareTo(distance(a));
    });
    final position = positions.first;
    const zoom = 2.5;
    final innerSide = side - 4;
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: IgnorePointer(
        child: Container(
          key: const ValueKey('crop-magnifier'),
          width: side,
          height: side,
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.primary,
              width: 2,
            ),
            color: Theme.of(context).colorScheme.surface,
          ),
          child: ClipRect(
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: innerSide / 2 - point.dx * image.width * zoom,
                  top: innerSide / 2 - point.dy * image.height * zoom,
                  width: image.width * zoom,
                  height: image.height * zoom,
                  child: RotatedBox(
                    quarterTurns: widget.quarterTurns,
                    child: Image(image: _preview, fit: BoxFit.fill),
                  ),
                ),
                Center(
                  child: Icon(
                    Icons.add,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editor(double height) {
    if (_error) {
      return const Center(
        child: Text('Görsel yüklenemedi. Geri dönüp tekrar deneyebilirsin.'),
      );
    }
    final imageSize = _imageSize;
    if (imageSize == null) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: 'Görsel yükleniyor'),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final editor = Size(constraints.maxWidth, height);
        final maxWidth = math.max(1.0, editor.width - 112);
        final maxHeight = math.max(1.0, editor.height - 48);
        final scale = math.min(
          maxWidth / imageSize.width,
          maxHeight / imageSize.height,
        );
        final size = Size(imageSize.width * scale, imageSize.height * scale);
        final origin = Offset(
          (editor.width - size.width) / 2,
          (editor.height - size.height) / 2,
        );
        return SizedBox(
          key: _editorKey,
          width: editor.width,
          height: editor.height,
          child: Stack(
            children: [
              Positioned(
                left: origin.dx,
                top: origin.dy,
                width: size.width,
                height: size.height,
                child: Listener(
                  onPointerDown: (event) {
                    if (_dragPointer == null &&
                        _selectionPath(
                          _quad,
                          size,
                        ).contains(event.localPosition)) {
                      _dragPointer = event.pointer;
                    }
                  },
                  onPointerMove: (event) {
                    if (_dragPointer == event.pointer) {
                      _moveSelection(event.delta, size);
                    }
                  },
                  onPointerUp: (event) {
                    if (_dragPointer == event.pointer) _dragPointer = null;
                  },
                  onPointerCancel: (event) {
                    if (_dragPointer == event.pointer) _dragPointer = null;
                  },
                  child: GestureDetector(
                    // Keep the image fixed when the surrounding page can scroll.
                    onVerticalDragUpdate: (_) {},
                    onHorizontalDragUpdate: (_) {},
                    child: RotatedBox(
                      quarterTurns: widget.quarterTurns,
                      child: Image(
                        image: _preview,
                        fit: BoxFit.fill,
                        semanticLabel: 'Kırpılacak görsel',
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: origin.dx,
                top: origin.dy,
                width: size.width,
                height: size.height,
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _CropOverlay(
                      _quad,
                      Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
              for (var index = 0; index < 4; index++)
                _handle(index, size, origin),
              if (_active != null) _magnifier(editor, size, origin),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Görseli kırp')),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 550 &&
              constraints.maxWidth > constraints.maxHeight * 1.5 &&
              constraints.maxHeight > 180 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.5) {
            return Row(
              children: [
                Expanded(child: _editor(constraints.maxHeight)),
                SizedBox(width: 160, child: _actions(vertical: true)),
              ],
            );
          }
          final height = math.max(180.0, constraints.maxHeight - 130);
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: height, child: _editor(height)),
                Padding(padding: const EdgeInsets.all(16), child: _actions()),
              ],
            ),
          );
        },
      ),
    ),
  );
}

Path _selectionPath(CropQuad quad, Size size) {
  final points = quad.points
      .map((point) => Offset(point.dx * size.width, point.dy * size.height))
      .toList();
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (final point in points.skip(1)) {
    path.lineTo(point.dx, point.dy);
  }
  return path..close();
}

class _CropOverlay extends CustomPainter {
  _CropOverlay(this.quad, this.color);
  final CropQuad quad;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final selected = _selectionPath(quad, size);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(selected, Offset.zero);
    canvas.drawPath(path, Paint()..color = const Color(0x99000000));
    canvas.drawPath(
      selected,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropOverlay oldDelegate) =>
      quad != oldDelegate.quad || color != oldDelegate.color;
}
