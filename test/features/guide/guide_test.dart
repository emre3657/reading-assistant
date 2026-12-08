import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/app.dart';
import 'package:reading_assistant/features/guide/guide_screen.dart';
import 'package:reading_assistant/features/library/data/document_schema.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/document_store.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';
import 'package:reading_assistant/features/startup/intro_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../image_import/test_doubles.dart';
import '../listening/fake_preferences_store.dart';
import '../listening/fake_speech_service.dart';
import '../listening/reader_controls_test_utils.dart';
import '../library/fake_reading_positions.dart';

class _DocumentStore extends FakePreferencesStore with FakeReadingPositions {
  final document = SavedDocument(
    id: 1,
    title: 'Belge',
    category: DocumentCategory.note,
    text: 'Bir cümle.',
    createdAt: DateTime(2026),
  );
  final page = DocumentPage(
    id: 10,
    documentId: 1,
    position: 0,
    text: 'Bir cümle.',
  );

  @override
  Future<List<SavedDocument>> list() async => [document];
  @override
  Future<SavedDocument?> getDocument(int id) async => document;
  @override
  Future<List<DocumentPage>> pages(int documentId) async => [page];
}

Future<void> _open(
  WidgetTester tester,
  FakePreferencesStore store, {
  FakeSpeechService? speech,
}) async {
  await tester.pumpWidget(
    ReadingAssistantApp(
      store: store,
      pickerService: FakeImagePickerService(),
      speechService: speech ?? FakeSpeechService(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openGuide(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(AppBar),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is PopupMenuButton<String> &&
            widget.tooltip == 'Diğer seçenekler',
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Kullanım rehberi'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('guide explains swipes in draft and saved-page sections', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: GuideScreen()));
    await tester.pumpAndSettle();
    final swipeText = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          (widget.textSpan?.toPlainText().contains(
                'Sayfalar arasında sağa veya sola kaydırarak da gezinebilirsin.',
              ) ??
              false),
    );
    await tester.tap(find.text('Çoklu taslaklar ve sayfalar'));
    await tester.pumpAndSettle();
    expect(swipeText, findsOneWidget);
    await tester.scrollUntilVisible(find.text('Kaydetme ve kayıtlar'), 250);
    await tester.tap(find.text('Kaydetme ve kayıtlar'));
    await tester.pumpAndSettle();
    final savedSection = find.ancestor(
      of: find.text('Kaydetme ve kayıtlar'),
      matching: find.byType(ExpansionTile),
    );
    expect(
      find.descendant(of: savedSection, matching: swipeText),
      findsOneWidget,
    );
  });

  test(
    'new installation marker is local, absent on old installation',
    () async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: documentDatabaseVersion,
          onConfigure: configureDocumentDatabase,
          onCreate: createDocumentSchema,
        ),
      );
      final store = DocumentStore(databaseOpener: () async => db);
      expect(await store.isWelcomeGuidePending(), isTrue);
      final backup = await store.backupSnapshot();
      expect(backup.tables.containsKey('installation_settings'), isFalse);
      await store.restoreBackup(backup);
      expect(await store.isWelcomeGuidePending(), isTrue);
      await store.completeWelcomeGuide();
      expect(await store.isWelcomeGuidePending(), isFalse);
      await db.delete(
        'installation_settings',
        where: 'key = ?',
        whereArgs: ['welcome_guide_pending'],
      );
      await db.insert('installation_settings', {
        'key': 'guide_home',
        'value': 1,
      });
      expect(await store.isWelcomeGuidePending(), isFalse);
      await db.close();
    },
  );

  test(
    'upgrading an old empty database does not add a welcome marker',
    () async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 15,
          onConfigure: configureDocumentDatabase,
          onCreate: createDocumentSchema,
        ),
      );
      await db.delete(
        'installation_settings',
        where: 'key = ?',
        whereArgs: ['welcome_guide_pending'],
      );
      await upgradeDocumentSchema(db, 15, 16);
      final store = DocumentStore(databaseOpener: () async => db);
      expect(await store.isWelcomeGuidePending(), isFalse);
      expect(await store.list(), isEmpty);
      await db.close();
    },
  );

  testWidgets('new installation shows three steps after intro only once', (
    tester,
  ) async {
    final store = FakePreferencesStore()
      ..introCompleted = false
      ..welcomeGuidePending = true;
    await tester.pumpWidget(
      ReadingAssistantApp(
        store: store,
        pickerService: FakeImagePickerService(),
        speechService: FakeSpeechService(),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(IntroScreen), findsOneWidget);
    await tester.tap(find.text('Atla'));
    await tester.pumpAndSettle();
    expect(find.text('Adım 1 / 3'), findsOneWidget);
    expect(find.text('Görsel ekle'), findsOneWidget);
    expect(
      find.textContaining(
        'Galeriden görsel seç, Fotoğraf çek veya Belge tara ile başla. '
        'İstersen Metin yaz veya yapıştır ile devam et.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('İleri'));
    await tester.pumpAndSettle();
    expect(find.text('Adım 2 / 3'), findsOneWidget);
    expect(find.text('Metni hazırla'), findsOneWidget);
    await tester.tap(find.text('Geri'));
    await tester.pumpAndSettle();
    expect(find.text('Adım 1 / 3'), findsOneWidget);
    await tester.tap(find.text('İleri'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('İleri'));
    await tester.pumpAndSettle();
    expect(find.text('Adım 3 / 3'), findsOneWidget);
    expect(find.text('Dinle ve sakla'), findsOneWidget);
    await tester.tap(find.text('Başla'));
    await tester.pumpAndSettle();
    expect(store.welcomeGuidePending, isFalse);
    expect(find.text('Galeriden görsel seç'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, store);
    expect(find.byType(WelcomeGuide), findsNothing);
  });

  testWidgets('skip and back complete the new installation introduction', (
    tester,
  ) async {
    final store = FakePreferencesStore()..welcomeGuidePending = true;
    await _open(tester, store);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(store.welcomeGuidePending, isFalse);
    expect(find.byType(WelcomeGuide), findsNothing);
    store.welcomeGuidePending = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, store);
    await tester.tap(find.text('Atla'));
    await tester.pumpAndSettle();
    expect(store.welcomeGuidePending, isFalse);
  });

  testWidgets('old empty installation can open and replay detailed guide', (
    tester,
  ) async {
    final store = FakePreferencesStore();
    await _open(tester, store);
    expect(find.byType(WelcomeGuide), findsNothing);
    await _openGuide(tester);
    expect(find.text('Görünüm'), findsOneWidget);
    expect(find.text('Yedekleme ve geri yükleme'), findsOneWidget);
    await tester.tap(find.text('Görsel ekleme'));
    await tester.pumpAndSettle();
    final firstStep = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          (widget.textSpan?.toPlainText().contains(
                'Galeriden görsel seç, Fotoğraf çek veya Belge tara',
              ) ??
              false),
    );
    expect(firstStep, findsOneWidget);
    final span = tester.widget<Text>(firstStep).textSpan! as TextSpan;
    expect(span.toPlainText(), isNot(contains('*')));
    expect(
      span.children!.whereType<TextSpan>().any(
        (part) =>
            part.text == 'Galeriden görsel seç' &&
            part.style?.fontWeight == FontWeight.bold,
      ),
      isTrue,
    );
    expect(
      find.text('Not: Gerekirse taranan görseli yeniden kırpabilirsin.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Görsel ekleme'));
    await tester.pumpAndSettle();
    expect(firstStep, findsNothing);
    await tester.tap(find.text('Kısa tanıtımı tekrar aç'));
    await tester.pumpAndSettle();
    expect(find.text('Adım 1 / 3'), findsOneWidget);
    await tester.tap(find.text('Atla'));
    await tester.pumpAndSettle();
    expect(find.byType(GuideScreen), findsOneWidget);
    expect(store.welcomeGuidePending, isFalse);
  });

  testWidgets('guide does not interrupt active speech or alter draft', (
    tester,
  ) async {
    final speech = FakeSpeechService();
    await _open(tester, FakePreferencesStore(), speech: speech);
    await tester.tap(find.text('Metin yaz veya yapıştır'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('import-text')),
      'Bir cümle.',
    );
    await tester.pumpAndSettle();
    await tapReadingControl(tester, 'Sesli oku');
    await tester.pumpAndSettle();
    final stops = speech.stopCalls;
    await _openGuide(tester);
    expect(speech.isSpeaking, isTrue);
    expect(speech.stopCalls, stops);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(speech.isSpeaking, isTrue);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('import-text')))
          .controller!
          .text,
      'Bir cümle.',
    );
  });

  testWidgets('old automatic tips do not appear in text or saved reader', (
    tester,
  ) async {
    final store = _DocumentStore();
    await _open(tester, store);
    await tester.tap(find.text('Metin yaz veya yapıştır'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('import-text')),
      'Taslak.',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Metni kontrol edip gerektiğinde düzeltebilirsin.'),
      findsNothing,
    );
    await tester.tap(find.byTooltip('Kayıtlarım'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('document-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-10')));
    await tester.pumpAndSettle();
    expect(find.text('Buradan oku'), findsNothing);
    expect(find.textContaining('İşaretlediğin konumu saklamak'), findsNothing);
  });

  testWidgets('large text keeps introduction and guide usable', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(tester, FakePreferencesStore()..welcomeGuidePending = true);
    await tester.ensureVisible(find.text('İleri'));
    expect(find.text('İleri').hitTestable(), findsOneWidget);
    expect(
      tester.getSize(find.byType(TextButton).first).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.text('İleri'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('İleri'));
    await tester.tap(find.text('İleri'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Başla'));
    expect(find.text('Başla').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Başla'));
    await tester.pumpAndSettle();
    await _openGuide(tester);
    await tester.tap(find.text('Görsel ekleme'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Yedekleme ve geri yükleme'),
      240,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Yedekleme ve geri yükleme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yedekleme ve geri yükleme'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Geri yükleme mevcut kayıt ve ayarları'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('storage errors do not block access', (tester) async {
    await _open(
      tester,
      FakePreferencesStore()..welcomeReadError = StateError('read'),
    );
    expect(find.text('Galeriden görsel seç'), findsOneWidget);
    expect(find.textContaining('Tanıtım tercihi okunamadı'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(
      tester,
      FakePreferencesStore()
        ..welcomeGuidePending = true
        ..welcomeWriteError = StateError('write'),
    );
    await tester.tap(find.text('Atla'));
    await tester.pumpAndSettle();
    expect(find.text('Galeriden görsel seç'), findsOneWidget);
    expect(
      find.textContaining('Tanıtım tercihi kaydedilemedi'),
      findsOneWidget,
    );
  });
}
