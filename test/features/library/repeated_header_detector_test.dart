import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';

DocumentPage _page(
  int id,
  String number, {
  String header = 'Kitap Başlığı',
  int? position,
  bool mapped = true,
  int numberTop = 80,
}) {
  final text = '$header\n$number\nGövde metni.\nİkinci satır.\nÜçüncü satır.';
  final headerStart = text.indexOf(header);
  final numberStart = text.indexOf(number);
  return DocumentPage(
    id: id,
    documentId: 7,
    position: position ?? id - 1,
    text: text,
    ocrLayout: PageOcrLayout(
      sourceText: text,
      imageWidth: 1000,
      imageHeight: 1000,
      mappedText: mapped ? text : null,
      lines: [
        PageOcrLine.fromOcr(
          OcrLine(
            text: header,
            blockIndex: 0,
            left: 180,
            top: 30,
            right: 480,
            bottom: 52,
          ),
          textStart: headerStart,
          textEnd: headerStart + header.length,
        ),
        PageOcrLine.fromOcr(
          OcrLine(
            text: number,
            blockIndex: 0,
            left: 900,
            top: numberTop.toDouble(),
            right: 930,
            bottom: (numberTop + 22).toDouble(),
          ),
          textStart: numberStart,
          textEnd: numberStart + number.length,
        ),
        ..._bodyLines(text),
      ],
    ),
  );
}

DocumentPage _pageWithTwoHeaders(
  int id,
  String number, {
  required String firstHeader,
  required int firstHeaderTop,
  required String secondHeader,
  required int secondHeaderTop,
  required int numberTop,
}) {
  final text =
      '$firstHeader\n$secondHeader\n$number\nGövde metni.\nİkinci satır.\nÜçüncü satır.';
  final firstStart = text.indexOf(firstHeader);
  final secondStart = text.indexOf(secondHeader);
  final numberStart = text.indexOf(number);
  PageOcrLine line(
    String value,
    int start,
    int top, {
    bool pageNumber = false,
  }) => PageOcrLine.fromOcr(
    OcrLine(
      text: value,
      blockIndex: 0,
      left: pageNumber ? 900 : 180,
      top: top.toDouble(),
      right: pageNumber ? 930 : 480,
      bottom: (top + 22).toDouble(),
    ),
    textStart: start,
    textEnd: start + value.length,
  );
  return DocumentPage(
    id: id,
    documentId: 7,
    position: id - 1,
    text: text,
    ocrLayout: PageOcrLayout(
      sourceText: text,
      imageWidth: 1000,
      imageHeight: 1000,
      mappedText: text,
      lines: [
        line(firstHeader, firstStart, firstHeaderTop),
        line(secondHeader, secondStart, secondHeaderTop),
        line(number, numberStart, numberTop, pageNumber: true),
        ..._bodyLines(text),
      ],
    ),
  );
}

List<PageOcrLine> _bodyLines(String text) => [
  for (final (index, content) in [
    'Gövde metni.',
    'İkinci satır.',
    'Üçüncü satır.',
  ].indexed)
    PageOcrLine.fromOcr(
      OcrLine(
        text: content,
        blockIndex: 5,
        left: 100,
        top: 300 + index * 45,
        right: 800,
        bottom: 325 + index * 45,
      ),
      textStart: text.indexOf(content),
      textEnd: text.indexOf(content) + content.length,
    ),
];

void main() {
  test('detects repeated upper text and varying upper page numbers', () {
    final analysis = analyzeRepeatedHeaders(
      pages: [_page(1, '12'), _page(2, '13')],
      savedDecisions: const [],
    );

    expect(analysis.candidates, hasLength(2));
    final textHeader = analysis.candidates.firstWhere(
      (candidate) => candidate.decision.kind == 'header',
    );
    expect(textHeader.decision.label, 'Kitap Başlığı');
    expect(textHeader.occurrences.map((item) => item.pageId), [1, 2]);
    final pageNumbers = analysis.candidates.firstWhere(
      (candidate) => candidate.decision.kind == 'page_number',
    );
    expect(pageNumbers.occurrences.map((item) => item.pageId), [1, 2]);
  });

  test('handles alternating upper headers without relying on page parity', () {
    final analysis = analyzeRepeatedHeaders(
      pages: [
        _page(40, '42', header: 'Left running title', position: 9),
        _page(10, '17', header: 'Right running title', position: 2),
        _page(30, '44', header: 'Left running title', position: 6),
        _page(20, '19', header: 'Right running title', position: 1),
      ],
      savedDecisions: const [],
    );

    expect(
      analysis.candidates
          .where((candidate) => candidate.decision.kind == 'header')
          .map((candidate) => candidate.decision.label)
          .toSet(),
      {'Left running title', 'Right running title'},
    );
    expect(
      analysis.candidates
          .singleWhere((candidate) => candidate.decision.kind == 'page_number')
          .occurrences
          .map((occurrence) => occurrence.pageId)
          .toSet(),
      {10, 20, 30, 40},
    );
  });

  test('does not infer repetition from a single page or edited text', () {
    expect(
      analyzeRepeatedHeaders(
        pages: [_page(1, '12')],
        savedDecisions: const [],
      ).candidates,
      isEmpty,
    );
    expect(
      analyzeRepeatedHeaders(
        pages: [_page(1, '12'), _page(2, '13', mapped: false)],
        savedDecisions: const [],
      ).candidates,
      isEmpty,
    );
  });

  test(
    'keeps approval keys through OCR variation, adding pages and reorder',
    () {
      final firstPages = [_page(1, '12'), _page(2, '13')];
      final firstAnalysis = analyzeRepeatedHeaders(
        pages: firstPages,
        savedDecisions: const [],
      );
      final saved = [
        for (final candidate in firstAnalysis.candidates)
          HeaderDecision(
            key: candidate.decision.key,
            kind: candidate.decision.kind,
            label: candidate.decision.label,
            excluded: true,
          ),
      ];
      final updatedPages = [
        _page(3, '14', header: 'Kitap Başlıgı', position: 2),
        _page(2, '13', position: 1),
        _page(1, '12', position: 0),
      ];

      final updated = analyzeRepeatedHeaders(
        pages: updatedPages,
        savedDecisions: saved,
      );

      expect(updated.candidates, hasLength(2));
      for (final original in firstAnalysis.candidates) {
        final current = updated.candidates.singleWhere(
          (candidate) => candidate.decision.kind == original.decision.kind,
        );
        expect(current.decision.key, original.decision.key);
        expect(current.decision.excluded, isTrue);
      }
      expect(updated.excludedRanges(3), isNotEmpty);
    },
  );

  test('does not transfer approvals when distinct groups collide', () {
    final initial = analyzeRepeatedHeaders(
      pages: [
        _page(1, '12', header: 'Aynı Başlık', position: 0),
        _page(2, '13', header: 'Aynı Başlık', position: 1),
      ],
      savedDecisions: const [],
    );
    final oldApproval = initial.candidates.singleWhere(
      (candidate) => candidate.decision.kind == 'header',
    );
    final current = analyzeRepeatedHeaders(
      pages: [
        _page(1, '12', header: 'Aynı Başlık', position: 0),
        _page(2, '13', header: 'Aynı Başlık', position: 1),
        _page(3, '14', header: 'Başka Başlık', position: 2),
        _page(4, '15', header: 'Başka Başlık', position: 3),
      ],
      savedDecisions: [
        HeaderDecision(
          key: oldApproval.decision.key,
          kind: oldApproval.decision.kind,
          label: oldApproval.decision.label,
          excluded: true,
        ),
      ],
    );
    final headers = current.candidates
        .where((candidate) => candidate.decision.kind == 'header')
        .toList();

    expect(headers, hasLength(2));
    expect(
      headers.map((candidate) => candidate.decision.key).toSet(),
      hasLength(2),
    );
    expect(headers.every((candidate) => candidate.isAmbiguous), isTrue);
    expect(current.excludedRanges(1), isEmpty);
    expect(current.excludedRanges(3), isEmpty);
  });

  test('detects corner numbers without relying on the header position', () {
    final analysis = analyzeRepeatedHeaders(
      pages: [_page(1, '12', numberTop: 130), _page(2, '13', numberTop: 130)],
      savedDecisions: const [],
    );

    expect(
      analysis.candidates.where(
        (candidate) => candidate.decision.kind == 'page_number',
      ),
      hasLength(1),
    );
  });

  test('accepts a page number nearer to one of two repeated headers', () {
    final analysis = analyzeRepeatedHeaders(
      pages: [
        _pageWithTwoHeaders(
          1,
          '12',
          firstHeader: 'Üst bölüm',
          firstHeaderTop: 29,
          secondHeader: 'Kitap adı',
          secondHeaderTop: 69,
          numberTop: 99,
        ),
        _pageWithTwoHeaders(
          2,
          '13',
          firstHeader: 'Üst bölüm',
          firstHeaderTop: 29,
          secondHeader: 'Kitap adı',
          secondHeaderTop: 69,
          numberTop: 99,
        ),
      ],
      savedDecisions: const [],
    );

    expect(
      analysis.candidates.where(
        (candidate) => candidate.decision.kind == 'page_number',
      ),
      hasLength(1),
    );
  });

  test('detects an isolated number even between two repeated headers', () {
    final analysis = analyzeRepeatedHeaders(
      pages: [
        _pageWithTwoHeaders(
          1,
          '12',
          firstHeader: 'Üst bölüm',
          firstHeaderTop: 39,
          secondHeader: 'Kitap adı',
          secondHeaderTop: 139,
          numberTop: 89,
        ),
        _pageWithTwoHeaders(
          2,
          '13',
          firstHeader: 'Üst bölüm',
          firstHeaderTop: 39,
          secondHeader: 'Kitap adı',
          secondHeaderTop: 139,
          numberTop: 89,
        ),
      ],
      savedDecisions: const [],
    );

    expect(
      analysis.candidates.where(
        (candidate) => candidate.decision.kind == 'page_number',
      ),
      hasLength(1),
    );
  });

  test('applies only the persisted approval and can be revoked', () {
    final pages = [_page(1, '12'), _page(2, '13')];
    final candidate = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: const [],
    ).candidates.firstWhere((item) => item.decision.kind == 'header');
    final approved = HeaderDecision(
      key: candidate.decision.key,
      kind: candidate.decision.kind,
      label: candidate.decision.label,
      excluded: true,
    );
    final active = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [approved],
    );
    expect(active.excludedRanges(1), [candidate.occurrences.first.range]);
    expect(active.excludedRanges(2), [candidate.occurrences.last.range]);

    final revoked = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [
        HeaderDecision(
          key: approved.key,
          kind: approved.kind,
          label: approved.label,
          excluded: false,
        ),
      ],
    );
    expect(revoked.excludedRanges(1), isEmpty);
    expect(revoked.excludedRanges(2), isEmpty);

    final noLongerRepeated = analyzeRepeatedHeaders(
      pages: [pages.first],
      savedDecisions: [approved],
    );
    expect(noLongerRepeated.candidates, isEmpty);
    expect(noLongerRepeated.excludedRanges(1), isEmpty);
  });

  test(
    'saves and revokes an explicit ambiguous candidate only while stable',
    () {
      final pages = [
        _page(1, '12', header: 'Aynı Başlık', position: 0),
        _page(2, '13', header: 'Aynı Başlık', position: 1),
        _page(3, '14', header: 'Başka Başlık', position: 2),
        _page(4, '15', header: 'Başka Başlık', position: 3),
      ];
      final initial = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: const [],
      );
      final selected = initial.candidates.singleWhere(
        (candidate) =>
            candidate.decision.kind == 'header' &&
            candidate.decision.label == 'Aynı Başlık',
      );
      expect(selected.isAmbiguous, isTrue);
      final approved = HeaderDecision(
        key: selected.decision.key,
        kind: selected.decision.kind,
        label: selected.decision.label,
        excluded: true,
      );

      final reanalyzed = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: [approved],
      );
      final reselected = reanalyzed.candidates.singleWhere(
        (candidate) => candidate.decision.key == selected.decision.key,
      );
      expect(reselected.isAmbiguous, isTrue);
      expect(reselected.decision.excluded, isTrue);
      expect(reanalyzed.excludedRanges(1), [
        selected.occurrences.singleWhere((item) => item.pageId == 1).range,
      ]);
      expect(reanalyzed.excludedRanges(3), isEmpty);

      final revoked = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: [
          HeaderDecision(
            key: approved.key,
            kind: approved.kind,
            label: approved.label,
            excluded: false,
          ),
        ],
      );
      expect(revoked.excludedRanges(1), isEmpty);
      expect(revoked.excludedRanges(2), isEmpty);

      final changedEvidence = analyzeRepeatedHeaders(
        pages: [
          ...pages,
          _page(5, '16', header: 'Aynı Başlık', position: 4),
        ],
        savedDecisions: [approved],
      );
      final changedCandidate = changedEvidence.candidates.singleWhere(
        (candidate) =>
            candidate.decision.kind == 'header' &&
            candidate.decision.label == 'Aynı Başlık',
      );
      expect(changedCandidate.decision.key, isNot(approved.key));
      expect(changedCandidate.decision.excluded, isFalse);
      expect(changedEvidence.excludedRanges(1), isEmpty);
    },
  );

  test('excludes only the numbers decided one by one', () {
    final pages = [_page(1, '12'), _page(2, '13'), _page(3, '14')];
    final candidate = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: const [],
    ).candidates.singleWhere((item) => item.decision.kind == 'page_number');
    HeaderDecision item(HeaderOccurrence occurrence, bool excluded) =>
        HeaderDecision(
          key: pageNumberItemKey(occurrence),
          kind: 'page_number',
          label: 'Sayfa numarası: ${occurrence.text}',
          excluded: excluded,
        );
    final group = HeaderDecision(
      key: candidate.decision.key,
      kind: 'page_number',
      label: candidate.decision.label,
      excluded: false,
    );
    final byPage = {
      for (final occurrence in candidate.occurrences)
        occurrence.pageId: occurrence,
    };

    // The group is only a review marker; page 2 is a wrong detection.
    final decisions = [
      group,
      item(byPage[1]!, true),
      item(byPage[2]!, false),
      item(byPage[3]!, true),
    ];
    final analysis = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: decisions,
    );
    expect(analysis.excludedRanges(1), [byPage[1]!.range]);
    expect(analysis.excludedRanges(2), isEmpty);
    expect(analysis.excludedRanges(3), [byPage[3]!.range]);
    // Reopening gives back exactly the same choices.
    expect(
      analysis.decisions.where((d) => d.excluded).map((d) => d.key).toSet(),
      {pageNumberItemKey(byPage[1]!), pageNumberItemKey(byPage[3]!)},
    );

    // Older approvals that were made for the whole group still apply, and an
    // own decision of a number wins over them.
    final legacy = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [
        HeaderDecision(
          key: candidate.decision.key,
          kind: 'page_number',
          label: candidate.decision.label,
          excluded: true,
        ),
      ],
    );
    expect(legacy.excludedRanges(2), [byPage[2]!.range]);
    final overridden = analyzeRepeatedHeaders(
      pages: pages,
      savedDecisions: [
        HeaderDecision(
          key: candidate.decision.key,
          kind: 'page_number',
          label: candidate.decision.label,
          excluded: true,
        ),
        item(byPage[2]!, false),
      ],
    );
    expect(overridden.excludedRanges(1), [byPage[1]!.range]);
    expect(overridden.excludedRanges(2), isEmpty);

    // A decision never applies to a different number on the same spot.
    final changed = analyzeRepeatedHeaders(
      pages: [pages[0], _page(2, '99'), pages[2]],
      savedDecisions: decisions,
    );
    expect(changed.excludedRanges(2), isEmpty);
    expect(changed.excludedRanges(1), [byPage[1]!.range]);
  });
}
