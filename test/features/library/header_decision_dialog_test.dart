import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';
import 'package:reading_assistant/features/library/presentation/header_decision_dialog.dart';
import 'package:reading_assistant/features/listening/services/sentence_splitter.dart';

void main() {
  testWidgets('only headers without a saved decision are marked new', (
    tester,
  ) async {
    HeaderCandidate header(String key, String label) => HeaderCandidate(
      decision: HeaderDecision(
        key: key,
        kind: 'header',
        label: label,
        excluded: false,
      ),
      occurrences: const [],
    );
    final old = header('header:old', 'Eski başlık');
    final fresh = header('header:new', 'Yeni başlık');
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HeaderDecisionDialog(
            candidates: [old, fresh],
            decisions: [old.decision],
          ),
        ),
      ),
    );
    final oldTile = find.ancestor(
      of: find.text('Eski başlık'),
      matching: find.byType(CheckboxListTile),
    );
    final newTile = find.ancestor(
      of: find.text('Yeni başlık'),
      matching: find.byType(CheckboxListTile),
    );
    expect(
      find.descendant(of: oldTile, matching: find.text('Yeni')),
      findsNothing,
    );
    expect(
      find.descendant(of: newTile, matching: find.text('Yeni')),
      findsOneWidget,
    );
    expect(tester.widget<CheckboxListTile>(oldTile).value, isFalse);
    expect(tester.widget<CheckboxListTile>(newTile).value, isFalse);
    expect(
      tester.getSemantics(newTile).label,
      contains('Yeni, henüz karar verilmedi'),
    );
    await tester.tap(find.text('Yeni başlık'));
    await tester.pump();
    expect(
      find.descendant(of: newTile, matching: find.text('Yeni')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('separates header and number choices and leaves new ones off', (
    tester,
  ) async {
    const header = HeaderCandidate(
      decision: HeaderDecision(
        key: 'header:example',
        kind: 'header',
        label: 'Üst bilgi',
        excluded: false,
      ),
      occurrences: [
        HeaderOccurrence(
          pageId: 1,
          pageNumber: 1,
          text: 'Üst bilgi',
          centerX: 0.5,
          centerY: 0.05,
          range: SentenceSpan(0, 9),
        ),
      ],
    );
    const number = HeaderCandidate(
      decision: HeaderDecision(
        key: 'number:example',
        kind: 'page_number',
        label: 'Sayfa numaraları: 203',
        excluded: false,
      ),
      occurrences: [
        HeaderOccurrence(
          pageId: 1,
          pageNumber: 1,
          text: '203',
          centerX: 0.9,
          centerY: 0.05,
          range: SentenceSpan(10, 13),
        ),
      ],
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HeaderDecisionDialog(
            candidates: [header, number],
            decisions: [],
          ),
        ),
      ),
    );
    expect(find.text('Üst başlıklar'), findsOneWidget);
    expect(find.text('Sayfa numaraları'), findsOneWidget);
    expect(
      find.text('Bulunan sayfa numaralarını sesli okumada atla'),
      findsOneWidget,
    );
    expect(find.text('Bulunanları incele'), findsOneWidget);
    expect(find.textContaining('Sayfalar:'), findsOneWidget, reason: 'header');
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .every((checkbox) => checkbox.value == false),
      isTrue,
    );
  });

  group('page number choices', () {
    HeaderCandidate numbers() => HeaderCandidate(
      decision: const HeaderDecision(
        key: 'page-number-layout:top:2:abc',
        kind: 'page_number',
        label: 'Sayfa numaraları: 74, 76, 75',
        excluded: false,
      ),
      occurrences: [
        for (final (id, page, text) in [
          (7, 3, '76'),
          (5, 1, '74'),
          (6, 2, '75'),
        ])
          HeaderOccurrence(
            pageId: id,
            pageNumber: page,
            text: text,
            centerX: 0.3,
            centerY: 0.05,
            range: SentenceSpan(0, 2),
          ),
      ],
    );

    Future<List<HeaderDecision>?> open(
      WidgetTester tester, {
      List<HeaderDecision> decisions = const [],
    }) async {
      List<HeaderDecision>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<List<HeaderDecision>>(
                  context: context,
                  builder: (_) => HeaderDecisionDialog(
                    candidates: [numbers()],
                    decisions: decisions,
                  ),
                );
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Aç'));
      await tester.pumpAndSettle();
      return result;
    }

    final all = find.byKey(const ValueKey('page-numbers-all'));
    bool? master(WidgetTester tester) =>
        tester.widget<CheckboxListTile>(all).value;
    Future<void> openReview(WidgetTester tester) async {
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
    }

    testWidgets('one main choice selects all, nothing is technical', (
      tester,
    ) async {
      await open(tester);
      expect(find.textContaining('top'), findsNothing);
      expect(find.textContaining('abc'), findsNothing);
      expect(find.textContaining('Sayfalar:'), findsNothing);
      expect(find.text('1. sayfa'), findsNothing, reason: 'review is closed');
      expect(master(tester), isFalse);

      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(master(tester), isTrue);
      await openReview(tester);
      expect(find.text('1. sayfa'), findsOneWidget);
      expect(find.text('Algılanan numara: 74'), findsOneWidget);
      expect(find.text('2. sayfa'), findsOneWidget);
      expect(find.text('3. sayfa'), findsOneWidget);

      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(master(tester), isFalse);
    });

    testWidgets('unchecking one number shows partial state and saves it', (
      tester,
    ) async {
      List<HeaderDecision>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await showDialog<List<HeaderDecision>>(
                  context: context,
                  builder: (_) => HeaderDecisionDialog(
                    candidates: [numbers()],
                    decisions: const [],
                  ),
                );
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Aç'));
      await tester.pumpAndSettle();
      await tester.tap(all);
      await openReview(tester);
      await tester.tap(find.text('2. sayfa'));
      await tester.pumpAndSettle();
      expect(master(tester), isNull);

      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      expect(master(tester), isNull, reason: 'collapsing keeps the choice');
      await openReview(tester);
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .skip(1)
            .map((box) => box.value),
        [true, false, true],
      );

      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      final items = {
        for (final d in saved!.where(
          (d) => d.key.startsWith('page-number-item:'),
        ))
          d.label: d.excluded,
      };
      expect(items, {
        'Sayfa numarası: 74': true,
        'Sayfa numarası: 75': false,
        'Sayfa numarası: 76': true,
      });
      final group = saved!.singleWhere(
        (d) => d.key.startsWith('page-number-layout'),
      );
      expect(group.excluded, isFalse, reason: 'group is only a review marker');
    });

    testWidgets('reopens with the saved per-number choices', (tester) async {
      final candidate = numbers();
      HeaderDecision item(HeaderOccurrence o, bool excluded) => HeaderDecision(
        key: pageNumberItemKey(o),
        kind: 'page_number',
        label: 'Sayfa numarası: ${o.text}',
        excluded: excluded,
      );
      await open(
        tester,
        decisions: [
          candidate.decision,
          for (final o in candidate.occurrences) item(o, o.text != '75'),
        ],
      );
      expect(master(tester), isNull);
      await openReview(tester);
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .skip(1)
            .map((box) => box.value),
        [true, false, true],
      );
    });

    testWidgets('an older group approval preselects every number', (
      tester,
    ) async {
      await open(
        tester,
        decisions: const [
          HeaderDecision(
            key: 'page-number-layout:top:2:abc',
            kind: 'page_number',
            label: 'Sayfa numaraları: 74, 76, 75',
            excluded: true,
          ),
        ],
      );
      expect(master(tester), isTrue);
    });

    testWidgets('unreviewed numbers are counted once and shown individually', (
      tester,
    ) async {
      final candidate = numbers();
      final occurrences = candidate.occurrences;
      final decisions = [
        candidate.decision,
        for (final (index, occurrence) in occurrences.take(2).indexed)
          HeaderDecision(
            key: pageNumberItemKey(occurrence),
            kind: 'page_number',
            label: occurrence.text,
            excluded: index == 1,
          ),
      ];
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderDecisionDialog(
              candidates: [candidate, candidate],
              decisions: decisions,
            ),
          ),
        ),
      );
      final review = find.byKey(const ValueKey('page-numbers-review'));
      expect(
        find.descendant(of: review, matching: find.text('1 yeni')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('1 yeni aday')), findsOneWidget);
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      final newItem = find.ancestor(
        of: find.text('2. sayfa'),
        matching: find.byType(CheckboxListTile),
      );
      final oldItem = find.ancestor(
        of: find.text('3. sayfa'),
        matching: find.byType(CheckboxListTile),
      );
      expect(
        find.descendant(of: newItem, matching: find.text('Yeni')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: oldItem, matching: find.text('Yeni')),
        findsNothing,
      );
      expect(tester.widget<CheckboxListTile>(newItem).value, isFalse);
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      expect(find.text('1 yeni'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('older unselected group decision is not new', (tester) async {
      final candidate = HeaderCandidate(
        decision: const HeaderDecision(
          key: 'page-number:left:2',
          kind: 'page_number',
          label: 'Eski grup',
          excluded: false,
        ),
        occurrences: numbers().occurrences,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderDecisionDialog(
              candidates: [candidate],
              decisions: [candidate.decision],
            ),
          ),
        ),
      );
      expect(find.textContaining('yeni'), findsNothing);
      await openReview(tester);
      expect(find.text('Yeni'), findsNothing);
      expect(master(tester), isFalse);
    });

    testWidgets('a current group marker does not decide new number items', (
      tester,
    ) async {
      final candidate = numbers();
      await open(tester, decisions: [candidate.decision]);
      expect(find.text('3 yeni'), findsOneWidget);
      await openReview(tester);
      expect(find.text('Yeni'), findsNWidgets(3));
      expect(master(tester), isFalse);
    });

    testWidgets('stays usable with large text', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: MaterialApp(
            home: Scaffold(
              body: HeaderDecisionDialog(
                candidates: [numbers()],
                decisions: const [],
              ),
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Bulunanları incele'));
      await openReview(tester);
      await tester.ensureVisible(find.text('Algılanan numara: 76'));
      expect(find.text('Algılanan numara: 76'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
  testWidgets('confirms a candidate with a document-scoped decision', (
    tester,
  ) async {
    const candidate = HeaderCandidate(
      decision: HeaderDecision(
        key: 'header:booktitle',
        kind: 'header',
        label: 'Kitap başlığı',
        excluded: false,
      ),
      occurrences: [
        HeaderOccurrence(
          pageId: 1,
          pageNumber: 1,
          text: 'Kitap başlığı',
          centerX: 0.4,
          centerY: 0.05,
          range: SentenceSpan(0, 14),
        ),
        HeaderOccurrence(
          pageId: 2,
          pageNumber: 2,
          text: 'Kitap başlığı',
          centerX: 0.4,
          centerY: 0.05,
          range: SentenceSpan(0, 14),
        ),
      ],
    );
    List<HeaderDecision>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<List<HeaderDecision>>(
                context: context,
                builder: (_) => const HeaderDecisionDialog(
                  candidates: [candidate],
                  decisions: [],
                ),
              );
            },
            child: const Text('Aç'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    expect(find.text('Kitap başlığı'), findsOneWidget);
    expect(find.text('Sayfalar: 1, 2'), findsOneWidget);
    expect(
      find.text('Örnek: 1. sayfa: Kitap başlığı • 2. sayfa: Kitap başlığı'),
      findsOneWidget,
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(result, hasLength(1));
    expect(result!.single.key, candidate.decision.key);
    expect(result!.single.excluded, isTrue);
  });

  testWidgets('offers a way to revoke an unverified prior approval', (
    tester,
  ) async {
    const decision = HeaderDecision(
      key: 'header:old',
      kind: 'header',
      label: 'Eski üst bilgi',
      excluded: true,
    );
    List<HeaderDecision>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<List<HeaderDecision>>(
                context: context,
                builder: (_) => const HeaderDecisionDialog(
                  candidates: [],
                  decisions: [decision],
                  showUnverified: true,
                ),
              );
            },
            child: const Text('Aç'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    expect(find.text('Eski üst bilgi'), findsOneWidget);
    await tester.tap(find.byTooltip('Onayı geri al'));
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(result, [
      isA<HeaderDecision>().having((item) => item.excluded, 'excluded', false),
    ]);
  });

  group('footnote choices', () {
    HeaderCandidate note(int id, int page, int start, String text) =>
        HeaderCandidate(
          decision: HeaderDecision(
            key: 'footnote:$id:$start',
            kind: 'footnote',
            label: 'Dipnot: $text',
            excluded: false,
          ),
          occurrences: [
            HeaderOccurrence(
              pageId: id,
              pageNumber: page,
              text: text,
              centerX: 0.3,
              centerY: 0.95,
              range: SentenceSpan(start, start + text.length),
            ),
          ],
        );

    final candidates = [
      note(7, 3, 40, '7. Üçüncü sayfadaki not.'),
      note(5, 1, 10, '1. Birinci sayfadaki not.'),
      note(5, 1, 80, '2. İkinci not.'),
    ];

    Future<Future<List<HeaderDecision>?> Function()> open(
      WidgetTester tester, {
      List<HeaderDecision> decisions = const [],
    }) async {
      List<HeaderDecision>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<List<HeaderDecision>>(
                  context: context,
                  builder: (_) => HeaderDecisionDialog(
                    candidates: candidates,
                    decisions: decisions,
                  ),
                );
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      );
      return () async => result;
    }

    final all = find.byKey(const ValueKey('footnotes-all'));
    bool? master(WidgetTester tester) =>
        tester.widget<CheckboxListTile>(all).value;

    Future<void> show(WidgetTester tester) async {
      await tester.tap(find.text('Aç'));
      await tester.pumpAndSettle();
    }

    testWidgets('has its own card, starts unselected and is not a header', (
      tester,
    ) async {
      await open(tester);
      await show(tester);
      expect(find.text('Dipnotlar'), findsOneWidget);
      expect(
        find.text('Bulunan dipnotları sesli okumada atla'),
        findsOneWidget,
      );
      expect(find.text('Üst başlıklar'), findsNothing);
      expect(find.text('Sayfa numaraları'), findsNothing);
      expect(master(tester), isFalse);
      expect(find.text('1. sayfa'), findsNothing, reason: 'review is closed');
    });

    testWidgets('footnote count excludes saved unselected decisions', (
      tester,
    ) async {
      await open(tester, decisions: [candidates[0].decision]);
      await show(tester);
      final review = find.byKey(const ValueKey('footnotes-review'));
      expect(
        find.descendant(of: review, matching: find.text('2 yeni')),
        findsOneWidget,
      );
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      final oldNote = find.ancestor(
        of: find.text('7. Üçüncü sayfadaki not.'),
        matching: find.byType(CheckboxListTile),
      );
      expect(
        find.descendant(of: oldNote, matching: find.text('Yeni')),
        findsNothing,
      );
      expect(find.text('Yeni'), findsNWidgets(2));
      expect(master(tester), isFalse);
    });

    testWidgets('lists notes in page order and selects them all at once', (
      tester,
    ) async {
      final result = await open(tester);
      await show(tester);
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(master(tester), isTrue);
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      expect(find.text('1. sayfa'), findsNWidgets(2));
      expect(find.text('3. sayfa'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('1. Birinci sayfadaki not.')).dy,
        lessThan(tester.getTopLeft(find.text('2. İkinci not.')).dy),
      );
      expect(
        tester.getTopLeft(find.text('2. İkinci not.')).dy,
        lessThan(tester.getTopLeft(find.text('7. Üçüncü sayfadaki not.')).dy),
      );
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      final decisions = (await result())!;
      expect(decisions, hasLength(3));
      expect(
        decisions.every((d) => d.kind == 'footnote' && d.excluded),
        isTrue,
      );
    });

    testWidgets(
      'one note can be taken out and review does not change choices',
      (tester) async {
        final result = await open(tester);
        await show(tester);
        await tester.tap(all);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bulunanları incele'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('2. İkinci not.'));
        await tester.pumpAndSettle();
        expect(master(tester), isNull, reason: 'partial selection');
        await tester.tap(find.text('Bulunanları incele'));
        await tester.pumpAndSettle();
        expect(
          master(tester),
          isNull,
          reason: 'closing review changes nothing',
        );
        await tester.tap(find.text('Kaydet'));
        await tester.pumpAndSettle();
        final decisions = {
          for (final d in (await result())!) d.key: d.excluded,
        };
        expect(decisions, {
          'footnote:7:40': true,
          'footnote:5:10': true,
          'footnote:5:80': false,
        });
      },
    );

    testWidgets('an earlier approval is shown and can be undone per note', (
      tester,
    ) async {
      final result = await open(
        tester,
        decisions: const [
          HeaderDecision(
            key: 'footnote:5:10',
            kind: 'footnote',
            label: 'Dipnot: 1. Birinci sayfadaki not.',
            excluded: true,
          ),
        ],
      );
      await show(tester);
      expect(master(tester), isNull);
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1. Birinci sayfadaki not.'));
      await tester.pumpAndSettle();
      expect(master(tester), isFalse);
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect((await result())!.every((d) => !d.excluded), isTrue);
    });

    testWidgets('cancelling saves nothing', (tester) async {
      final result = await open(tester);
      await show(tester);
      await tester.tap(all);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(await result(), isNull);
    });

    testWidgets('saving only decides candidates presented in the dialog', (
      tester,
    ) async {
      List<HeaderDecision>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await showDialog<List<HeaderDecision>>(
                  context: context,
                  builder: (_) => HeaderDecisionDialog(
                    candidates: [candidates.first],
                    decisions: const [],
                  ),
                );
              },
              child: const Text('Aç'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Aç'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet'));
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      expect(saved!.single.excluded, isFalse);
      expect(undecidedExclusionKeys(candidates, saved!), {
        candidates[1].decision.key,
        candidates[2].decision.key,
      });
    });

    testWidgets('stays usable with large text on a narrow screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: MaterialApp(
            home: Scaffold(
              body: HeaderDecisionDialog(
                candidates: [
                  note(
                    5,
                    1,
                    10,
                    '1. Çok uzun bir kaynak açıklaması birden fazla satıra '
                    'yayılır ve büyük yazı boyutunda da taşmamalıdır.',
                  ),
                ],
                decisions: const [],
              ),
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Bulunanları incele'));
      await tester.tap(find.text('Bulunanları incele'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Çok uzun'));
      expect(find.textContaining('Çok uzun'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
