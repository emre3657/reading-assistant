import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reading_assistant/app.dart';
import 'package:reading_assistant/features/listening/services/speech_service.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/presentation/save_document_dialog.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_screen.dart';

import '../image_import/test_doubles.dart';
import 'fake_preferences_store.dart';
import 'fake_speech_service.dart';
import 'reader_controls_test_utils.dart';

// A fake engine is used: these tests cover the screen's controls and the
// blocking rules, not real speech output.
const _readLabel = 'Sesli oku';
const _stopLabel = 'Durdur';

final _fieldFinder = find.byType(TextField);

Finder _button(String label) =>
    {
      'Sesli oku',
      'Duraklat',
      'Devam et',
      'Önceki cümle',
      'Sonraki cümle',
    }.contains(label)
    ? find.byWidgetPredicate((w) => w is IconButton && w.tooltip == label)
    : find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );

bool _enabled(WidgetTester tester, String label) {
  final widget = tester.widget(_button(label));
  if (widget is IconButton) return widget.onPressed != null;
  return (widget as ButtonStyleButton).onPressed != null;
}

class _HomeStore extends FakePreferencesStore {
  final List<SavedDocument> documents = [];

  @override
  Future<List<DocumentCategory>> categories() async => DocumentCategory.values;

  @override
  Future<List<SavedDocument>> list() async => List.of(documents);

  @override
  Future<int> save({
    required String title,
    required DocumentCategory category,
    required String text,
    PageOcrLayout? ocrLayout,
  }) async {
    documents.add(
      SavedDocument(
        id: 1,
        title: title,
        category: category,
        text: text,
        createdAt: DateTime(2024),
      ),
    );
    return 1;
  }
}

Future<bool> _menuEnabled(WidgetTester tester, String label) async {
  await tester.tap(playbackMenu);
  await tester.pumpAndSettle();
  final item = tester.widget<PopupMenuItem<String>>(
    find.ancestor(
      of: find.text(label),
      matching: find.byType(PopupMenuItem<String>),
    ),
  );
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  return item.enabled;
}

Future<FakeSpeechService> _openWithText(
  WidgetTester tester, {
  String text = 'Okunacak metin.',
  FakeSpeechService? speech,
  FakePreferencesStore? store,
  FakeImagePickerService? picker,
}) async {
  speech ??= FakeSpeechService();
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ReadingAssistantApp(
      store: store ?? FakePreferencesStore(),
      pickerService:
          picker ??
          FakeImagePickerService(onPick: () async => XFile('/tmp/a.jpg')),
      textRecognitionService: FakeTextRecognitionService((_) async => text),
      previewImageBuilder: (file) => ControlledImageProvider(),
      speechService: speech,
    ),
  );
  await tester.pump();
  await tester.tap(find.text('Galeriden görsel seç'));
  await tester.pump();
  await tester.tap(find.text('Metni çıkar'));
  await tester.pump();
  await tester.pump();
  return speech;
}

void main() {
  for (final paused in [false, true]) {
    testWidgets(
      'home exit cancellation preserves ${paused ? 'paused' : 'active'} reading',
      (tester) async {
        final speech = await _openWithText(tester, text: 'Bir. İki.');
        await tapReadingControl(tester, 'Sesli oku');
        await tester.pumpAndSettle();
        if (paused) {
          await tapReadingControl(tester, 'Duraklat');
          await tester.pumpAndSettle();
        }
        final stops = speech.stopCalls;
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Kaydedilmemiş içerik var'), findsOneWidget);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(speech.stopCalls, stops);
        expect(speech.isSpeaking, !paused);
        expect(
          tester.widget<TextField>(_fieldFinder).controller!.text,
          'Bir. İki.',
        );
      },
    );
  }

  testWidgets('confirming home exit invokes the platform exit', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _openWithText(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydetmeden çık'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'SystemNavigator.pop'),
      hasLength(1),
    );
  });

  testWidgets(
    'a selected image without extracted text also requires exit confirmation',
    (tester) async {
      await tester.pumpWidget(
        ReadingAssistantApp(
          store: FakePreferencesStore(),
          pickerService: FakeImagePickerService(
            onPick: () async => XFile('/tmp/a.jpg'),
          ),
          previewImageBuilder: (file) => ControlledImageProvider(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Galeriden görsel seç'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Kaydedilmemiş içerik var'), findsOneWidget);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(find.text('Görseli değiştir'), findsOneWidget);
    },
  );

  for (final paused in [false, true]) {
    testWidgets(
      'edit confirmation cancellation preserves ${paused ? 'paused' : 'active'} reading',
      (tester) async {
        final speech = await _openWithText(tester, text: 'Bir. İki.');
        await tapReadingControl(tester, 'Sesli oku');
        await tester.pumpAndSettle();
        if (paused) {
          await tapReadingControl(tester, 'Duraklat');
          await tester.pumpAndSettle();
        }
        final stops = speech.stopCalls;
        final spoken = List<String>.of(speech.spoken);
        await tester.tap(_fieldFinder);
        await tester.pumpAndSettle();
        expect(find.text('Metin düzenlensin mi?'), findsOneWidget);
        expect(
          find.text('Metni düzenlemek için sesli okuma durdurulacak.'),
          findsOneWidget,
        );
        expect(speech.stopCalls, stops);
        expect(speech.isSpeaking, !paused);
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(speech.stopCalls, stops);
        expect(speech.spoken, spoken);
        expect(speech.isSpeaking, !paused);
        expect(
          tester.widget<TextField>(_fieldFinder).controller!.text,
          'Bir. İki.',
        );
      },
    );
  }

  testWidgets('editing waits for stop before focusing and opening keyboard', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final gate = speech.transitionStopGate = Completer<void>();
    await tester.tap(_fieldFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Durdur ve düzenle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(speech.stopCalls, 1);
    expect(find.byKey(const ValueKey('listening-panel')), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isTrue);
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isFalse);
    expect(
      tester
          .state<EditableTextState>(find.byType(EditableText))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('rotation waits for stop and runs exactly once', (tester) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final gate = speech.transitionStopGate = Completer<void>();
    await tester.tap(find.text('Sola döndür'));
    await tester.pumpAndSettle();
    expect(find.text('Görsel sola döndürülsün mü?'), findsOneWidget);
    expect(speech.isSpeaking, isTrue);
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('270° döndürüldü'), findsNothing);
    expect(speech.stopCalls, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('270° döndürüldü'), findsOneWidget);
    expect(speech.stopCalls, 1);
  });

  testWidgets('rapid taps open only one confirmation', (tester) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sola döndür'));
    await tester.tap(find.text('Sola döndür'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Görsel sola döndürülsün mü?'), findsOneWidget);
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pumpAndSettle();
    expect(speech.stopCalls, 1);
    expect(find.textContaining('270° döndürüldü'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('removing an image still confirms edited text loss', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tester.enterText(_fieldFinder, 'Düzenlenmiş metin.');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Görseli kaldır'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pumpAndSettle();
    expect(speech.stopCalls, 1);
    expect(find.text('Düzenlediğin metin silinsin mi?'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(find.text('Görseli kaldır'), findsOneWidget);
    expect(
      tester.widget<TextField>(_fieldFinder).controller!.text,
      'Düzenlenmiş metin.',
    );
  });

  testWidgets('stop failure reports error and does not rotate', (tester) async {
    final speech = await _openWithText(
      tester,
      speech: FakeSpeechService(stopError: StateError('stop')),
    );
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sola döndür'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Okuma durdurulamadı.'), findsOneWidget);
    expect(find.textContaining('döndürüldü'), findsNothing);
    expect(speech.stopCalls, 1);
  });

  testWidgets('completion while confirmation is open still performs action', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sağa döndür'));
    await tester.pumpAndSettle();
    speech.finishCurrent();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pumpAndSettle();
    expect(find.textContaining('90° döndürüldü'), findsOneWidget);
    expect(speech.stopCalls, 0);
  });

  testWidgets('back and outside dismissal do not interrupt reading', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(_fieldFinder);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(speech.isSpeaking, isTrue);
    expect(speech.stopCalls, 0);
    await tester.tap(_fieldFinder);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Metin düzenlensin mi?'), findsNothing);
    expect(speech.isSpeaking, isTrue);
    expect(speech.stopCalls, 0);
  });

  testWidgets('image replacement opens the picker once after stop completes', (
    tester,
  ) async {
    var picks = 0;
    final speech = await _openWithText(
      tester,
      picker: FakeImagePickerService(
        onPick: () async {
          picks++;
          return picks == 1 ? XFile('/tmp/a.jpg') : null;
        },
      ),
    );
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final gate = speech.transitionStopGate = Completer<void>();
    await tester.tap(find.text('Görseli değiştir'));
    await tester.pumpAndSettle();
    expect(picks, 1);
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picks, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(picks, 2);
    expect(speech.stopCalls, 1);
    expect(
      tester.widget<TextField>(_fieldFinder).controller!.text,
      'Okunacak metin.',
    );
  });

  testWidgets('closing screen during pending stop does not execute action', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final gate = speech.transitionStopGate = Completer<void>();
    await tester.tap(find.text('Sola döndür'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Durdur ve devam et'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('new page editor asks before editing during reading', (
    tester,
  ) async {
    final speech = FakeSpeechService();
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageImportScreen(
          store: FakePreferencesStore(),
          pickerService: FakeImagePickerService(
            onPick: () async => XFile('/tmp/a.jpg'),
          ),
          textRecognitionService: FakeTextRecognitionService(
            (_) async => 'Sayfa metni.',
          ),
          previewImageBuilder: (_) => ControlledImageProvider(),
          speechService: speech,
          onSavePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galeriden görsel seç'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Metni çıkar'));
    await tester.pumpAndSettle();
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-page-text')));
    await tester.pumpAndSettle();
    expect(find.text('Metin düzenlensin mi?'), findsOneWidget);
    expect(speech.isSpeaking, isTrue);
    await tester.tap(find.text('Durdur ve düzenle'));
    await tester.pumpAndSettle();
    expect(speech.stopCalls, 1);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('confirmation fits a narrow landscape with large text', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    tester.view.physicalSize = const Size(640, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.ensureVisible(_fieldFinder);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(_fieldFinder) + const Offset(30, 20));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Durdur ve düzenle'));
    expect(tester.takeException(), isNull);
    expect(find.text('Metin düzenlensin mi?'), findsOneWidget);
    expect(speech.isSpeaking, isTrue);
  });

  for (final initiallyPaused in [false, true]) {
    testWidgets(
      'home save and library preserve ${initiallyPaused ? 'paused' : 'active'} reading position',
      (tester) async {
        final store = _HomeStore();
        final speech = await _openWithText(
          tester,
          text: 'Bir. İki.',
          store: store,
        );
        await tapReadingControl(tester, 'Sesli oku');
        await tester.pumpAndSettle();
        await tapReadingControl(tester, 'Sonraki cümle');
        await tester.pumpAndSettle();
        if (initiallyPaused) {
          await tapReadingControl(tester, 'Duraklat');
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byTooltip('Metni kaydet'));
        await tester.pumpAndSettle();
        expect(find.byType(SaveDocumentDialog), findsOneWidget);
        expect(speech.isSpeaking, isFalse);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Devam et'), findsOneWidget);
        expect(speech.isSpeaking, isFalse);
        if (!initiallyPaused) {
          await tapReadingControl(tester, 'Devam et');
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Metni kaydet'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(SaveDocumentDialog),
            matching: find.byType(TextFormField),
          ),
          'Örnek',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
        await tester.pumpAndSettle();
        expect(store.documents.single.text, 'Bir. İki.');
        expect(find.byTooltip('Devam et'), findsOneWidget);
        expect(
          tester
              .widget<PopScope>(
                find
                    .descendant(
                      of: find.byType(ImageImportScreen),
                      matching: find.byWidgetPredicate(
                        (widget) => widget is PopScope,
                      ),
                    )
                    .first,
              )
              .canPop,
          isTrue,
        );

        if (!initiallyPaused) {
          await tapReadingControl(tester, 'Devam et');
          await tester.pumpAndSettle();
          expect(speech.isSpeaking, isTrue);
        }
        await tester.tap(find.byTooltip('Kayıtlarım'));
        await tester.pumpAndSettle();
        expect(find.text('Örnek'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byTooltip('Devam et'), findsOneWidget);
        expect(
          tester.widget<TextField>(_fieldFinder).controller!.text,
          'Bir. İki.',
        );
        expect(speech.isSpeaking, isFalse);
        await tapReadingControl(tester, 'Devam et');
        await tester.pumpAndSettle();
        expect(speech.spoken.last, 'İki.');
      },
    );
  }

  testWidgets('pause failure keeps home open and reports the error', (
    tester,
  ) async {
    final speech = FakeSpeechService(stopError: StateError('stop'));
    await _openWithText(tester, speech: speech, store: _HomeStore());
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Kayıtlarım'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Okuma durdurulamadı.'), findsOneWidget);
    expect(find.byTooltip('Kayıtlarım'), findsOneWidget);
  });

  testWidgets('backgrounding during pause cancels pending library navigation', (
    tester,
  ) async {
    final speech = await _openWithText(tester, store: _HomeStore());
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final gate = speech.transitionStopGate = Completer<void>();
    await tester.tap(find.byTooltip('Kayıtlarım'));
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Kayıtlarım',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Metni kaydet',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<PopupMenuButton<String>>(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(PopupMenuButton<String>),
            ),
          )
          .enabled,
      isFalse,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Kayıtlarım'), findsOneWidget);
    expect(find.byType(SaveDocumentDialog), findsNothing);
  });

  testWidgets('controls appear with the text; stop is disabled when idle', (
    tester,
  ) async {
    await _openWithText(tester);
    expect(_button(_readLabel), findsOneWidget);
    expect(_enabled(tester, _readLabel), isTrue);
    expect(await _menuEnabled(tester, _stopLabel), isFalse);
  });

  testWidgets('reads the visible, edited text, not the raw OCR result', (
    tester,
  ) async {
    final speech = await _openWithText(tester, text: 'ham metin');
    // Edit confirmation applies only to replacing the text, not to speaking.
    await tester.enterText(_fieldFinder, 'düzenlenmiş metin');
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    expect(speech.spoken, ['düzenlenmiş metin']);
    expect(find.text('Okunuyor…'), findsNothing);
  });

  testWidgets('offers image actions while reading; stop works', (tester) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    expect(
      find.byTooltip(_readLabel),
      findsNothing,
      reason: 'replaced by Duraklat',
    );
    expect(_enabled(tester, 'Duraklat'), isTrue);
    expect(await _menuEnabled(tester, _stopLabel), isTrue);
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isTrue);
    for (final label in [
      'Metni çıkar',
      'Görseli değiştir',
      'Görseli kaldır',
      'Sola döndür',
      'Sağa döndür',
    ]) {
      expect(_enabled(tester, label), isTrue, reason: label);
    }
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNotNull,
    );

    await tapReadingControl(tester, 'Durdur');
    await tester.pump();
    await tester.pump();

    expect(speech.stopCalls, 1);
    expect(_enabled(tester, _readLabel), isTrue);
    expect(_enabled(tester, 'Metni çıkar'), isTrue);
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isFalse);
  });

  testWidgets('shows completion and allows reading again', (tester) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    speech.finishCurrent();
    await tester.pump();
    await tester.pump();

    expect(find.text('Okuma tamamlandı.'), findsNothing);
    expect(_enabled(tester, _readLabel), isTrue);
  });

  testWidgets('tells the user to install a Turkish voice', (tester) async {
    final speech = await _openWithText(
      tester,
      speech: FakeSpeechService(
        setup: const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice),
      ),
    );
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Türkçe sesi yükleyin'), findsOneWidget);
    expect(speech.spoken, isEmpty);
    expect(_enabled(tester, _readLabel), isTrue);
  });

  testWidgets('hides playback for whitespace-only text', (tester) async {
    final speech = await _openWithText(tester, text: 'x');

    await tester.enterText(_fieldFinder, '   ');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('listening-panel')), findsNothing);
    expect(find.byTooltip(_readLabel), findsNothing);
    expect(speech.prepareCalls, 0);
  });

  testWidgets('stops reading when the app goes to the background', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(speech.stopCalls, 0, reason: 'inactive keeps reading');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();
    expect(speech.stopCalls, 1);
    expect(_enabled(tester, _readLabel), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('closing the screen stops reading without errors', (
    tester,
  ) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    speech.finishCurrent();
    await tester.pump();

    expect(speech.stopCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lock icon shows only during a session and explains itself', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _openWithText(tester);
    const message = 'Düzenlemek için metne dokun';
    final lock = find.byIcon(Icons.lock_outline);
    expect(lock, findsNothing);

    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    expect(lock, findsOneWidget);
    // Right next to the label, not inside the field.
    final label = tester.getRect(find.text('Çıkarılan metin'));
    final icon = tester.getRect(lock);
    expect(icon.left, greaterThanOrEqualTo(label.right));
    expect((icon.center.dy - label.center.dy).abs(), lessThan(30));
    expect(
      tester
          .getSize(
            find.ancestor(of: lock, matching: find.byType(SizedBox)).first,
          )
          .shortestSide,
      greaterThanOrEqualTo(48),
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message == message,
      ),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(lock),
      matchesSemantics(label: 'Düzenleme kilitli. $message'),
    );

    // Touch: tapping the icon shows the explanation.
    await tester.tap(lock);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(message), findsWidgets);
    // Tapping does not stop reading.
    expect(find.byTooltip('Duraklat'), findsOneWidget);

    await tapReadingControl(tester, 'Durdur');
    await tester.pump();
    await tester.pump();
    expect(lock, findsNothing);
    handle.dispose();
  });

  testWidgets('the old "not saved" helper text is gone', (tester) async {
    await _openWithText(tester);
    expect(find.textContaining('kaydedilmedi'), findsNothing);
    expect(find.textContaining('düzeltebilirsin'), findsNothing);
  });

  Future<void> expectNoFocusAfter(
    WidgetTester tester,
    Future<void> Function() endSession,
  ) async {
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    // Touching the locked field neither focuses it nor stops the reading.
    await tester.tap(_fieldFinder);
    await tester.pumpAndSettle();
    expect(editable.widget.focusNode.hasFocus, isFalse);
    expect(find.text('Metin düzenlensin mi?'), findsOneWidget);
    expect(
      find.byTooltip('Duraklat').evaluate().isNotEmpty ||
          find.byTooltip('Devam et').evaluate().isNotEmpty,
      isTrue,
    );

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    await endSession();
    expect(editable.widget.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  }

  testWidgets('touching the locked field then Stop does not focus or open '
      'the keyboard; editing works again afterwards', (tester) async {
    await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();

    await expectNoFocusAfter(tester, () async {
      await tapReadingControl(tester, 'Durdur');
      await tester.pump();
      await tester.pump();
    });

    // After the session a new tap edits normally.
    await tester.tap(_fieldFinder);
    await tester.pump();
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('same behaviour while paused', (tester) async {
    await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    await tapReadingControl(tester, 'Duraklat');
    await tester.pump();
    await tester.pump();

    await expectNoFocusAfter(tester, () async {
      await tapReadingControl(tester, 'Durdur');
      await tester.pump();
      await tester.pump();
    });
  });

  testWidgets('no auto focus after completion or an error', (tester) async {
    final speech = await _openWithText(tester);
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    await tester.tap(_fieldFinder);
    await tester.pumpAndSettle();
    speech.finishCurrent();
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('starting to read removes an existing focus', (tester) async {
    await _openWithText(tester);
    await tester.tap(_fieldFinder);
    await tester.pump();
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isTrue);

    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    expect(editable.widget.focusNode.hasFocus, isFalse);
  });

  testWidgets('sentence controls: states, indicator and pause lock', (
    tester,
  ) async {
    final speech = await _openWithText(tester, text: 'Bir. İki. Üç.');
    expect(find.byTooltip('Duraklat'), findsNothing);
    expect(find.byTooltip('Devam et'), findsNothing);
    expect(find.byTooltip('Önceki cümle'), findsOneWidget);
    for (final label in ['Önceki cümle', 'Sonraki cümle']) {
      expect(_enabled(tester, label), isFalse, reason: label);
    }
    expect(await _menuEnabled(tester, 'Başa dön'), isFalse);
    expect(find.textContaining('Cümle 1'), findsNothing);
    expect(
      find.text('Sonraki sayfayı otomatik oku'),
      findsNothing,
      reason: 'the OCR / new page screen has no automatic page switch',
    );

    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    expect(find.text('Cümle 1 / 3'), findsNothing);
    expect(find.text('Hız 1×'), findsNothing);
    expect(_enabled(tester, 'Duraklat'), isTrue);
    expect(_enabled(tester, 'Sonraki cümle'), isTrue);
    expect(_enabled(tester, 'Önceki cümle'), isFalse);
    expect(await _menuEnabled(tester, 'Başa dön'), isTrue);

    await tapReadingControl(tester, 'Sonraki cümle');
    await tester.pump();
    await tester.pump();
    expect(find.text('Cümle 2 / 3'), findsNothing);
    expect(speech.spoken, ['Bir. ', 'İki. ']);
    expect(_enabled(tester, 'Önceki cümle'), isTrue);
    expect(await _menuEnabled(tester, 'Başa dön'), isTrue);

    await tapReadingControl(tester, 'Duraklat');
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Devam et'), findsOneWidget);
    expect(find.text('Duraklatıldı.'), findsNothing);
    expect(_enabled(tester, 'Devam et'), isTrue);
    expect(find.byTooltip(_readLabel), findsNothing);
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isTrue);
    for (final label in ['Metni çıkar', 'Görseli değiştir', 'Görseli kaldır']) {
      expect(_enabled(tester, label), isTrue, reason: label);
    }

    await tapReadingControl(tester, 'Başa dön');
    await tester.pump();
    expect(find.text('Cümle 1 / 3'), findsNothing);
    expect(find.byTooltip('Devam et'), findsOneWidget, reason: 'still paused');

    await tapReadingControl(tester, 'Devam et');
    await tester.pump();
    await tester.pump();
    expect(speech.spoken.last, 'Bir. ');
    expect(find.byTooltip('Duraklat'), findsOneWidget);

    await tapReadingControl(tester, 'Duraklat');
    await tester.pump();
    await tester.pump();
    await tapReadingControl(tester, 'Durdur');
    await tester.pump();
    await tester.pump();
    expect(_enabled(tester, _readLabel), isTrue);
    expect(_enabled(tester, 'Metni çıkar'), isTrue);
    expect(tester.widget<TextField>(_fieldFinder).readOnly, isFalse);
    expect(find.textContaining('Cümle 1'), findsNothing);
  });

  testWidgets('a paused reading stops when the app goes to the background', (
    tester,
  ) async {
    final speech = await _openWithText(tester, text: 'Bir. İki.');
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pump();
    await tester.pump();
    await tapReadingControl(tester, 'Duraklat');
    await tester.pump();
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();
    expect(speech.stopCalls, 2);
    expect(_enabled(tester, _readLabel), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('stays usable with large text', (tester) async {
    await _openWithText(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byTooltip(_readLabel));
    expect(find.byTooltip(_readLabel), findsOneWidget);
  });
}
