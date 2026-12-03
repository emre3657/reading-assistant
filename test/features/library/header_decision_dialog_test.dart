import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';
import 'package:reading_assistant/features/library/presentation/header_decision_dialog.dart';
import 'package:reading_assistant/features/listening/services/sentence_splitter.dart';

void main() {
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
}
