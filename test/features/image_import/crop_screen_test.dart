import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reading_assistant/features/image_import/presentation/crop_screen.dart';
import 'package:reading_assistant/features/image_import/services/crop_geometry.dart';

void main() {
  final image = MemoryImage(img.encodePng(img.Image(width: 80, height: 40)));

  Future<void> loadImage(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(
      () => precacheImage(
        ResizeImage(
          image,
          width: 1200,
          height: 1200,
          policy: ResizeImagePolicy.fit,
        ),
        tester.element(find.byType(MaterialApp)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, ValueChanged<CropQuad?> result) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result(
                  await Navigator.push<CropQuad>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CropScreen(image: image, quarterTurns: 0),
                    ),
                  ),
                );
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Aç'));
    await loadImage(tester);
  }

  testWidgets('four independent corners, fixed image, magnifier and cancel', (
    tester,
  ) async {
    CropQuad? result;
    await open(tester, (value) => result = value);
    final handles = List.generate(
      4,
      (i) => find.byKey(ValueKey('crop-handle-$i')),
    );
    for (final handle in handles) {
      expect(tester.getSize(handle), const Size(48, 48));
    }
    expect(tester.getRect(handles[0]).left, greaterThanOrEqualTo(32));
    expect(tester.getRect(handles[1]).right, lessThanOrEqualTo(768));
    expect(find.byKey(const ValueKey('crop-handle--1-0')), findsNothing);
    expect(find.byType(InteractiveViewer), findsNothing);
    final before = handles.map(tester.getCenter).toList();
    final center = (before[0] + before[2]) / 2;
    await tester.dragFrom(center, const Offset(80, 60));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      expect(tester.getCenter(handles[i]), before[i]);
    }
    final gesture = await tester.startGesture(before[0]);
    await gesture.moveBy(const Offset(20, 20));
    await gesture.moveBy(const Offset(40, 20));
    await tester.pump();
    final lens = find.byKey(const ValueKey('crop-magnifier'));
    expect(lens, findsOneWidget);
    final lensRect = tester.getRect(lens);
    final activeRect = tester.getRect(handles[0]);
    expect(lensRect.overlaps(activeRect), isFalse);
    expect(lensRect.overlaps(tester.getRect(find.text('Uygula'))), isFalse);
    final mainImage = find.byWidgetPredicate(
      (widget) =>
          widget is Image && widget.semanticLabel == 'Kırpılacak görsel',
    );
    final zoomImage = find.descendant(of: lens, matching: find.byType(Image));
    expect(
      tester.widget<Image>(zoomImage).image,
      tester.widget<Image>(mainImage).image,
    );
    final mainRect = tester.getRect(mainImage);
    final zoomRect = tester.getRect(zoomImage);
    final selected = activeRect.center;
    final relative = Offset(
      (selected.dx - mainRect.left) / mainRect.width,
      (selected.dy - mainRect.top) / mainRect.height,
    );
    expect(
      zoomRect.left + relative.dx * zoomRect.width,
      closeTo(lensRect.center.dx, .01),
    );
    expect(
      zoomRect.top + relative.dy * zoomRect.height,
      closeTo(lensRect.center.dy, .01),
    );
    for (var i = 1; i < 4; i++) {
      expect(tester.getCenter(handles[i]), before[i]);
    }
    await gesture.up();
    await tester.pump();
    expect(find.byKey(const ValueKey('crop-magnifier')), findsNothing);
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(result!.topLeft.dx, greaterThan(0));
    expect(result!.topLeft.dy, greaterThan(0));
    expect(result!.topRight, const Offset(1, 0));
    expect(result!.bottomLeft, const Offset(0, 1));
    expect(result!.bottomRight, const Offset(1, 1));
    await tester.tap(find.text('Aç'));
    await loadImage(tester);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    await tester.tap(find.text('Aç'));
    await loadImage(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('each corner moves independently and survives layout change', (
    tester,
  ) async {
    CropQuad? result;
    await open(tester, (value) => result = value);
    final handles = List.generate(
      4,
      (i) => find.byKey(ValueKey('crop-handle-$i')),
    );
    final changes = [
      const Offset(45, 35),
      const Offset(-45, 35),
      const Offset(-45, -35),
      const Offset(45, -35),
    ];
    for (var i = 0; i < 4; i++) {
      final before = handles.map(tester.getCenter).toList();
      final gesture = await tester.startGesture(before[i]);
      await gesture.moveBy(changes[i] / 2);
      await gesture.moveBy(changes[i] / 2);
      await gesture.up();
      await tester.pump();
      expect(tester.getCenter(handles[i]), isNot(before[i]));
      for (var j = 0; j < 4; j++) {
        if (j != i) expect(tester.getCenter(handles[j]), before[j]);
      }
    }
    List<Offset> normalizedPositions() {
      final imageFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Image && widget.semanticLabel == 'Kırpılacak görsel',
      );
      final imageRect = tester.getRect(imageFinder);
      return handles.map((handle) {
        final position = tester.getCenter(handle) - imageRect.topLeft;
        return Offset(
          position.dx / imageRect.width,
          position.dy / imageRect.height,
        );
      }).toList();
    }

    final beforeRotation = normalizedPositions();
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();
    final afterRotation = normalizedPositions();
    for (var i = 0; i < 4; i++) {
      expect(afterRotation[i].dx, closeTo(beforeRotation[i].dx, .0001));
      expect(afterRotation[i].dy, closeTo(beforeRotation[i].dy, .0001));
    }
    await tester.ensureVisible(find.text('Uygula'));
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(result!.isValid, isTrue);
    expect(result!.topLeft.dx, greaterThan(0));
    expect(result!.topRight.dx, lessThan(1));
    expect(result!.bottomRight.dy, lessThan(1));
    expect(result!.bottomLeft.dy, lessThan(1));
  });

  testWidgets('corners expose directional Turkish accessibility actions', (
    tester,
  ) async {
    await open(tester, (_) {});
    final semantics = tester.widget<Semantics>(
      find.ancestor(
        of: find.byKey(const ValueKey('crop-handle-0')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Sol üst kırpma köşesi',
        ),
      ),
    );
    final actions = semantics.properties.customSemanticsActions!;
    expect(
      actions.keys.map((action) => action.label),
      containsAll(['Sola taşı', 'Sağa taşı', 'Yukarı taşı', 'Aşağı taşı']),
    );
    final before = tester.getCenter(
      find.byKey(const ValueKey('crop-handle-0')),
    );
    actions.entries
        .firstWhere((entry) => entry.key.label == 'Sağa taşı')
        .value();
    await tester.pump();
    final after = tester.getCenter(find.byKey(const ValueKey('crop-handle-0')));
    expect(after.dx, greaterThan(before.dx));
    expect(after.dy, before.dy);
  });

  testWidgets('invalid movements keep last valid point and cancel hides lens', (
    tester,
  ) async {
    CropQuad? result;
    await open(tester, (value) => result = value);
    final handle = find.byKey(const ValueKey('crop-handle-0'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(30, 20));
    await gesture.moveBy(const Offset(30, 20));
    await tester.pump();
    final valid = tester.getCenter(handle);
    await gesture.moveBy(const Offset(2000, 2000));
    await tester.pump();
    expect(tester.getCenter(handle), valid);
    await gesture.cancel();
    await tester.pump();
    expect(find.byKey(const ValueKey('crop-magnifier')), findsNothing);
    await tester.tap(find.text('Uygula'));
    await tester.pumpAndSettle();
    expect(result!.isValid, isTrue);
  });

  testWidgets('crop actions remain available with large text in landscape', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: CropScreen(image: image, quarterTurns: 1),
        ),
      ),
    );
    await loadImage(tester);
    await tester.ensureVisible(find.text('Uygula'));
    expect(tester.takeException(), isNull);
    expect(find.text('Vazgeç'), findsOneWidget);
  });

  testWidgets('dragging the image does not scroll a short crop screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: CropScreen(image: image, quarterTurns: 0),
        ),
      ),
    );
    await loadImage(tester);
    final imageFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Image && widget.semanticLabel == 'Kırpılacak görsel',
    );
    final before = tester.getRect(imageFinder);
    await tester.dragFrom(before.center, const Offset(0, -70));
    await tester.pumpAndSettle();
    expect(tester.getRect(imageFinder), before);
    final handle = find.byKey(const ValueKey('crop-handle-0'));
    final cornerBefore = tester.getCenter(handle);
    final drag = await tester.startGesture(cornerBefore);
    await drag.moveBy(const Offset(15, 20));
    await drag.moveBy(const Offset(15, 20));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(imageFinder), before);
    expect(tester.getCenter(handle).dy, greaterThan(cornerBefore.dy));
    await tester.ensureVisible(find.text('Uygula'));
    expect(tester.takeException(), isNull);
  });
}
