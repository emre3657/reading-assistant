import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';
import 'package:reading_assistant/features/library/presentation/library_screen.dart';

import '../listening/fake_preferences_store.dart';
import '../listening/fake_speech_service.dart';
import 'fake_reading_positions.dart';

class _Store extends FakePreferencesStore with FakeReadingPositions {
  final documents = <SavedDocument>[];
  final savedCategories = <DocumentCategory>[];
  int listCalls = 0;

  @override
  Future<List<SavedDocument>> list() async {
    listCalls++;
    return List.of(documents);
  }

  @override
  Future<List<DocumentCategory>> categories() async => DocumentCategory.values;

  @override
  Future<int> save({
    required String title,
    required DocumentCategory category,
    required String text,
    PageOcrLayout? ocrLayout,
  }) async {
    savedCategories.add(category);
    final id = documents.length + 1;
    documents.add(
      SavedDocument(
        id: id,
        title: title,
        category: category,
        text: text,
        createdAt: DateTime(2026, 1, id),
      ),
    );
    return id;
  }
}

SavedDocument _document(int id, DocumentCategory category) => SavedDocument(
  id: id,
  title: 'Kayıt $id',
  category: category,
  text: 'Metin $id.',
  createdAt: DateTime(2026, 1, id),
);

final _fab = find.byKey(const ValueKey('new-document'));
final _importText = find.byKey(const ValueKey('import-text'));

Future<void> _pumpLibrary(WidgetTester tester, _Store store) async {
  await tester.pumpWidget(
    MaterialApp(
      home: LibraryScreen(store: store, speechService: FakeSpeechService()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openCreateScreen(WidgetTester tester) async {
  await tester.tap(_fab);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Metin yaz veya yapıştır'));
  await tester.pumpAndSettle();
}

Future<void> _saveText(WidgetTester tester, {String title = 'Yeni'}) async {
  await tester.enterText(_importText, 'Yeni metin.');
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Metni kaydet'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextFormField), title);
  await tester.tap(find.text('Kaydet'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the extended button on an empty list', (tester) async {
    await _pumpLibrary(tester, _Store());

    expect(
      tester.widget(_fab),
      isA<FloatingActionButton>().having((b) => b.isExtended, 'extended', true),
    );
    expect(find.text('Yeni kayıt'), findsOneWidget);
  });

  testWidgets('new record opens with the new record empty state', (
    tester,
  ) async {
    await _pumpLibrary(tester, _Store());
    await tester.tap(_fab);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.note_add_outlined), findsOneWidget);
    expect(find.byIcon(Icons.library_add_outlined), findsNothing);
  });

  testWidgets('hides the button in selection mode', (tester) async {
    final store = _Store()..documents.add(_document(1, DocumentCategory.note));
    await _pumpLibrary(tester, store);

    await tester.longPress(find.byKey(const ValueKey('document-1')));
    await tester.pumpAndSettle();
    expect(_fab, findsNothing);

    await tester.tap(find.byTooltip('Seçimden çık'));
    await tester.pumpAndSettle();
    expect(_fab, findsOneWidget);
  });

  testWidgets('saving returns to the refreshed library without a chain', (
    tester,
  ) async {
    final store = _Store();
    await _pumpLibrary(tester, store);
    final before = store.listCalls;

    await _openCreateScreen(tester);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('Kayıtlarım'), findsNothing);
    await _saveText(tester);

    expect(store.documents.single.title, 'Yeni');
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(_importText, findsNothing);
    expect(find.byKey(const ValueKey('document-1')), findsOneWidget);
    expect(store.listCalls, greaterThan(before));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(navigator.canPop(), isFalse);
  });

  testWidgets('discarding keeps filter and search on the same list', (
    tester,
  ) async {
    final store = _Store()
      ..documents.addAll([
        _document(1, DocumentCategory.note),
        _document(2, DocumentCategory.book),
      ]);
    await _pumpLibrary(tester, store);
    await tester.enterText(find.byKey(const ValueKey('title-search')), 'Kayıt');
    await tester.pumpAndSettle();

    await _openCreateScreen(tester);
    await tester.enterText(_importText, 'Kaydedilmemiş.');
    await tester.pumpAndSettle();
    final NavigatorState navigator = tester.state(find.byType(Navigator));
    unawaited(navigator.maybePop());
    await tester.pumpAndSettle();
    expect(find.text('Kaydedilmemiş değişiklikler var'), findsOneWidget);

    await tester.tap(find.text('Kaydetmeden çık'));
    await tester.pumpAndSettle();

    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(_importText, findsNothing);
    expect(store.documents, hasLength(2));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('title-search')))
          .controller!
          .text,
      'Kayıt',
    );
    expect(_fab, findsOneWidget);
  });

  testWidgets('keep editing stays on the create screen', (tester) async {
    await _pumpLibrary(tester, _Store());
    await _openCreateScreen(tester);
    await tester.enterText(_importText, 'Metin.');
    await tester.pumpAndSettle();
    final NavigatorState navigator = tester.state(find.byType(Navigator));
    unawaited(navigator.maybePop());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Düzenlemeye devam et'));
    await tester.pumpAndSettle();

    expect(_importText, findsOneWidget);
  });

  testWidgets('a single category filter is the dialog default', (tester) async {
    final store = _Store()..documents.add(_document(1, DocumentCategory.book));
    await _pumpLibrary(tester, store);
    await tester.tap(find.byKey(const ValueKey('category-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-filter-book')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();

    await _openCreateScreen(tester);
    await _saveText(tester);

    expect(store.savedCategories.single, DocumentCategory.book);
  });

  testWidgets('the all view uses the existing default category', (
    tester,
  ) async {
    final store = _Store();
    await _pumpLibrary(tester, store);

    await _openCreateScreen(tester);
    await _saveText(tester);

    expect(store.savedCategories.single, DocumentCategory.note);
  });

  testWidgets('repeated taps open a single create screen', (tester) async {
    await _pumpLibrary(tester, _Store());

    await tester.tap(_fab);
    await tester.tap(_fab, warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(_fab, findsOneWidget);
  });
}
