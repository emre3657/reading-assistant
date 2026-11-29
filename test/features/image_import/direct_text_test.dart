import '../listening/reader_controls_test_utils.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_screen.dart';
import 'package:reading_assistant/features/image_import/services/image_picker_service.dart';
import 'package:reading_assistant/features/library/presentation/save_document_dialog.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';

import '../listening/fake_speech_service.dart';
import '../listening/fake_preferences_store.dart';

class _Picker extends ImagePickerService {
  XFile? result;
  @override
  bool get canRecoverLostImage => false;
  @override
  Future<XFile?> pickFromGallery({bool recoverToHome = true}) async => result;
  @override
  Future<List<XFile>> pickMultipleFromGallery({
    required bool recoverToHome,
    int? limit,
  }) async => [?result];
}

class _Store extends FakePreferencesStore {
  @override
  Future<List<DocumentCategory>> categories() async => DocumentCategory.values;
}

final _field = find.byKey(const ValueKey('import-text'));

Future<void> _show(
  WidgetTester tester,
  _Picker picker,
  FakeSpeechService speech, {
  bool returnText = false,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: ImageImportScreen(
        pickerService: picker,
        speechService: speech,
        returnText: returnText,
        store: _Store(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _create(WidgetTester tester, String text) async {
  await tester.tap(find.text('Metin yaz veya yapıştır'));
  await tester.pumpAndSettle();
  await tester.enterText(_field, text);
  FocusManager.instance.primaryFocus?.unfocus();
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens empty editor without OCR options', (tester) async {
    await _show(tester, _Picker(), FakeSpeechService());
    await _create(tester, '');
    expect(_field, findsOneWidget);
    expect(find.text('Satırları birleştir'), findsNothing);
    expect(find.text('Metni çıkar'), findsNothing);
    expect(find.byKey(const ValueKey('listening-panel')), findsNothing);
  });

  testWidgets('manual clear and close ask before discarding text', (
    tester,
  ) async {
    await _show(tester, _Picker(), FakeSpeechService());
    await _create(tester, 'Korunan taslak.');
    await tester.tap(find.text('Temizle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_field).controller!.text,
      'Korunan taslak.',
    );
    expect(_field, findsOneWidget);

    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_field).controller!.text,
      'Korunan taslak.',
    );
    await tester.tap(_field);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Temizle'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Temizle'));
    await tester.pumpAndSettle();
    expect(_field, findsOneWidget);
    expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    expect(find.text('Temizle'), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(_field, findsNothing);
    expect(find.text('Metin yaz veya yapıştır'), findsOneWidget);

    await _create(tester, 'Tekrar yazıldı.');
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Temizle ve kapat'));
    await tester.pumpAndSettle();
    expect(_field, findsNothing);
    expect(find.text('Metin yaz veya yapıştır'), findsOneWidget);
  });

  testWidgets('manual text actions request confirmation during listening', (
    tester,
  ) async {
    final speech = FakeSpeechService();
    await _show(tester, _Picker(), speech);
    await _create(tester, 'Bir cümle.');
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    for (final label in ['Temizle', 'Kapat']) {
      await tester.tap(find.widgetWithText(TextButton, label));
      await tester.pumpAndSettle();
      expect(find.text('Durdur ve devam et'), findsOneWidget);
      expect(speech.isSpeaking, isTrue);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(speech.stopCalls, 0);
    }
    expect(tester.widget<TextField>(_field).controller!.text, 'Bir cümle.');
  });

  testWidgets('manual actions fit a narrow screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageImportScreen(
          pickerService: _Picker(),
          speechService: FakeSpeechService(),
          store: _Store(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Metin yaz veya yapıştır'));
    await tester.tap(find.text('Metin yaz veya yapıştır'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'Taslak.');
    await tester.pumpAndSettle();
    for (final label in ['Temizle', 'Kapat']) {
      final action = find.text(label);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Temizle'));
    await tester.pumpAndSettle();
    expect(find.text('Temizle').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Temizle'));
    await tester.pumpAndSettle();
    expect(find.text('Metin temizlensin mi?'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Temizle');
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new page settings omit automatic page reading', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageImportScreen(
          pickerService: _Picker(),
          speechService: FakeSpeechService(),
          onSavePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Görünüm ve sesli okuma'));
    await tester.pumpAndSettle();
    expect(find.text('Okuma hızı'), findsOneWidget);
    expect(find.text('Sonraki sayfayı otomatik oku'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typed text can be spoken and opens existing save dialog', (
    tester,
  ) async {
    final speech = FakeSpeechService();
    await _show(tester, _Picker(), speech);
    await _create(tester, 'Yazılan metin.');
    await tester.tap(find.byTooltip('Metni kaydet'));
    await tester.pumpAndSettle();
    expect(find.byType(SaveDocumentDialog), findsOneWidget);
    // Close the dialog without persisting to the native database.
    final dialogContext = tester.element(find.byType(SaveDocumentDialog));
    Navigator.of(dialogContext).pop(false);
    await tester.pumpAndSettle();
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    expect(speech.spoken.join(), contains('Yazılan metin.'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('blank text disables save and hides playback', (tester) async {
    await _show(tester, _Picker(), FakeSpeechService());
    await _create(tester, '   ');
    final save = find.byWidgetPredicate(
      (w) => w is IconButton && w.tooltip == 'Metni kaydet',
    );
    expect(tester.widget<IconButton>(save).onPressed, isNull);
    expect(find.byKey(const ValueKey('listening-panel')), findsNothing);
  });

  testWidgets('cancelled picker preserves manual draft', (tester) async {
    await _show(tester, _Picker(), FakeSpeechService());
    await _create(tester, 'Korunan taslak.');
    await tester.ensureVisible(find.text('Galeriden görsel seç'));
    await tester.tap(find.text('Galeriden görsel seç'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_field).controller!.text,
      'Korunan taslak.',
    );
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('declining image replacement preserves manual draft', (
    tester,
  ) async {
    final picker = _Picker()..result = XFile('unused-image.jpg');
    await _show(tester, picker, FakeSpeechService());
    await _create(tester, 'Korunan taslak.');
    await tester.ensureVisible(find.text('Galeriden görsel seç'));
    await tester.tap(find.text('Galeriden görsel seç'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Düzenlediğin metin silinsin mi?'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_field).controller!.text,
      'Korunan taslak.',
    );
  });

  testWidgets('page OCR import remains an OCR-only flow', (tester) async {
    await _show(tester, _Picker(), FakeSpeechService(), returnText: true);
    expect(find.text('Metin yaz veya yapıştır'), findsNothing);
    expect(find.text('Metni kullan'), findsOneWidget);
  });
}
