import 'dart:async';

import 'fake_reading_positions.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/footnote_detector.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';
import 'package:reading_assistant/features/library/presentation/library_screen.dart';
import 'package:reading_assistant/features/library/presentation/document_contents_screen.dart';
import 'package:reading_assistant/features/library/presentation/saved_document_screen.dart';

import '../listening/fake_speech_service.dart';
import '../listening/fake_preferences_store.dart';
import 'footnote_test_support.dart';

// Fake store and fake speech engine: these tests cover our own UI and state
// handling. The real SQLite file and the real TTS engine are not exercised.
class FakeDocumentStore extends FakePreferencesStore with FakeReadingPositions {
  FakeDocumentStore(this.documents);

  List<SavedDocument> documents;
  bool updateResult = true;
  Object? updateError;
  Completer<void>? updateGate;
  Completer<void>? headerDecisionsGate;
  Object? headerDecisionsError;
  Object? pagesError;
  Completer<void>? saveDecisionsGate;
  Object? saveDecisionsError;
  List<HeaderDecision> decisions = [];
  int saveDecisionsCalls = 0;
  List<DocumentPage>? pagesOverride;
  int headerDecisionsCalls = 0;

  final updates =
      <({int id, String title, DocumentCategory category, String text})>[];
  int listCalls = 0;

  @override
  Future<bool> update({
    required int id,
    required String title,
    required DocumentCategory category,
    required String text,
  }) async {
    updates.add((id: id, title: title, category: category, text: text));
    await updateGate?.future;
    if (updateError != null) throw updateError!;
    if (!updateResult) return false;

    documents = [
      for (final d in documents)
        if (d.id == id)
          SavedDocument(
            id: id,
            title: title,
            category: category,
            text: text,
            createdAt: d.createdAt,
          )
        else
          d,
    ];
    return true;
  }

  @override
  Future<SavedDocument?> getDocument(int id) async {
    for (final document in documents) {
      if (document.id == id) return document;
    }
    return null;
  }

  @override
  Future<List<DocumentPage>> pages(int documentId) async {
    if (pagesError != null) throw pagesError!;
    if (pagesOverride case final pages?) return pages;
    final document = await getDocument(documentId);
    return document == null
        ? []
        : [
            DocumentPage(
              id: documentId * 100,
              documentId: documentId,
              position: 0,
              text: document.text,
            ),
          ];
  }

  @override
  Future<List<HeaderDecision>> headerDecisions(int documentId) async {
    headerDecisionsCalls++;
    await headerDecisionsGate?.future;
    if (headerDecisionsError != null) throw headerDecisionsError!;
    return List.of(decisions);
  }

  @override
  Future<void> saveHeaderDecisions({
    required int documentId,
    required List<HeaderDecision> decisions,
  }) async {
    saveDecisionsCalls++;
    await saveDecisionsGate?.future;
    if (saveDecisionsError != null) throw saveDecisionsError!;
    final byKey = {
      for (final decision in this.decisions) decision.key: decision,
    };
    for (final decision in decisions) {
      byKey[decision.key] = decision;
    }
    this.decisions = byKey.values.toList();
  }

  @override
  Future<bool> updatePageText({
    required int documentId,
    required int pageId,
    required String text,
  }) async {
    final document = (await getDocument(documentId))!;
    return update(
      id: documentId,
      title: document.title,
      category: document.category,
      text: text,
    );
  }

  @override
  Future<List<SavedDocument>> list() async {
    listCalls++;
    return documents;
  }
}

final _created = DateTime(2024, 1, 2);

SavedDocument _doc({
  int id = 7,
  String title = 'Başlık',
  DocumentCategory category = DocumentCategory.note,
  String text = 'Birinci cümle. İkinci cümle. Üçüncü cümle.',
}) => SavedDocument(
  id: id,
  title: title,
  category: category,
  text: text,
  createdAt: _created,
);

const _initialText = 'Birinci cümle. İkinci cümle. Üçüncü cümle.';

DocumentPage _pageWithHeader(int id, int position) {
  const text = 'Kitap Başlığı\nGövde metni.\nİkinci satır.\nÜçüncü satır.';
  final lines = <PageOcrLine>[];
  for (final (index, line) in text.split('\n').indexed) {
    final start = text.indexOf(line);
    lines.add(
      PageOcrLine(
        text: line,
        blockIndex: index == 0 ? 0 : 1,
        left: index == 0 ? 180 : 100,
        top: index == 0 ? 30 : 300 + (index - 1) * 45,
        right: index == 0 ? 480 : 800,
        bottom: index == 0 ? 52 : 325 + (index - 1) * 45,
        textStart: start,
        textEnd: start + line.length,
      ),
    );
  }
  return DocumentPage(
    id: id,
    documentId: 7,
    position: position,
    text: text,
    ocrLayout: PageOcrLayout(
      sourceText: text,
      imageWidth: 1000,
      imageHeight: 1000,
      mappedText: text,
      lines: lines,
    ),
  );
}

DocumentPage _pageWithNumber(int id, int position, String number) {
  final text =
      '$number\nBirinci gövde satırı.\nİkinci gövde satırı.\n'
      'Üçüncü gövde satırı.';
  final lines = <PageOcrLine>[];
  for (final (index, line) in text.split('\n').indexed) {
    final start = text.indexOf(line);
    lines.add(
      PageOcrLine(
        text: line,
        blockIndex: index == 0 ? 0 : 1,
        left: index == 0 ? 50 : 100,
        top: index == 0 ? 30 : 300 + (index - 1) * 50,
        right: index == 0 ? 75 : 800,
        bottom: index == 0 ? 50 : 325 + (index - 1) * 50,
        textStart: start,
        textEnd: start + line.length,
      ),
    );
  }
  return DocumentPage(
    id: id,
    documentId: 7,
    position: position,
    text: text,
    ocrLayout: PageOcrLayout(
      sourceText: text,
      imageWidth: 1000,
      imageHeight: 1000,
      mappedText: text,
      lines: lines,
    ),
  );
}

Future<void> _openExclusions(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Okuma seçenekleri'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Sesli okumada atlanacaklar'));
  await tester.pumpAndSettle();
}

final _panel = find.byKey(const ValueKey('listening-panel'));
Finder _button(String label) =>
    {
      'Sesli oku',
      'Duraklat',
      'Devam et',
      'Önceki cümle',
      'Sonraki cümle',
    }.contains(label)
    ? find.byTooltip(label)
    : find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );

Future<void> _openPlaybackMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Diğer seçenekler'));
  await tester.pumpAndSettle();
}

Future<void> _stopReading(WidgetTester tester) async {
  await _openPlaybackMenu(tester);
  await tester.tap(find.text('Durdur'));
  await tester.pumpAndSettle();
}

final _titleField = find.byKey(const ValueKey('document-title'));
final _textField = find.byKey(const ValueKey('document-text'));
final _editButton = find.byIcon(Icons.edit_outlined);
const _discardTitle = 'Kaydedilmemiş değişiklikler var';

Future<void> _show(
  WidgetTester tester,
  FakeDocumentStore store,
  FakeSpeechService speech, {
  VoidCallback? onUpdated,
  Size size = const Size(800, 1600),
  double textScale = 1,
  int? pageId,
  int? pageNumber,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.resetViewInsets);

  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SavedDocumentScreen(
                    document: store.documents.first,
                    store: store,
                    speechService: speech,
                    onUpdated: onUpdated,
                    pageId: pageId,
                    pageNumber: pageNumber,
                  ),
                ),
              ),
              child: const Text('aç'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('aç'));
  await tester.pumpAndSettle();
}

Future<void> _enterEdit(WidgetTester tester) async {
  await tester.tap(_editButton);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await tester.pump();
}

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(_button('Kaydet'));
  await tester.pump();
  await tester.pump();
}

Future<void> _startReading(WidgetTester tester) async {
  await tester.tap(_button('Sesli oku'));
  await tester.pump();
  await tester.pump();
}

// The speech chunker normalises spaces, so compare with single spaces.
String _spokenText(FakeSpeechService speech) =>
    speech.spoken.join(' ').replaceAll(RegExp(r'\s+'), ' ');

void main() {
  group('exclusion loading errors', () {
    for (final readAll in [false, true]) {
      testWidgets(
        readAll
            ? 'reading everything requires an explicit choice'
            : 'retry applies the existing exclusion decisions',
        (tester) async {
          final pages = [_pageWithHeader(701, 0), _pageWithHeader(702, 1)];
          final candidate = analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: const [],
          ).candidates.single;
          final decision = HeaderDecision(
            key: candidate.decision.key,
            kind: candidate.decision.kind,
            label: candidate.decision.label,
            excluded: true,
          );
          final store = FakeDocumentStore([_doc(text: pages.first.text)])
            ..pagesOverride = pages
            ..decisions = [decision]
            ..headerDecisionsError = StateError('disk');
          final speech = FakeSpeechService();
          await _show(
            tester,
            store,
            speech,
            pageId: 701,
            pageNumber: 1,
            disableAnimations: true,
          );
          await _startReading(tester);
          await tester.pumpAndSettle();
          expect(
            find.text('Sesli okuma seçimleri denetlenemedi'),
            findsOneWidget,
          );
          expect(speech.spoken, isEmpty);
          if (!readAll) store.headerDecisionsError = null;
          await tester.tap(
            find.text(readAll ? 'Tüm metni oku' : 'Tekrar dene'),
          );
          await tester.pumpAndSettle();
          expect(speech.spoken, isNotEmpty);
          expect(speech.spoken.first.contains('Kitap Başlığı'), readAll);
          expect(store.saveDecisionsCalls, 0);
          expect(store.decisions.single.excluded, isTrue);
        },
      );
    }

    testWidgets('cancelling the error leaves reading and decisions unchanged', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc()])
        ..headerDecisionsError = StateError('disk');
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 700);
      await _startReading(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(speech.spoken, isEmpty);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('a mismatched stored page does not silently read all', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc()])
        ..pagesOverride = const [
          DocumentPage(
            id: 700,
            documentId: 7,
            position: 0,
            text: 'Başka metin.',
          ),
        ];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 700);
      await _startReading(tester);
      await tester.pumpAndSettle();
      expect(find.text('Sesli okuma seçimleri denetlenemedi'), findsOneWidget);
      expect(speech.spoken, isEmpty);
      await tester.tap(find.text('Tüm metni oku'));
      await tester.pumpAndSettle();
      expect(speech.spoken.first, contains('Birinci cümle'));
    });

    testWidgets(
      'a stale error dialog cannot start speech after backgrounding',
      (tester) async {
        final store = FakeDocumentStore([_doc()])
          ..headerDecisionsError = StateError('disk');
        final speech = FakeSpeechService();
        await _show(tester, store, speech, pageId: 700);
        await _startReading(tester);
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.tap(find.text('Tüm metni oku'));
        await tester.pumpAndSettle();
        expect(speech.spoken, isEmpty);
        expect(store.saveDecisionsCalls, 0);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      },
    );
  });

  group('footnotes at the start of reading', () {
    DocumentPage notesPage() => realFootnotePage(10, id: 701, position: 0);

    Future<FakeDocumentStore> open(
      WidgetTester tester,
      FakeSpeechService speech,
    ) async {
      final page = notesPage();
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page];
      await _show(
        tester,
        store,
        speech,
        pageId: 701,
        pageNumber: 1,
        disableAnimations: true,
      );
      return store;
    }

    final noteTexts = [
      for (final note in scanPageFootnotes(realFootnotePage(10)).notes)
        for (final line in note.lines) line.text,
    ];

    // Each utterance stays pending in the fake engine until it is finished.
    Future<void> speakAll(WidgetTester tester, FakeSpeechService speech) async {
      var guard = 0;
      while (speech.isSpeaking && guard++ < 60) {
        speech.finishCurrent();
        await tester.pumpAndSettle();
      }
    }

    testWidgets('unreviewed footnotes do not block reading or get skipped', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final store = await open(tester, speech);
      await _startReading(tester);
      expect(speech.isSpeaking, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      expect(store.saveDecisionsCalls, 0);
      await speakAll(tester, speech);

      final spoken = _spokenText(speech);
      for (final text in noteTexts) {
        expect(spoken, contains(text));
      }
    });

    testWidgets('review leaves the session unchanged and applies next time', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final store = await open(tester, speech);
      final candidates =
          analyzeRepeatedHeaders(pages: [notesPage()], savedDecisions: const [])
              .candidates
              .where((candidate) => candidate.decision.kind == 'footnote')
              .toList();
      final first = candidates.first.decision;
      store.decisions = [
        HeaderDecision(
          key: first.key,
          kind: first.kind,
          label: first.label,
          excluded: true,
        ),
      ];
      await _startReading(tester);
      expect(speech.isSpeaking, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('İncele'));
      await tester.pumpAndSettle();
      expect(find.text('Dipnotlar'), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('footnotes-all')),
            )
            .value,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('footnotes-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(speech.isSpeaking, isTrue);
      expect(speech.stopCalls, 0);
      expect(
        store.decisions.where((d) => d.kind == 'footnote' && d.excluded),
        hasLength(4),
      );
      await speakAll(tester, speech);
      final firstSession = _spokenText(speech);
      for (final occurrence in candidates.first.occurrences) {
        expect(firstSession, isNot(contains(occurrence.text)));
      }
      for (final candidate in candidates.skip(1)) {
        for (final occurrence in candidate.occurrences) {
          expect(firstSession, contains(occurrence.text));
        }
      }
      final previousCount = speech.spoken.length;
      await _startReading(tester);
      await speakAll(tester, speech);
      final nextSession = speech.spoken
          .skip(previousCount)
          .join(' ')
          .replaceAll(RegExp(r'\s+'), ' ');
      for (final text in noteTexts) {
        expect(nextSession, isNot(contains(text)));
      }
      expect(find.text(notesPage().text), findsOneWidget);
    });

    testWidgets('dismissed candidates do not notify on every start', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final store = await open(tester, speech);
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('İncele'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(speech.isSpeaking, isTrue);
      expect(store.saveDecisionsCalls, 0);
      await _stopReading(tester);
      await _startReading(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(speech.isSpeaking, isTrue);
    });

    testWidgets('saved decisions for all candidates do not notify', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final store = await open(tester, speech);
      store.decisions = analyzeRepeatedHeaders(
        pages: [notesPage()],
        savedDecisions: const [],
      ).decisions;
      await _startReading(tester);
      expect(speech.isSpeaking, isTrue);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('newly found candidates can notify in the same reader', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final first = notesPage();
      const emptySecond = DocumentPage(
        id: 702,
        documentId: 7,
        position: 1,
        text: 'Başka sayfa.',
      );
      final store = FakeDocumentStore([_doc(text: first.text)])
        ..pagesOverride = [first, emptySecond];
      await _show(
        tester,
        store,
        speech,
        pageId: 701,
        pageNumber: 1,
        disableAnimations: true,
      );
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await _stopReading(tester);
      final second = realFootnotePage(1, id: 702, position: 1);
      store.pagesOverride = [first, second];
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      await _startReading(tester);
      expect(speech.isSpeaking, isTrue);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
    });
  });

  group('reader exclusion management', () {
    testWidgets('page list shows new labels until the choices are saved', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page];
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentContentsScreen(
            document: store.documents.first,
            store: store,
            speechService: FakeSpeechService(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> open() async {
        await tester.tap(find.byTooltip('İçerik seçenekleri'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sesli okumada atlanacaklar'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('4 yeni'), findsOneWidget);
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(store.decisions.where((d) => d.kind == 'footnote'), hasLength(4));
      expect(store.decisions.every((d) => !d.excluded), isTrue);
      await open();
      expect(find.text('4 yeni'), findsNothing);
      expect(find.text('Yeni'), findsNothing);
    });

    testWidgets('new labels survive cancel and save failure until saved', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final candidates =
          analyzeRepeatedHeaders(pages: [page], savedDecisions: const [])
              .candidates
              .where((candidate) => candidate.decision.kind == 'footnote')
              .toList();
      expect(candidates, hasLength(4));
      final first = candidates.first.decision;
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page]
        ..decisions = [
          HeaderDecision(
            key: first.key,
            kind: first.kind,
            label: first.label,
            excluded: true,
          ),
          candidates[1].decision,
        ];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('İncele'));
      await tester.pumpAndSettle();
      expect(find.text('2 yeni'), findsOneWidget);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(store.decisions, hasLength(2));
      expect(speech.isSpeaking, isTrue);
      await _openExclusions(tester);
      expect(find.text('2 yeni'), findsOneWidget);
      store.saveDecisionsError = StateError('disk');
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sesli okuma seçimleri işlenemedi. Tekrar deneyebilirsin.'),
        findsOneWidget,
      );
      expect(store.decisions, hasLength(2));
      expect(store.decisions.first.excluded, isTrue);
      expect(store.decisions[1].excluded, isFalse);
      expect(speech.isSpeaking, isTrue);
      await _openExclusions(tester);
      expect(find.text('2 yeni'), findsOneWidget);
      store.saveDecisionsError = null;
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(store.decisions, hasLength(4));
      expect(
        store.decisions.firstWhere((d) => d.key == first.key).excluded,
        isTrue,
      );
      expect(
        store.decisions
            .firstWhere((d) => d.key == candidates[1].decision.key)
            .excluded,
        isFalse,
      );
      expect(speech.isSpeaking, isTrue);
      await _openExclusions(tester);
      expect(find.text('2 yeni'), findsNothing);
      expect(find.text('Yeni'), findsNothing);
    });

    testWidgets('candidate notice is removed when returning to the page list', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page];
      final speech = FakeSpeechService();
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentContentsScreen(
            document: store.documents.first,
            store: store,
            speechService: speech,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sayfa 1'));
      await tester.pumpAndSettle();
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Sayfa 1'), findsOneWidget);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(find.text('İncele'), findsNothing);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('page changes discard the old notice without reviewing it', (
      tester,
    ) async {
      final first = realFootnotePage(10, id: 701, position: 0);
      const second = DocumentPage(
        id: 702,
        documentId: 7,
        position: 1,
        text: 'Başka sayfa.',
      );
      final store = FakeDocumentStore([_doc(text: first.text)])
        ..pagesOverride = [first, second];
      final speech = FakeSpeechService();
      await _show(
        tester,
        store,
        speech,
        pageId: 701,
        pageNumber: 1,
        disableAnimations: true,
      );
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(find.text('İncele'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('previous-page')));
      await tester.pumpAndSettle();
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('late candidate analysis cannot notify after leaving', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page]
        ..headerDecisionsGate = Completer<void>();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('aç'), findsOneWidget);
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(speech.spoken, isEmpty);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('a covered route cannot show a late analysis', (tester) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page]
        ..headerDecisionsGate = Completer<void>();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      final navigator = Navigator.of(
        tester.element(find.byType(SavedDocumentScreen)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Başka ekran')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Başka ekran'), findsOneWidget);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(speech.spoken, isEmpty);
      navigator.pop();
      await tester.pumpAndSettle();
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
    });

    testWidgets('returning before analysis completes does not revive it', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page]
        ..headerDecisionsGate = Completer<void>();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      final navigator = Navigator.of(
        tester.element(find.byType(SavedDocumentScreen)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Başka ekran')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(speech.spoken, isEmpty);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
    });

    testWidgets('editing replaces the reader without carrying its notice', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      await _enterEdit(tester);
      expect(find.byKey(const ValueKey('document-text')), findsOneWidget);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      expect(find.text('İncele'), findsNothing);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('covering the reader removes its notice without reviewing it', (
      tester,
    ) async {
      final page = realFootnotePage(10, id: 701, position: 0);
      final store = FakeDocumentStore([_doc(text: page.text)])
        ..pagesOverride = [page];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      final navigator = Navigator.of(
        tester.element(find.byType(SavedDocumentScreen)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Başka ekran')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Atlanabilecek öğeler bulundu'), findsNothing);
      await _stopReading(tester);
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('leaving during review loading does not mark candidates seen', (
      tester,
    ) async {
      final first = realFootnotePage(10, id: 701, position: 0);
      const second = DocumentPage(
        id: 702,
        documentId: 7,
        position: 1,
        text: 'Başka sayfa.',
      );
      final store = FakeDocumentStore([_doc(text: first.text)])
        ..pagesOverride = [first, second];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      store.headerDecisionsGate = Completer<void>();
      await tester.tap(find.text('İncele'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('previous-page')));
      await tester.pumpAndSettle();
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await _startReading(tester);
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('a stale action cannot open review on another page', (
      tester,
    ) async {
      final first = realFootnotePage(10, id: 701, position: 0);
      final second = realFootnotePage(1, id: 702, position: 1);
      final store = FakeDocumentStore([_doc(text: first.text)])
        ..pagesOverride = [first, second];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 701, disableAnimations: true);
      await _startReading(tester);
      final oldAction = tester
          .widget<SnackBarAction>(find.byType(SnackBarAction))
          .onPressed;
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      await _startReading(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      oldAction();
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('İncele'));
      await tester.pumpAndSettle();
      expect(find.text('Dipnotlar'), findsOneWidget);
      expect(speech.isSpeaking, isTrue);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('page changes do not clear a different error message', (
      tester,
    ) async {
      final first = realFootnotePage(10, id: 701, position: 0);
      const second = DocumentPage(
        id: 702,
        documentId: 7,
        position: 1,
        text: 'Başka sayfa.',
      );
      final store = FakeDocumentStore([_doc(text: first.text)])
        ..pagesOverride = [first, second];
      await _show(
        tester,
        store,
        FakeSpeechService(),
        pageId: 701,
        disableAnimations: true,
      );
      await _startReading(tester);
      store.pagesError = StateError('disk');
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      expect(
        find.text('Sayfa açılamadı. Mevcut sayfa korundu.'),
        findsOneWidget,
      );
      store.pagesError = null;
      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      expect(find.text('Sayfa 2 / 2'), findsOneWidget);
      expect(
        find.text('Sayfa açılamadı. Mevcut sayfa korundu.'),
        findsOneWidget,
      );
    });

    testWidgets('a new number in a reviewed group is not silently selected', (
      tester,
    ) async {
      final pages = [
        _pageWithNumber(701, 0, '75'),
        _pageWithNumber(702, 1, '77'),
      ];
      final group =
          analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: const [],
          ).candidates.singleWhere(
            (candidate) => candidate.decision.kind == 'page_number',
          );
      final oldNumber = group.occurrences.singleWhere((o) => o.pageId == 701);
      final store = FakeDocumentStore([_doc(text: pages.last.text)])
        ..pagesOverride = pages
        ..decisions = [
          group.decision,
          HeaderDecision(
            key: pageNumberItemKey(oldNumber),
            kind: 'page_number',
            label: 'Sayfa numarası: 75',
            excluded: true,
          ),
        ];
      final speech = FakeSpeechService();
      await _show(tester, store, speech, pageId: 702, pageNumber: 2);
      await _startReading(tester);
      expect(speech.spoken.first, contains('77'));
      expect(find.text('Atlanabilecek öğeler bulundu'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('İncele'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('page-numbers-all')),
            )
            .value,
        isNull,
      );
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets(
      'manages the document without interrupting the current reading',
      (tester) async {
        final pages = [_pageWithHeader(701, 0), _pageWithHeader(702, 1)];
        final store = FakeDocumentStore([_doc(text: pages.first.text)])
          ..pagesOverride = pages;
        store.decisions = analyzeRepeatedHeaders(
          pages: pages,
          savedDecisions: const [],
        ).decisions;
        final speech = FakeSpeechService();
        await _show(
          tester,
          store,
          speech,
          pageId: 701,
          pageNumber: 1,
          disableAnimations: true,
        );
        await _startReading(tester);
        expect(speech.spoken.first, contains('Kitap Başlığı'));
        final stops = speech.stopCalls;

        await _openExclusions(tester);
        expect(find.text('Sayfalar: 1, 2'), findsOneWidget);
        await tester.tap(find.text('Kitap Başlığı').last);
        await tester.pump();
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(store.saveDecisionsCalls, 0);
        expect(speech.stopCalls, stops);
        expect(speech.isSpeaking, isTrue);

        await _openExclusions(tester);
        await tester.tap(find.text('Kitap Başlığı').last);
        await tester.pump();
        await tester.tap(find.text('Kaydet'));
        await tester.pumpAndSettle();
        expect(
          store.decisions.any((d) => d.kind == 'header' && d.excluded),
          isTrue,
        );
        expect(speech.stopCalls, stops);
        expect(speech.isSpeaking, isTrue);
        expect(
          find.text(
            'Seçimler kaydedildi. Sonraki okuma başlatıldığında uygulanacak.',
          ),
          findsOneWidget,
        );
        await _openExclusions(tester);
        final headerTile = tester.widget<CheckboxListTile>(
          find.ancestor(
            of: find.text('Kitap Başlığı').last,
            matching: find.byType(CheckboxListTile),
          ),
        );
        expect(headerTile.value, isTrue);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        await _stopReading(tester);
        await _startReading(tester);
        expect(speech.spoken.last, isNot(contains('Kitap Başlığı')));
        expect(speech.spoken.last, contains('Gövde metni'));
      },
    );

    testWidgets('blocks duplicate opens and ignores results after disposal', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc()])
        ..headerDecisionsGate = Completer<void>();
      await _show(tester, store, FakeSpeechService(), pageId: 700);
      await tester.tap(find.byTooltip('Okuma seçenekleri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sesli okumada atlanacaklar'));
      await tester.pumpAndSettle();
      expect(store.headerDecisionsCalls, 1);
      await tester.tap(find.byTooltip('Okuma seçenekleri'));
      await tester.pumpAndSettle();
      final item = tester.widget<PopupMenuItem<String>>(
        find.ancestor(
          of: find.text('Sesli okumada atlanacaklar'),
          matching: find.byType(PopupMenuItem<String>),
        ),
      );
      expect(item.enabled, isFalse);
      await tester.pumpWidget(const SizedBox());
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(store.saveDecisionsCalls, 0);
    });

    testWidgets('ignores a save completion after disposal', (tester) async {
      final store = FakeDocumentStore([_doc()])
        ..saveDecisionsGate = Completer<void>();
      await _show(tester, store, FakeSpeechService(), pageId: 700);
      await _openExclusions(tester);
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(store.saveDecisionsCalls, 1);
      await tester.tap(find.byTooltip('Okuma seçenekleri'));
      await tester.pumpAndSettle();
      final item = tester.widget<PopupMenuItem<String>>(
        find.ancestor(
          of: find.text('Sesli okumada atlanacaklar'),
          matching: find.byType(PopupMenuItem<String>),
        ),
      );
      expect(item.enabled, isFalse);
      await tester.pumpWidget(const SizedBox());
      store.saveDecisionsGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('pending listening start', () {
    FakeDocumentStore blockedStore({bool twoPages = false}) {
      final store = FakeDocumentStore([_doc()])
        ..headerDecisionsGate = Completer<void>();
      if (twoPages) {
        store.pagesOverride = const [
          DocumentPage(id: 701, documentId: 7, position: 0, text: _initialText),
          DocumentPage(id: 702, documentId: 7, position: 1, text: _initialText),
        ];
      }
      return store;
    }

    testWidgets('stop cancels a start waiting for saved decisions', (
      tester,
    ) async {
      final store = blockedStore();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, disableAnimations: true);
      await tester.tap(_button('Sesli oku'));
      await tester.pump();
      expect(store.headerDecisionsCalls, 1);

      await _openPlaybackMenu(tester);
      await tester.tap(find.text('Durdur'));
      await tester.pumpAndSettle();
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();

      expect(speech.spoken, isEmpty);
    });

    testWidgets('a rapid repeated start tap invalidates the first request', (
      tester,
    ) async {
      final store = blockedStore();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, disableAnimations: true);

      await tester.tap(_button('Sesli oku'));
      await tester.tap(_button('Sesli oku'));
      await tester.pumpAndSettle();
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();

      expect(speech.spoken, isEmpty);
    });

    testWidgets('entering edit mode cancels a pending start', (tester) async {
      final store = blockedStore();
      final speech = FakeSpeechService();
      await _show(tester, store, speech, disableAnimations: true);
      await tester.tap(_button('Sesli oku'));
      await tester.pump();

      await _enterEdit(tester);
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();

      expect(_textField, findsOneWidget);
      expect(speech.spoken, isEmpty);
    });

    testWidgets('page identity cancels a pending start for identical text', (
      tester,
    ) async {
      final store = blockedStore(twoPages: true);
      final speech = FakeSpeechService();
      await _show(
        tester,
        store,
        speech,
        pageId: 701,
        pageNumber: 1,
        disableAnimations: true,
      );
      await tester.tap(_button('Sesli oku'));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('next-page')));
      await tester.pumpAndSettle();
      expect(find.text('Sayfa 2 / 2'), findsOneWidget);
      store.headerDecisionsGate!.complete();
      await tester.pumpAndSettle();

      expect(speech.spoken, isEmpty);
    });
  });

  group('reading mode', () {
    testWidgets('opens in reading mode with the saved text', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());

      expect(find.text(_initialText), findsOneWidget);
      expect(_titleField, findsNothing);
      expect(_panel, findsOneWidget);
    });

    testWidgets('uses start alignment for book and other categories', (
      tester,
    ) async {
      final book = FakeDocumentStore([_doc(category: DocumentCategory.book)]);
      await _show(tester, book, FakeSpeechService());
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('saved-reading-text')))
            .textAlign,
        TextAlign.start,
      );

      await tester.pumpWidget(const SizedBox());
      final note = FakeDocumentStore([_doc()]);
      await _show(tester, note, FakeSpeechService());
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('saved-reading-text')))
            .textAlign,
        TextAlign.start,
      );
    });

    testWidgets('reads the displayed saved text with the shared controls', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);

      await _startReading(tester);
      expect(speech.spoken.first, contains('Birinci cümle.'));
      await _openPlaybackMenu(tester);
      expect(find.text('Cümle 1 / 3'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(_button('Duraklat'));
      await tester.pump();
      await tester.pump();
      expect(_button('Devam et'), findsOneWidget);

      await tester.tap(_button('Sonraki cümle'));
      await tester.pump();
      expect(speech.spoken, hasLength(1));
      await _openPlaybackMenu(tester);
      expect(find.text('Cümle 2 / 3'), findsNothing);
    });

    testWidgets('panel hides status messages but reports speech errors', (
      tester,
    ) async {
      final speech = FakeSpeechService()..prepareGate = Completer<void>();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);
      expect(find.text('Okuma hazırlanıyor…'), findsNothing);
      speech.prepareGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Okunuyor…'), findsNothing);
      await tester.tap(_button('Duraklat'));
      await tester.pumpAndSettle();
      expect(find.text('Duraklatıldı.'), findsNothing);
      await tester.tap(_button('Devam et'));
      await tester.pumpAndSettle();
      speech.failCurrent();
      await tester.pump();
      await tester.pump();
      expect(
        find.text(
          'Sesli okuma sırasında bir hata oluştu. Tekrar deneyebilirsin.',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _panel,
          matching: find.text(
            'Sesli okuma sırasında bir hata oluştu. Tekrar deneyebilirsin.',
          ),
        ),
        findsNothing,
      );
    });
  });

  group('listening and editing', () {
    for (final initiallyPaused in [false, true]) {
      testWidgets(
        'discarding editing preserves ${initiallyPaused ? 'paused' : 'active'} position',
        (tester) async {
          final speech = FakeSpeechService();
          await _show(tester, FakeDocumentStore([_doc()]), speech);
          await _startReading(tester);
          await tester.tap(_button('Sonraki cümle'));
          await tester.pumpAndSettle();
          expect(speech.spoken.last, 'İkinci cümle. ');
          if (initiallyPaused) {
            await tester.tap(_button('Duraklat'));
            await tester.pumpAndSettle();
          }
          await _enterEdit(tester);
          expect(speech.isSpeaking, isFalse);
          await _type(tester, _textField, 'Değişiklik.');
          await tester.tap(find.text('Düzenlemekten vazgeç'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Kaydetmeden vazgeç'));
          await tester.pumpAndSettle();
          expect(find.text(_initialText), findsOneWidget);
          expect(_button('Devam et'), findsOneWidget);
          expect(speech.isSpeaking, isFalse);
          await tester.tap(_button('Devam et'));
          await tester.pumpAndSettle();
          expect(speech.spoken.last, 'İkinci cümle. ');
        },
      );
    }

    testWidgets('a changed saved text ends the paused old session', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);
      await tester.tap(_button('Sonraki cümle'));
      await tester.pumpAndSettle();
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni metin. Başka cümle.');
      await _tapSave(tester);
      await tester.pumpAndSettle();
      expect(_button('Devam et'), findsNothing);
      expect(_button('Sesli oku'), findsOneWidget);
      await _startReading(tester);
      expect(speech.spoken.last, 'Yeni metin. ');
    });

    testWidgets('pause failure does not open editing', (tester) async {
      final speech = FakeSpeechService(stopError: StateError('stop'));
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);
      await _enterEdit(tester);
      expect(_textField, findsNothing);
      expect(find.textContaining('Okuma durdurulamadı.'), findsOneWidget);
    });

    testWidgets('failed save preserves the paused session and draft', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      final store = FakeDocumentStore([_doc()])
        ..updateError = Exception('disk');
      await _show(tester, store, speech);
      await _startReading(tester);
      await tester.tap(_button('Sonraki cümle'));
      await tester.pumpAndSettle();
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni metin.');
      await _tapSave(tester);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        'Yeni metin.',
      );
      expect(store.documents.single.text, _initialText);
      await tester.tap(find.text('Düzenlemekten vazgeç'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydetmeden vazgeç'));
      await tester.pumpAndSettle();
      await tester.tap(_button('Devam et'));
      await tester.pumpAndSettle();
      expect(speech.spoken.last, 'İkinci cümle. ');
    });

    testWidgets('edit mode hides the panel and shows the form', (tester) async {
      await _show(tester, FakeDocumentStore([_doc()]), FakeSpeechService());
      await _enterEdit(tester);

      expect(_panel, findsNothing);
      expect(_titleField, findsNothing);
      expect(_textField, findsOneWidget);
      expect(
        find.byType(DropdownButtonFormField<DocumentCategory>),
        findsNothing,
      );
      expect(find.byType(TextFormField), findsOneWidget);
      final field = tester.widget<TextField>(
        find.descendant(of: _textField, matching: find.byType(TextField)),
      );
      expect(field.textAlign, TextAlign.start);
    });

    testWidgets('a stopped session does not carry its position to new text', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);

      await _startReading(tester);
      await tester.tap(_button('Sonraki cümle'));
      await tester.pump();
      await _stopReading(tester);
      await tester.pump();
      await tester.pump();

      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni metin. Başka cümle.');
      await _tapSave(tester);
      await tester.pumpAndSettle();

      await _startReading(tester);
      expect(speech.spoken.last, contains('Yeni metin.'));
      await _openPlaybackMenu(tester);
      expect(find.text('Cümle 1 / 2'), findsNothing);
    });
  });

  group('saving', () {
    testWidgets('clearing only changes the draft and keeps validation', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await tester.tap(find.text('Temizle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        _initialText,
      );
      await tester.tap(_textField);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Temizle'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Temizle'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        isEmpty,
      );
      expect(find.text('Temizle'), findsNothing);
      expect(store.documents.single.text, _initialText);
      expect(store.updates, isEmpty);
      expect(tester.testTextInput.isVisible, isFalse);
      await _tapSave(tester);
      expect(find.text('Metin boş olamaz.'), findsOneWidget);
      expect(store.updates, isEmpty);
      await tester.tap(find.text('Düzenlemekten vazgeç'));
      await tester.pumpAndSettle();
      expect(find.text(_discardTitle), findsOneWidget);
      await tester.tap(find.text('Düzenlemeye devam et'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        isEmpty,
      );
      expect(store.documents.single.text, _initialText);
    });

    testWidgets('updates page text without changing content details', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc(), _doc(id: 8, title: 'Diğer')]);
      var updated = 0;
      final speech = FakeSpeechService();
      await _show(tester, store, speech, onUpdated: () => updated++);
      await _enterEdit(tester);

      await _type(tester, _textField, 'Yeni metin.\n\nİkinci paragraf.');

      await _tapSave(tester);
      await tester.pumpAndSettle();

      expect(store.updates, hasLength(1));
      expect(store.updates.single.id, 7);
      expect(store.updates.single.title, 'Başlık');
      expect(store.updates.single.category, DocumentCategory.note);
      expect(store.updates.single.text, 'Yeni metin.\n\nİkinci paragraf.');
      expect(store.documents, hasLength(2));
      expect(store.documents.first.createdAt, _created);
      expect(updated, 1);

      expect(_titleField, findsNothing);
      expect(find.text('Başlık'), findsOneWidget);
      expect(find.text('Kayıt güncellendi.'), findsOneWidget);

      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('saved-reading-text')))
            .textAlign,
        TextAlign.start,
      );
      await _startReading(tester);
      expect(speech.spoken.first, contains('Yeni metin.'));
    });

    testWidgets('rejects whitespace-only page text', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);

      await _type(tester, _textField, ' \n  ');
      await _tapSave(tester);
      expect(find.text('Metin boş olamaz.'), findsOneWidget);

      expect(store.updates, isEmpty);
      expect(_titleField, findsNothing);
    });

    testWidgets('does not update when nothing changed', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      var updated = 0;
      await _show(
        tester,
        store,
        FakeSpeechService(),
        onUpdated: () => updated++,
      );
      await _enterEdit(tester);
      await _tapSave(tester);
      await tester.pumpAndSettle();

      expect(store.updates, isEmpty);
      expect(updated, 0);
      expect(_titleField, findsNothing);
      expect(find.text('Kayıt güncellendi.'), findsNothing);
    });

    testWidgets('a missing record is not reported as success', (tester) async {
      final store = FakeDocumentStore([_doc()])..updateResult = false;
      var updated = 0;
      await _show(
        tester,
        store,
        FakeSpeechService(),
        onUpdated: () => updated++,
      );
      await _enterEdit(tester);
      await _type(tester, _textField, 'Değişen metin.');
      await _tapSave(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Kayıt bulunamadı'), findsOneWidget);
      expect(find.text('Kayıt güncellendi.'), findsNothing);
      expect(updated, 0);
      expect(find.text('Değişen metin.'), findsOneWidget);
      expect(_textField, findsOneWidget);
    });

    testWidgets('keeps edits on error and succeeds on retry', (tester) async {
      final store = FakeDocumentStore([_doc()])
        ..updateError = Exception('disk');
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Korunan metin.');
      await _tapSave(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Kayıt güncellenemedi'), findsOneWidget);
      expect(find.text('Korunan metin.'), findsOneWidget);
      expect(_button('Kaydet'), findsOneWidget);

      store.updateError = null;
      await _tapSave(tester);
      await tester.pumpAndSettle();

      expect(store.updates, hasLength(2));
      expect(_titleField, findsNothing);
      expect(find.text('Kayıt güncellendi.'), findsOneWidget);
    });

    testWidgets('blocks double save and leaving while saving', (tester) async {
      final store = FakeDocumentStore([_doc()])..updateGate = Completer();
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni.');

      await _tapSave(tester);
      expect(
        tester.widget<ButtonStyleButton>(_button('Kaydediliyor…')).onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(store.updates, hasLength(1));
      expect(find.text(_discardTitle), findsNothing);
      expect(_textField, findsOneWidget);

      store.updateGate!.complete();
      await tester.pumpAndSettle();
      expect(store.updates, hasLength(1));
      expect(_titleField, findsNothing);
    });

    testWidgets('a result arriving after dispose is ignored', (tester) async {
      final store = FakeDocumentStore([_doc()])..updateGate = Completer();
      var updated = 0;
      await _show(
        tester,
        store,
        FakeSpeechService(),
        onUpdated: () => updated++,
      );
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni.');
      await _tapSave(tester);

      await tester.pumpWidget(const SizedBox());
      store.updateGate!.complete();
      await tester.pump();

      expect(updated, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('leaving with unsaved changes', () {
    testWidgets('system back without changes leaves directly', (tester) async {
      await _show(tester, FakeDocumentStore([_doc()]), FakeSpeechService());
      await _enterEdit(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SavedDocumentScreen), findsNothing);
    });

    testWidgets('continue editing preserves the draft', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yarım kalan.');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(_discardTitle), findsOneWidget);
      await tester.tap(find.text('Düzenlemeye devam et'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        'Yarım kalan.',
      );
      expect(store.updates, isEmpty);
    });

    testWidgets('discard exits without updating', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yarım kalan.');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydetmeden çık'));
      await tester.pumpAndSettle();
      expect(find.byType(SavedDocumentScreen), findsNothing);
      expect(store.updates, isEmpty);
      expect(store.documents.single.text, _initialText);
    });

    testWidgets('save and exit updates before leaving', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yeni kayıt metni.');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve çık'));
      await tester.pumpAndSettle();
      expect(store.updates, hasLength(1));
      expect(store.documents.single.text, 'Yeni kayıt metni.');
      expect(find.byType(SavedDocumentScreen), findsNothing);
    });

    testWidgets('save and exit failure keeps the draft', (tester) async {
      final store = FakeDocumentStore([_doc()])
        ..updateError = Exception('disk');
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Korunan taslak.');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve çık'));
      await tester.pumpAndSettle();
      expect(find.byType(SavedDocumentScreen), findsOneWidget);
      expect(find.textContaining('Kayıt güncellenemedi'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        'Korunan taslak.',
      );
      store.updateError = null;
      await _tapSave(tester);
      await tester.pumpAndSettle();
      expect(store.documents.single.text, 'Korunan taslak.');
    });

    testWidgets('save and exit validates before leaving', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(tester, store, FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, ' ');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve çık'));
      await tester.pumpAndSettle();
      expect(find.text('Metin boş olamaz.'), findsOneWidget);
      expect(find.byType(SavedDocumentScreen), findsOneWidget);
      expect(store.updates, isEmpty);
    });

    testWidgets('repeated back presses leave one confirmation open', (
      tester,
    ) async {
      await _show(tester, FakeDocumentStore([_doc()]), FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Yarım kalan.');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(_discardTitle), findsOneWidget);
      await tester.tap(find.text('Düzenlemeye devam et'));
      await tester.pumpAndSettle();
    });

    testWidgets('app bar back uses the same confirmation', (tester) async {
      await _show(tester, FakeDocumentStore([_doc()]), FakeSpeechService());
      await _enterEdit(tester);
      await _type(tester, _textField, 'Taslak.');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(_discardTitle), findsOneWidget);
      await tester.tap(find.text('Düzenlemeye devam et'));
      await tester.pumpAndSettle();
    });

    testWidgets('normal back waits for speech stop before leaving', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SavedDocumentScreen), findsNothing);
      expect(speech.isSpeaking, isFalse);
      expect(speech.disposed, isFalse);
    });
  });

  group('lifecycle', () {
    testWidgets('background stops reading; inactive does not', (tester) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);
      expect(speech.isSpeaking, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(speech.stopCalls, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();
      expect(speech.isSpeaking, isFalse);
      expect(speech.stopCalls, greaterThan(0));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('leaving the screen stops reading; injected service is kept', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(speech.isSpeaking, isFalse);
      expect(speech.disposed, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a late speech result after dispose changes nothing', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(tester, FakeDocumentStore([_doc()]), speech);
      await _startReading(tester);

      await tester.pumpWidget(const SizedBox());
      speech.finishCurrent();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('layout', () {
    testWidgets('rotation preserves speaking and paused sessions', (
      tester,
    ) async {
      final speech = FakeSpeechService();
      await _show(
        tester,
        FakeDocumentStore([_doc()]),
        speech,
        size: const Size(400, 800),
      );
      await _startReading(tester);
      expect(speech.spoken, hasLength(1));
      tester.view.physicalSize = const Size(800, 400);
      await tester.pumpAndSettle();
      expect(speech.spoken, hasLength(1));
      expect(find.byTooltip('Duraklat'), findsOneWidget);
      await tester.tap(find.byTooltip('Duraklat'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Devam et'), findsOneWidget);
      await tester.tap(find.byTooltip('Devam et'));
      await tester.pumpAndSettle();
      expect(speech.spoken, hasLength(2));
      expect(speech.spoken.last, speech.spoken.first);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clear action fits narrow screen with large text', (
      tester,
    ) async {
      await _show(
        tester,
        FakeDocumentStore([_doc()]),
        FakeSpeechService(),
        size: const Size(320, 800),
        textScale: 2,
      );
      await _enterEdit(tester);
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
      expect(
        tester.widget<TextFormField>(_textField).controller!.text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow screen and large text do not overflow', (tester) async {
      final store = FakeDocumentStore([_doc()]);
      await _show(
        tester,
        store,
        FakeSpeechService(),
        size: const Size(320, 560),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);

      expect(find.byTooltip('Önceki cümle'), findsOneWidget);
      expect(find.byTooltip('Sonraki cümle'), findsOneWidget);
      await _openPlaybackMenu(tester);
      expect(find.text('Durdur'), findsOneWidget);
      expect(find.text('Başa dön'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await _enterEdit(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      await tester.ensureVisible(_button('Kaydet'));
      await tester.pumpAndSettle();
      expect(_button('Kaydet').hitTestable(), findsOneWidget);
    });
  });

  group('library', () {
    Future<void> openLibrary(
      WidgetTester tester,
      FakeDocumentStore store,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(store: store, speechService: FakeSpeechService()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openFirstPage(WidgetTester tester, String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sayfa 1'));
      await tester.pumpAndSettle();
    }

    Future<void> backToLibrary(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('refreshes after an update, not after a plain visit', (
      tester,
    ) async {
      final store = FakeDocumentStore([_doc()]);
      await openLibrary(tester, store);
      expect(store.listCalls, 1);
      await openFirstPage(tester, 'Başlık');
      await backToLibrary(tester);
      expect(store.listCalls, 1);
      await openFirstPage(tester, 'Başlık');
      await _enterEdit(tester);
      await _type(tester, _textField, 'Güncel metin.');
      await _tapSave(tester);
      await tester.pumpAndSettle();
      await backToLibrary(tester);
      expect(store.listCalls, 2);
      expect(find.text('Başlık'), findsOneWidget);
      expect(store.documents.single.text, 'Güncel metin.');
    });

    testWidgets('a failed update does not refresh the list', (tester) async {
      final store = FakeDocumentStore([_doc()])..updateResult = false;
      await openLibrary(tester, store);
      await openFirstPage(tester, 'Başlık');
      await _enterEdit(tester);
      await _type(tester, _textField, 'Başka.');
      await _tapSave(tester);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydetmeden çık'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(store.listCalls, 1);
    });
  });
}
