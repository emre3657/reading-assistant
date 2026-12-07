import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_controller.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_screen.dart';
import 'package:reading_assistant/features/image_import/presentation/multi_page_screen.dart';
import 'package:reading_assistant/features/image_import/services/document_scanner_service.dart';
import 'package:reading_assistant/features/listening/presentation/reading_preferences.dart';

import '../listening/fake_preferences_store.dart';
import '../listening/fake_speech_service.dart';
import '../listening/reader_controls_test_utils.dart';
import 'test_doubles.dart';

final _image = MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  ),
);

class _Image implements ScannedImage {
  _Image(this.path);
  @override
  final String path;
  int references = 1;
  @override
  _Image retain() {
    references++;
    return this;
  }

  @override
  Future<void> release() async => references--;
}

class _Scanner extends DocumentScannerService {
  ScannedImages? result;
  Completer<ScannedImages?>? gate;
  Object? error;
  final limits = <int>[];
  @override
  Future<ScannedImages?> scan({required int limit}) async {
    limits.add(limit);
    if (error != null) throw error!;
    return gate == null ? result : gate!.future;
  }
}

Future<void> _show(WidgetTester tester, Widget screen) async {
  final preferences = ReadingPreferences(store: FakePreferencesStore());
  await preferences.load();
  await tester.pumpWidget(
    ReadingPreferencesScope(
      preferences: preferences,
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('multiple scans open existing draft list in order', (
    tester,
  ) async {
    final first = _Image('/tmp/first.jpg');
    final second = _Image('/tmp/second.jpg');
    final scanner = _Scanner()..result = ScannedImages([first, second], 0);
    await _show(
      tester,
      ImageImportScreen(
        pickerService: FakeImagePickerService(),
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
      ),
    );
    expect(find.text('Fotoğraf çek'), findsOneWidget);
    expect(find.text('Galeriden görsel seç'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('scan-document')));
    expect(scanner.limits, [20]);
    expect(find.text('Sayfa taslakları'), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-1')), findsOneWidget);
    expect(first.references, 2);
    expect(second.references, 2);
  });

  testWidgets('scans append to an existing document and release on save', (
    tester,
  ) async {
    final first = _Image('/tmp/first.jpg');
    final second = _Image('/tmp/second.jpg');
    final scanner = _Scanner()..result = ScannedImages([first, second], 0);
    List<String>? saved;
    await _show(
      tester,
      ImageImportScreen(
        pickerService: FakeImagePickerService(),
        textRecognitionService: FakeTextRecognitionService(
          (path) async => path,
        ),
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
        pageDocumentTitle: 'Kitap',
        onSavePage: (_) async {},
        onSavePages: (texts) async => saved = texts,
      ),
    );
    await _tap(tester, find.byKey(const ValueKey('scan-document')));
    await _tap(tester, find.text('Tüm sayfalardan metin çıkar'));
    await _tap(tester, find.byKey(const ValueKey('save-batch')));
    expect(saved, ['/tmp/first.jpg', '/tmp/second.jpg']);
    await tester.pumpAndSettle();
    expect(first.references, 0);
    expect(second.references, 0);
  });

  testWidgets('single scan is retained until its draft is closed', (
    tester,
  ) async {
    final image = _Image('/tmp/only.jpg');
    final scanner = _Scanner()..result = ScannedImages([image], 0);
    await _show(
      tester,
      ImageImportScreen(
        pickerService: FakeImagePickerService(),
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
      ),
    );
    await _tap(tester, find.byKey(const ValueKey('scan-document')));
    expect(find.text('Belge tarayarak değiştir'), findsOneWidget);
    expect(image.references, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(image.references, 0);
  });

  testWidgets(
    'single replacement rejects truncated result and preserves draft',
    (tester) async {
      final scanner = _Scanner()
        ..result = ScannedImages([_Image('/tmp/new')], 1);
      final controller = ImageImportController(
        pickerService: FakeImagePickerService(),
        textRecognitionService: FakeTextRecognitionService((_) async => ''),
        rotationService: FakeImageRotationService(),
        previewImageBuilder: (_) => _image,
        initialFile: XFile('/tmp/old'),
      );
      controller.textController.text = 'Değiştirilmiş metin';
      await _show(
        tester,
        ImageImportScreen(
          batchController: controller,
          scannerService: scanner,
          previewImageBuilder: (_) => _image,
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('scan-document')));
      expect(scanner.limits, [1]);
      expect(controller.selection!.file.path, '/tmp/old');
      expect(controller.textController.text, 'Değiştirilmiş metin');
      expect(find.textContaining('yalnız bir sayfa'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('cancel and pending scan leave the current draft unchanged', (
    tester,
  ) async {
    final scanner = _Scanner()..gate = Completer<ScannedImages?>();
    final controller = ImageImportController(
      pickerService: FakeImagePickerService(),
      textRecognitionService: FakeTextRecognitionService((_) async => ''),
      rotationService: FakeImageRotationService(),
      previewImageBuilder: (_) => _image,
      initialFile: XFile('/tmp/old'),
    );
    controller.textController.text = 'Taslak';
    await _show(
      tester,
      ImageImportScreen(
        batchController: controller,
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
      ),
    );
    final button = find.byKey(const ValueKey('scan-document'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(scanner.limits, [1]);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    scanner.gate!.complete(null);
    await tester.pumpAndSettle();
    expect(controller.selection!.file.path, '/tmp/old');
    expect(controller.textController.text, 'Taslak');
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'replacement preserves edited text on decline and releases scan',
    (tester) async {
      final image = _Image('/tmp/new');
      final scanner = _Scanner()..result = ScannedImages([image], 0);
      final controller = ImageImportController(
        pickerService: FakeImagePickerService(),
        textRecognitionService: FakeTextRecognitionService((_) async => ''),
        rotationService: FakeImageRotationService(),
        previewImageBuilder: (_) => _image,
        initialFile: XFile('/tmp/old'),
      );
      controller.textController.text = 'Taslak';
      await _show(
        tester,
        ImageImportScreen(
          batchController: controller,
          scannerService: scanner,
          previewImageBuilder: (_) => _image,
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('scan-document')));
      expect(find.text('Düzenlediğin metin silinsin mi?'), findsOneWidget);
      await _tap(tester, find.text('Vazgeç'));
      expect(controller.selection!.file.path, '/tmp/old');
      expect(controller.textController.text, 'Taslak');
      expect(image.references, 0);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('late scan is released when screen closes', (tester) async {
    final scanner = _Scanner()..gate = Completer<ScannedImages?>();
    await _show(
      tester,
      ImageImportScreen(
        pickerService: FakeImagePickerService(),
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
      ),
    );
    await tester.ensureVisible(find.byKey(const ValueKey('scan-document')));
    await tester.tap(find.byKey(const ValueKey('scan-document')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    final image = _Image('/tmp/new');
    scanner.gate!.complete(ScannedImages([image], 0));
    await tester.pumpAndSettle();
    expect(image.references, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scanner failure offers camera without changing text', (
    tester,
  ) async {
    final scanner = _Scanner()..error = StateError('unavailable');
    final controller = ImageImportController(
      pickerService: FakeImagePickerService(),
      textRecognitionService: FakeTextRecognitionService((_) async => ''),
      rotationService: FakeImageRotationService(),
      previewImageBuilder: (_) => _image,
      initialFile: XFile('/tmp/old'),
    );
    controller.textController.text = 'Taslak';
    await _show(
      tester,
      ImageImportScreen(
        batchController: controller,
        scannerService: scanner,
        previewImageBuilder: (_) => _image,
      ),
    );
    await _tap(tester, find.byKey(const ValueKey('scan-document')));
    expect(find.textContaining('Fotoğraf çek seçeneğini'), findsOneWidget);
    expect(find.text('Fotoğraf çek'), findsOneWidget);
    expect(controller.textController.text, 'Taslak');
    expect(controller.selection!.file.path, '/tmp/old');
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('scan asks before stopping active reading', (tester) async {
    final speech = FakeSpeechService();
    final scanner = _Scanner();
    final controller = ImageImportController(
      pickerService: FakeImagePickerService(),
      textRecognitionService: FakeTextRecognitionService((_) async => ''),
      rotationService: FakeImageRotationService(),
      previewImageBuilder: (_) => _image,
      initialFile: XFile('/tmp/old'),
    );
    controller.textController.text = 'Bir cümle.';
    await _show(
      tester,
      ImageImportScreen(
        batchController: controller,
        scannerService: scanner,
        speechService: speech,
        previewImageBuilder: (_) => _image,
      ),
    );
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    expect(speech.isSpeaking, isTrue);
    await _tap(tester, find.byKey(const ValueKey('scan-document')));
    expect(find.text('Belge taransın mı?'), findsOneWidget);
    await _tap(tester, find.text('Vazgeç'));
    expect(speech.isSpeaking, isTrue);
    expect(scanner.limits, isEmpty);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'adding to a batch uses remaining capacity and reports discarded',
    (tester) async {
      final scanned = _Image('/tmp/scanned');
      final scanner = _Scanner()..result = ScannedImages([scanned], 2);
      await _show(
        tester,
        MultiPageScreen(
          files: [for (var i = 0; i < 19; i++) XFile('/tmp/$i')],
          pickerService: FakeImagePickerService(),
          textRecognitionService: FakeTextRecognitionService((_) async => ''),
          rotationService: FakeImageRotationService(),
          scannerService: scanner,
          previewImageBuilder: (_) => _image,
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('add-draft-pages')));
      await _tap(tester, find.text('Belge tara'));
      expect(scanner.limits, [1]);
      expect(find.textContaining('2 sayfa sınırı aştığı'), findsOneWidget);
      expect(find.text('20 sayfa sınırına ulaştın.'), findsOneWidget);
      expect(scanned.references, 1);
    },
  );
}
