import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/footnote_detector.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';

import 'footnote_real_geometry.dart';
import 'footnote_test_support.dart';

List<DocumentPage> _allPages() => [
  for (var number = 1; number <= realFootnotePages.length; number++)
    realFootnotePage(number),
];

List<HeaderCandidate> _footnotes(HeaderAnalysis analysis) => [
  for (final candidate in analysis.candidates)
    if (candidate.decision.kind == 'footnote') candidate,
];

HeaderDecision _decision(HeaderCandidate candidate, {required bool excluded}) =>
    HeaderDecision(
      key: candidate.decision.key,
      kind: candidate.decision.kind,
      label: candidate.decision.label,
      excluded: excluded,
    );

void main() {
  test('every found footnote is its own undecided candidate', () {
    final analysis = analyzeRepeatedHeaders(
      pages: _allPages(),
      savedDecisions: const [],
    );
    final footnotes = _footnotes(analysis);
    expect(footnotes, hasLength(19));
    expect(footnotes.every((c) => !c.decision.excluded), isTrue);
    expect(footnotes.map((c) => c.decision.key).toSet(), hasLength(19));
    expect(
      analysis.decisions.where((d) => d.kind == 'footnote' && d.excluded),
      isEmpty,
      reason: 'nothing is skipped without approval',
    );
    for (final candidate in footnotes) {
      expect(candidate.decision.key, startsWith('footnote:'));
    }
  });

  test('page numbers and headers are found as before', () {
    final analysis = analyzeRepeatedHeaders(
      pages: _allPages(),
      savedDecisions: const [],
    );
    final numbers = analysis.candidates.singleWhere(
      (candidate) => candidate.decision.kind == 'page_number',
    );
    expect(numbers.occurrences.map((o) => o.text).toSet(), {
      '25',
      '60',
      '22',
      '37',
    });
    expect(
      numbers.occurrences.every(
        (o) => !footnoteTextsOf(analysis).contains(o.text),
      ),
      isTrue,
    );
  });

  test('approval skips only the approved note and only its own lines', () {
    final pages = _allPages();
    final first = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: const [],
    );
    final pageTen = pages[9];
    final eighteen = _footnotes(first).singleWhere(
      (c) =>
          c.decision.label.contains('18 Buhâri') ||
          c.occurrences.first.text.startsWith('18 '),
    );
    final analysis = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [_decision(eighteen, excluded: true)],
    );
    final ranges = analysis.excludedRanges(pageTen.id);
    expect(ranges, hasLength(1));
    expect(
      pageTen.text.substring(ranges.single.start, ranges.single.end),
      eighteen.occurrences.single.text,
    );
    for (final page in pages.where((p) => p.id != pageTen.id)) {
      expect(analysis.excludedRanges(page.id), isEmpty);
    }
    expect(
      _footnotes(analysis).where((c) => c.decision.excluded),
      hasLength(1),
    );
  });

  test('a footnote found later is not skipped by earlier approvals', () {
    final pages = _allPages();
    final earlier = analyzeRepeatedHeaders(
      pages: pages.sublist(9, 10),
      savedDecisions: const [],
    );
    final saved = [
      for (final candidate in _footnotes(earlier))
        _decision(candidate, excluded: true),
    ];
    final analysis = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: saved,
    );
    expect(analysis.excludedRanges(pages[9].id), hasLength(4));
    expect(analysis.excludedRanges(pages[0].id), isEmpty);
    expect(analysis.excludedRanges(pages[1].id), isEmpty);
  });

  test('a multi-line note keeps its line ranges apart', () {
    final pages = _allPages();
    final analysis = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: const [],
    );
    final note = _footnotes(analysis).singleWhere(
      (c) =>
          c.occurrences.length == 2 &&
          c.occurrences.first.text.startsWith('13.'),
    );
    final approved = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [_decision(note, excluded: true)],
    );
    final ranges = approved.excludedRanges(note.occurrences.first.pageId);
    expect(ranges, hasLength(2));
    final page = pages.singleWhere(
      (p) => p.id == note.occurrences.first.pageId,
    );
    expect(
      [for (final r in ranges) page.text.substring(r.start, r.end)],
      [for (final o in note.occurrences) o.text],
    );
    expect(ranges.first.end, lessThan(ranges.last.start));
  });

  test(
    'an edited page loses its candidates and its approvals stop applying',
    () {
      final pages = _allPages();
      final analysis = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: const [],
      );
      final saved = [
        for (final candidate in _footnotes(analysis))
          _decision(candidate, excluded: true),
      ];
      final pageTen = pages[9];
      final edited = [
        for (final page in pages)
          if (page.id == pageTen.id)
            DocumentPage(
              id: page.id,
              documentId: page.documentId,
              position: page.position,
              text: '${page.text} Eklendi.',
              ocrLayout: page.ocrLayout,
            )
          else
            page,
      ];
      final afterEdit = analyzeRepeatedHeaders(
        pages: edited,
        savedDecisions: saved,
      );
      expect(afterEdit.excludedRanges(pageTen.id), isEmpty);
      expect(
        _footnotes(afterEdit)
            .where((c) => c.occurrences.first.pageId == pageTen.id),
        isEmpty,
      );
      expect(
        afterEdit.decisions.where((d) => d.kind == 'footnote' && d.excluded),
        isNotEmpty,
        reason: 'the choices stay visible so they can be undone',
      );
      expect(afterEdit.excludedRanges(pages[0].id), isNotEmpty);
    },
  );

  test(
    'a changed note text gets a new key and the old approval does not apply',
    () {
      final original = realFootnotePage(2);
      final analysis = analyzeRepeatedHeaders(
        pages: [original],
        savedDecisions: const [],
      );
      final note = _footnotes(analysis).single;
      final changed = variantPage(2, texts: {33: '2. Başka.'}, id: original.id);
      final saved = [_decision(note, excluded: true)];
      final next = analyzeRepeatedHeaders(
        pages: [changed],
        savedDecisions: saved,
      );
      expect(next.excludedRanges(original.id), isEmpty);
    },
  );

  test(
    'records without stored ranges are analysed through a read-only re-map',
    () {
      final page = realFootnotePage(10);
      final stripped = DocumentPage(
        id: page.id,
        documentId: page.documentId,
        position: page.position,
        text: page.text,
        ocrLayout: PageOcrLayout(
          sourceText: page.ocrLayout!.sourceText,
          imageWidth: page.ocrLayout!.imageWidth,
          imageHeight: page.ocrLayout!.imageHeight,
          mappedText: page.text,
          lines: [
            for (final line in page.ocrLayout!.lines)
              PageOcrLine(
                text: line.text,
                blockIndex: line.blockIndex,
                left: line.left,
                top: line.top,
                right: line.right,
                bottom: line.bottom,
                textStart: null,
                textEnd: null,
              ),
          ],
        ),
      );
      final analysis = analyzeRepeatedHeaders(
        pages: [stripped],
        savedDecisions: const [],
      );
      expect(_footnotes(analysis), hasLength(4));
      expect(
        stripped.ocrLayout!.lines.every((l) => l.textStart == null),
        isTrue,
      );
      expect(scanPageFootnotes(stripped).notes, isEmpty);
    },
  );

  test('a body list above the notes stays out when a real note follows', () {
    final page = variantPage(
      3,
      texts: {27: '2 ${realFootnotePages[2].lines[27].$6}'},
    );
    final scan = scanPageFootnotes(page);
    expect([for (final n in scan.notes) n.marker], ['6', '7', '8']);
    expect(scan.unresolved.map((n) => n.issue).toSet(), {
      FootnoteIssue.weakLayoutEvidence,
    });
  });
}

Set<String> footnoteTextsOf(HeaderAnalysis analysis) => {
  for (final candidate in analysis.candidates)
    if (candidate.decision.kind == 'footnote')
      for (final occurrence in candidate.occurrences) occurrence.text,
};
