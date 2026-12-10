import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reading_assistant/app.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_screen.dart';
import 'package:reading_assistant/features/image_import/presentation/widgets/image_preview.dart';
import 'package:reading_assistant/features/listening/presentation/reading_preferences.dart';
import 'package:reading_assistant/theme/app_theme.dart';

import 'test_doubles.dart';
import '../listening/fake_preferences_store.dart';
import '../listening/fake_speech_service.dart';

const _selectLabel = 'Galeriden görsel seç';
const _changeLabel = 'Görseli değiştir';
const _removeLabel = 'Görseli kaldır';
const _previewError = 'Görsel görüntülenemedi. Lütfen başka bir görsel seçin.';

Future<void> _pumpApp(
  WidgetTester tester,
  FakeImagePickerService picker, {
  List<ControlledImageProvider>? providers,
}) async {
  await tester.pumpWidget(
    ReadingAssistantApp(
      store: FakePreferencesStore(),
      pickerService: picker,
      previewImageBuilder: (file) {
        final provider = ControlledImageProvider();
        providers?.add(provider);
        return provider;
      },
    ),
  );
  await tester.pump();
}

void main() {
  for (final (create, expectedIcon, descriptionText) in [
    (
      true,
      Icons.note_add_outlined,
      'Yeni bir kayıt oluşturmak için bir sayfa tara veya metin ekle.',
    ),
    (
      false,
      Icons.library_add_outlined,
      'Bu kayda eklemek istediğin sayfayı tara veya metnini ekle.',
    ),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '${create ? 'new record' : 'add page'} empty state in $brightness',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = tester.ensureSemantics();
          final preferences = ReadingPreferences(store: FakePreferencesStore());
          await tester.pumpWidget(
            ReadingPreferencesScope(
              preferences: preferences,
              child: MaterialApp(
                theme: appTheme(AppPalette.turquoise, brightness),
                home: ImageImportScreen(
                  pickerService: FakeImagePickerService(),
                  speechService: FakeSpeechService(),
                  createFromLibrary: create,
                  onSavePage: create ? null : (_) async {},
                  pageDocumentTitle: create ? null : 'Kitap',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final icon = find.byIcon(expectedIcon);
          final description = find.text(descriptionText);
          expect(icon, findsOneWidget);
          expect(description, findsOneWidget);
          expect(tester.widget<Text>(description).textAlign, TextAlign.center);
          expect(
            tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
            isFalse,
          );
          expect(tester.getSemantics(description).label, descriptionText);
          expect(
            find.ancestor(of: icon, matching: find.byType(ExcludeSemantics)),
            findsOneWidget,
          );
          final circle = find.ancestor(
            of: icon,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).shape ==
                      BoxShape.circle,
            ),
          );
          final colors = Theme.of(tester.element(icon)).colorScheme;
          expect(tester.getSize(circle), const Size(48, 48));
          expect(
            (tester.widget<Container>(circle).decoration! as BoxDecoration)
                .color,
            colors.primaryContainer,
          );
          expect(tester.widget<Icon>(icon).color, colors.onPrimaryContainer);
          expect(
            tester.getTopLeft(description).dy - tester.getBottomLeft(circle).dy,
            4,
          );
          for (final label in [
            'Galeriden görsel seç',
            'Fotoğraf çek',
            'Belge tara',
            'Metin yaz veya yapıştır',
          ]) {
            final button = find.text(label);
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            expect(button.hitTestable(), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          semantics.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          preferences.dispose();
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('home welcome fits large text in $brightness', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final semantics = tester.ensureSemantics();

      await _pumpApp(tester, FakeImagePickerService());
      await tester.pumpAndSettle();
      final description = find.text(
        'Bir sayfayı tara veya metin ekle, sonra sesli dinle.',
      );
      final icon = find.byIcon(Icons.description_outlined);
      expect(description, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
        isFalse,
      );
      expect(tester.getSemantics(description).label, contains('sesli dinle'));
      expect(
        find.ancestor(of: icon, matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
      );
      final colors = Theme.of(tester.element(icon)).colorScheme;
      expect(tester.widget<Icon>(icon).color, colors.onPrimaryContainer);
      final circle = tester.widget<Container>(
        find.ancestor(
          of: icon,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
          ),
        ),
      );
      expect(
        (circle.decoration! as BoxDecoration).color,
        colors.primaryContainer,
      );

      final buttons = [
        'Galeriden görsel seç',
        'Fotoğraf çek',
        'Belge tara',
        'Metin yaz veya yapıştır',
      ];
      var previousY = tester.getTopLeft(description).dy;
      for (final label in buttons) {
        final button = find.text(label);
        final y = tester.getTopLeft(button).dy;
        expect(y, greaterThan(previousY));
        previousY = y;
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
        previousY = tester.getTopLeft(button).dy;
      }
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('shows empty state with select button', (tester) async {
    await _pumpApp(tester, FakeImagePickerService());

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'Okuma Asistanı',
    );
    expect(find.text('Okuma Asistanı'), findsOneWidget);
    expect(find.text(_selectLabel), findsOneWidget);
    expect(find.byType(ImagePreview), findsNothing);
    expect(find.text(_removeLabel), findsNothing);
  });

  testWidgets('shows preview and change/remove buttons after picking', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => XFile('/tmp/a.png')),
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();

    expect(find.byType(ImagePreview), findsOneWidget);
    expect(find.text(_changeLabel), findsOneWidget);
    expect(find.text(_removeLabel), findsOneWidget);
    expect(find.text(_selectLabel), findsNothing);
  });

  testWidgets('keeps current image when picking is cancelled', (tester) async {
    var calls = 0;
    await _pumpApp(
      tester,
      FakeImagePickerService(
        onPick: () async => calls++ == 0 ? XFile('/tmp/a.png') : null,
      ),
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();
    await tester.tap(find.text(_changeLabel));
    await tester.pump();

    expect(calls, 2);
    expect(find.byType(ImagePreview), findsOneWidget);
    expect(find.text(_removeLabel), findsOneWidget);
  });

  testWidgets('removes the image', (tester) async {
    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => XFile('/tmp/a.png')),
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();
    await tester.tap(find.text(_removeLabel));
    await tester.pump();

    expect(find.byType(ImagePreview), findsNothing);
    expect(find.text(_selectLabel), findsOneWidget);
  });

  testWidgets('shows Turkish error when picking fails', (tester) async {
    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => throw Exception('boom')),
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();

    expect(
      find.text('Görsel seçilemedi. Lütfen tekrar deneyin.'),
      findsOneWidget,
    );
    expect(find.text(_selectLabel), findsOneWidget);
  });

  testWidgets('blocks a second pick while one is in progress', (tester) async {
    final completer = Completer<XFile?>();
    var calls = 0;
    await _pumpApp(
      tester,
      FakeImagePickerService(
        onPick: () {
          calls++;
          return completer.future;
        },
      ),
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text(_selectLabel), findsNothing);
    expect(calls, 1);

    completer.complete(null);
    await tester.pump();

    expect(find.text(_selectLabel), findsOneWidget);
  });

  testWidgets('recovers a lost image on startup', (tester) async {
    await _pumpApp(
      tester,
      FakeImagePickerService(
        canRecoverLostImage: true,
        onRetrieveLost: () async => XFile('/tmp/lost.png'),
      ),
    );
    await tester.pump();

    expect(find.byType(ImagePreview), findsOneWidget);
    expect(find.text(_removeLabel), findsOneWidget);
  });

  testWidgets('stays scrollable with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 3.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => XFile('/tmp/a.png')),
    );
    await tester.tap(find.text(_selectLabel));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });

  testWidgets('late error of a replaced preview does not affect the new one', (
    tester,
  ) async {
    final providers = <ControlledImageProvider>[];
    var calls = 0;
    await _pumpApp(
      tester,
      FakeImagePickerService(
        onPick: () async => XFile('/tmp/${calls++ == 0 ? 'a' : 'b'}.png'),
      ),
      providers: providers,
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();
    await tester.tap(find.text(_changeLabel));
    await tester.pump();
    expect(providers, hasLength(2));

    providers.first.fail();
    await tester.pump();
    await tester.pump();

    expect(find.byType(ImagePreview), findsOneWidget);
    expect(find.text(_previewError), findsNothing);
  });

  testWidgets('late error of the same file picked earlier does not affect '
      'the new selection', (tester) async {
    final providers = <ControlledImageProvider>[];
    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => XFile('/tmp/same.png')),
      providers: providers,
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();
    await tester.tap(find.text(_changeLabel));
    await tester.pump();
    expect(providers, hasLength(2));

    providers.first.fail();
    await tester.pump();
    await tester.pump();

    expect(find.byType(ImagePreview), findsOneWidget);
    expect(find.text(_previewError), findsNothing);
  });

  testWidgets('removes the image and explains when the active preview fails', (
    tester,
  ) async {
    final providers = <ControlledImageProvider>[];
    await _pumpApp(
      tester,
      FakeImagePickerService(onPick: () async => XFile('/tmp/a.png')),
      providers: providers,
    );

    await tester.tap(find.text(_selectLabel));
    await tester.pump();
    providers.single.fail();
    await tester.pump();
    await tester.pump();

    expect(find.byType(ImagePreview), findsNothing);
    expect(find.text(_previewError), findsOneWidget);
    expect(find.text(_selectLabel), findsOneWidget);
  });
}
