import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_controller.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';

import '../image_import/test_doubles.dart';

OcrLine line(String text, double l, double t, double r, double b, int block) =>
    OcrLine(
      text: text,
      blockIndex: block,
      left: l,
      top: t,
      right: r,
      bottom: b,
    );

Future<DocumentPage> formattedPage(
  int id,
  List<OcrLine> lines, {
  int width = 1200,
  int height = 1600,
}) async {
  final result = OcrResult(
    lines.map((line) => line.text).join('\n'),
    lines: lines,
    imageWidth: width,
    imageHeight: height,
  );
  final controller = ImageImportController(
    pickerService: FakeImagePickerService(onPick: () async => XFile('/a.jpg')),
    textRecognitionService: FakeTextRecognitionService.withLayout(
      (_) async => result,
    ),
    rotationService: FakeImageRotationService(),
    previewImageBuilder: (_) => ControlledImageProvider(),
  );
  final picked = await controller.pickImage();
  controller.applyPick(picked!);
  await controller.extractText(expectedRevision: controller.revision);
  final text = controller.textController.text;
  final layout = controller.pageOcrLayoutFor(text);
  controller.dispose();
  return DocumentPage(
    id: id,
    documentId: 7,
    position: id - 1,
    text: text,
    ocrLayout: layout,
  );
}

// Coordinates from existing book-boundary OCR fixtures; wording is synthetic.
List<OcrLine> upperBook(String number) => [
  line('Üst bilgi', 193, 127, 730, 211, 1),
  line(number, 757, 154, 783, 168, 9),
  line(
    number == '203'
        ? 'İlk gövde metni devam eder'
        : 'Başka bir olay anlatılıyor',
    176,
    189,
    786,
    255,
    1,
  ),
  line(
    number == '203' ? 'burada diğer satır sürer' : 'okurlar bu bölümü anlar',
    145,
    202,
    793,
    301,
    1,
  ),
  line(
    number == '203'
        ? 've sonraki satır devam eder'
        : 'farklı düşünceler ortaya çıkar',
    147,
    246,
    791,
    328,
    1,
  ),
  line(
    number == '203' ? 'gövde metni burada biter.' : 'hikâye böyle son bulur.',
    146,
    294,
    404,
    362,
    6,
  ),
  line(
    number == '203'
        ? 'Sonraki paragraf devam eder'
        : 'yeniden güneş doğacaktır',
    181,
    304,
    798,
    394,
    7,
  ),
];

List<OcrLine> lowerBook(String number) => [
  line('Metin devam eder ve uzun bir', 283, 1307, 779, 1383, 7),
  line('kelime bu-', 323, 1372, 801, 1439, 8),
  line('rada tamamlanır ve devam eder', 289, 1407, 805, 1486, 8),
  line('gövde metni burada sürer', 292, 1448, 809, 1529, 8),
  line(number, 551, 1550, 562, 1569, 9),
];

List<OcrLine> positionedNumber(String number, int side, bool top) {
  final x = [150.0, 575.0, 1000.0][side];
  return [
    if (top) line(number, x, 80, x + 24, 100, 0),
    line('Uzun bir paragrafın ilk satırı', 200, 320, 1000, 360, 1),
    line('bir sonraki satır devam eder', 200, 390, 1000, 430, 1),
    line('bu bölümde metin sürmektedir', 200, 460, 1000, 500, 1),
    line('son satır burada tamamlanır.', 200, 1100, 1000, 1140, 2),
    if (!top) line(number, x, 1500, x + 24, 1520, 3),
  ];
}

List<OcrLine> _boxes(List<(int, int, int, int, int, String)> rows) => [
  for (final (l, t, r, b, block, text) in rows)
    line(text, l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble(), block),
];

void main() {
  test(
    'real saved boxes on tilted pages: left and right numbers beside headers',
    () async {
      // Upper boxes of four real pages (1200x1600); the text is a placeholder.
      // Odd pages have the number left of the header, even pages right of it.
      // Tilted lines make some body boxes tall and overlap the number's row.
      final p253 = _boxes(const [
        (364, 42, 385, 58, 0, '74'),
        (508, 34, 1060, 63, 1, 'ALFA BAŞLIK'),
        (569, 95, 985, 135, 3, 'kayısı 2'),
        (542, 145, 1012, 178, 3, 'kayısı 3'),
        (403, 199, 1138, 264, 4, 'kayısı 4'),
        (347, 248, 407, 273, 2, 'kayısı 5.'),
        (398, 281, 1153, 350, 5, 'kayısı 6.'),
        (396, 305, 1177, 401, 5, 'kayısı 7.'),
        (337, 367, 1146, 422, 6, 'kayısı 8'),
      ]);
      final p254 = _boxes(const [
        (240, 27, 690, 56, 0, 'BETA BAŞLIK'),
        (837, 31, 858, 45, 3, '75'),
        (128, 60, 865, 141, 1, 'zeytinyağı 2;'),
        (75, 112, 864, 161, 2, 'zeytinyağı 3'),
        (70, 173, 131, 206, 2, 'zeytinyağı 4!'),
        (108, 188, 871, 230, 4, 'zeytinyağı 5.'),
        (73, 222, 877, 273, 4, 'zeytinyağı 6'),
        (72, 263, 713, 311, 4, 'zeytinyağı 7:'),
        (108, 296, 882, 348, 5, 'zeytinyağı 8'),
        (71, 335, 850, 392, 5, 'zeytinyağı 9'),
        (107, 375, 888, 425, 5, 'zeytinyağı 10'),
      ]);
      final p255 = _boxes(const [
        (354, 105, 374, 122, 0, '76'),
        (486, 48, 1010, 116, 1, 'ALFA BAŞLIK'),
        (361, 108, 1129, 188, 2, 'bademezmesi 2'),
        (348, 184, 624, 229, 4, 'bademezmesi 3.'),
        (403, 189, 1140, 271, 3, 'bademezmesi 4'),
        (356, 223, 1139, 324, 3, 'bademezmesi 5'),
        (346, 273, 1119, 342, 5, 'bademezmesi 6'),
        (350, 315, 1136, 378, 6, 'bademezmesi 7'),
        (344, 357, 1129, 421, 7, 'bademezmesi 8.'),
      ]);
      final p256 = _boxes(const [
        (233, 34, 689, 60, 0, 'BETA BAŞLIK'),
        (835, 42, 855, 56, 2, '77'),
        (80, 66, 864, 157, 3, 'incirreçeli 2'),
        (80, 97, 865, 191, 3, 'incirreçeli 3'),
        (77, 148, 872, 230, 3, 'incirreçeli 4'),
        (78, 168, 877, 276, 3, 'incirreçeli 5'),
        (115, 262, 881, 328, 4, 'incirreçeli 6'),
        (73, 264, 130, 306, 1, 'incirreçeli 7.'),
        (78, 290, 885, 376, 4, 'incirreçeli 8'),
        (80, 335, 884, 417, 4, 'incirreçeli 9'),
        (79, 350, 860, 485, 4, 'incirreçeli 10!'),
      ]);
      final pages = [
        await formattedPage(1, p253),
        await formattedPage(2, p254),
        await formattedPage(3, p255),
        await formattedPage(4, p256),
      ];
      for (final page in pages) {
        expect(page.ocrLayout!.mappedText, page.text);
      }

      final analysis = analyzeRepeatedHeaders(pages: pages, savedDecisions: []);
      expect(
        analysis.candidates.where((c) => c.decision.kind == 'header'),
        hasLength(2),
      );
      final numbers = [
        for (final candidate in analysis.candidates)
          if (candidate.decision.kind == 'page_number')
            candidate.occurrences.map((o) => o.text).toSet(),
      ];
      expect(numbers, hasLength(2));
      expect(
        numbers,
        containsAll([
          {'74', '76'},
          {'75', '77'},
        ]),
      );
    },
  );

  test(
    'real saved boxes: a number on the row of a different title is found',
    () async {
      // Boxes of a real saved two-page document (1024x1536) with different
      // titles. Only the geometry is real; the text is a placeholder.
      final first = _boxes(const [
        (306, 47, 733, 88, 0, 'ALFA DENEME'),
        (937, 55, 974, 81, 6, '25'),
        (47, 180, 585, 252, 1, 'Satır 2'),
        (98, 299, 931, 335, 2, 'Satır 3.'),
        (49, 351, 971, 390, 2, 'Satır 4'),
        (48, 408, 652, 443, 2, 'Satır 5.'),
        (98, 483, 979, 519, 3, 'Satır 6'),
        (47, 537, 966, 572, 3, 'Satır 7'),
        (47, 586, 981, 624, 3, 'Satır 8.'),
        (48, 704, 434, 755, 4, 'Satır 9'),
        (98, 804, 888, 838, 5, 'Satır 10'),
        (46, 859, 834, 895, 5, 'Satır 11'),
        (46, 908, 536, 948, 5, 'Satır 12'),
        (93, 989, 948, 1025, 7, 'Satır 13'),
        (47, 1042, 981, 1076, 7, 'Satır 14'),
        (47, 1094, 738, 1129, 7, 'Satır 15.'),
        (49, 1256, 801, 1285, 8, 'Satır 16.'),
        (47, 1306, 971, 1334, 10, 'Satır 17.'),
        (46, 1398, 172, 1430, 9, 'Satır 18'),
        (46, 1450, 601, 1480, 11, 'Satır 19.'),
      ]);
      final second = _boxes(const [
        (309, 70, 712, 105, 0, 'KUZEY YOL'),
        (929, 74, 966, 100, 2, '24'),
        (270, 197, 757, 272, 1, 'Yazı 2'),
        (96, 350, 964, 388, 3, 'Yazı 3'),
        (56, 407, 969, 444, 3, 'Yazı 4'),
        (56, 462, 969, 501, 3, 'Yazı 5'),
        (57, 516, 556, 554, 3, 'Yazı 6.'),
        (96, 606, 964, 644, 4, 'Yazı 7.'),
        (56, 661, 969, 700, 4, 'Yazı 8'),
        (56, 715, 969, 753, 4, 'Yazı 9'),
        (56, 768, 460, 806, 4, 'Yazı 10.'),
        (364, 886, 660, 940, 5, 'Yazı 11'),
        (96, 992, 970, 1030, 6, 'Yazı 12,'),
        (55, 1044, 969, 1087, 6, 'Yazı 13,'),
        (55, 1099, 901, 1137, 6, 'Yazı 14.'),
        (96, 1188, 966, 1222, 7, 'Yazı 15'),
        (55, 1242, 969, 1279, 7, 'Yazı 16'),
        (55, 1295, 937, 1332, 7, 'Yazı 17.'),
      ]);
      final pages = [
        await formattedPage(1, first, width: 1024, height: 1536),
        await formattedPage(2, second, width: 1024, height: 1536),
      ];
      for (final page in pages) {
        expect(page.ocrLayout!.mappedText, page.text);
        expect(page.text, contains(RegExp(r'[A-Z]+ [A-Z]+ \d\d\n\n')));
      }

      final analysis = analyzeRepeatedHeaders(pages: pages, savedDecisions: []);
      final numbers = analysis.candidates
          .where((candidate) => candidate.decision.kind == 'page_number')
          .toList();
      expect(numbers, hasLength(1));
      expect(numbers.single.occurrences.map((o) => o.text), ['25', '24']);
      expect(
        analysis.candidates.where((c) => c.decision.kind == 'header'),
        isEmpty,
      );
    },
  );

  test('book header and right number on the same row', () async {
    final pages = [
      await formattedPage(1, upperBook('203')),
      await formattedPage(2, upperBook('207')),
    ];
    final analysis = analyzeRepeatedHeaders(pages: pages, savedDecisions: []);
    final number = analysis.candidates.singleWhere(
      (candidate) => candidate.decision.kind == 'page_number',
    );
    expect(number.occurrences.map((o) => o.text), ['203', '207']);
    for (final occurrence in number.occurrences) {
      expect(
        pages[occurrence.pageId - 1].text.substring(
          occurrence.range.start,
          occurrence.range.end,
        ),
        occurrence.text,
      );
    }
  });

  test('bottom number remains mapped after a formatter hyphen join', () async {
    final pages = [
      await formattedPage(1, lowerBook('9')),
      await formattedPage(2, lowerBook('24')),
    ];
    expect(pages.first.text, contains('burada'));
    final analysis = analyzeRepeatedHeaders(pages: pages, savedDecisions: []);
    final number = analysis.candidates.singleWhere(
      (candidate) => candidate.decision.kind == 'page_number',
    );
    expect(number.occurrences.map((o) => o.text), ['9', '24']);
  });

  test(
    'all six positions work without a repeated header or sequence',
    () async {
      for (final top in [true, false]) {
        for (var side = 0; side < 3; side++) {
          final pages = [
            await formattedPage(1, positionedNumber('91', side, top)),
            await formattedPage(2, positionedNumber('7', side, top)),
          ];
          final candidates = analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: [],
          ).candidates.where((c) => c.decision.kind == 'page_number').toList();
          expect(candidates, hasLength(1), reason: 'top=$top side=$side');
          expect(candidates.single.occurrences.map((o) => o.text), ['91', '7']);
        }
      }
    },
  );

  test(
    'equal values can be reviewed and are never selected by default',
    () async {
      final pages = [
        await formattedPage(1, positionedNumber('9', 1, false)),
        await formattedPage(2, positionedNumber('9', 1, false)),
      ];
      final analysis = analyzeRepeatedHeaders(pages: pages, savedDecisions: []);
      final candidate = analysis.candidates.singleWhere(
        (item) => item.decision.kind == 'page_number',
      );
      expect(candidate.occurrences, hasLength(2));
      expect(candidate.decision.excluded, isFalse);
      expect(analysis.excludedRanges(1), isEmpty);
    },
  );

  test(
    'header-anchored and layout candidates do not duplicate or lose ranges',
    () async {
      List<OcrLine> page(String number, double x) => [
        line('Tekrarlanan başlık', 400, 80, 650, 100, 0),
        line(number, x, 80, x + 24, 100, 1),
        ...positionedNumber(number, 2, true).skip(1),
      ];
      final pages = [
        await formattedPage(1, page('12', 1000)),
        await formattedPage(2, page('25', 1000)),
        await formattedPage(3, page('48', 850)),
      ];
      final candidates =
          analyzeRepeatedHeaders(pages: pages, savedDecisions: []).candidates
              .where((candidate) => candidate.decision.kind == 'page_number');
      final occurrences = candidates
          .expand((candidate) => candidate.occurrences)
          .toList();
      expect(occurrences.map((o) => o.pageId).toSet(), {1, 2, 3});
      expect(occurrences, hasLength(3));
    },
  );

  test(
    'approval skips only the number, survives reorder, and can be revoked',
    () async {
      final pages = [
        await formattedPage(1, positionedNumber('12', 1, false)),
        await formattedPage(2, positionedNumber('29', 1, false)),
      ];
      final candidate = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: [],
      ).candidates.singleWhere((c) => c.decision.kind == 'page_number');
      final approved = HeaderDecision(
        key: candidate.decision.key,
        kind: candidate.decision.kind,
        label: candidate.decision.label,
        excluded: true,
      );
      final reordered = [
        DocumentPage(
          id: pages[1].id,
          documentId: pages[1].documentId,
          position: 0,
          text: pages[1].text,
          ocrLayout: pages[1].ocrLayout,
        ),
        DocumentPage(
          id: pages[0].id,
          documentId: pages[0].documentId,
          position: 1,
          text: pages[0].text,
          ocrLayout: pages[0].ocrLayout,
        ),
      ];
      final analysis = analyzeRepeatedHeaders(
        pages: reordered,
        savedDecisions: [approved],
      );
      final ranges = analysis.excludedRanges(1);
      expect(ranges, hasLength(1));
      expect(
        pages.first.text.substring(ranges.single.start, ranges.single.end),
        '12',
      );
      final revoked = HeaderDecision(
        key: approved.key,
        kind: approved.kind,
        label: approved.label,
        excluded: false,
      );
      expect(
        analyzeRepeatedHeaders(
          pages: pages,
          savedDecisions: [revoked],
        ).excludedRanges(1),
        isEmpty,
      );
      final changed = [
        pages.first,
        await formattedPage(2, positionedNumber('30', 1, false)),
      ];
      expect(
        analyzeRepeatedHeaders(
          pages: changed,
          savedDecisions: [approved],
        ).excludedRanges(1),
        isEmpty,
      );
    },
  );

  test(
    'does not infer numbers from years, inline text or nearby footnotes',
    () async {
      for (final value in ['2024', 'IV', 'BAŞLIK 203']) {
        final pages = [
          await formattedPage(1, positionedNumber(value, 1, true)),
          await formattedPage(2, positionedNumber(value, 1, true)),
        ];
        expect(
          analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: [],
          ).candidates.where((c) => c.decision.kind == 'page_number'),
          isEmpty,
          reason: value,
        );
      }
      List<OcrLine> footnote(String n) => [
        ...positionedNumber(n, 1, false).take(4),
        line(n, 200, 1500, 220, 1520, 3),
        line('Dipnot açıklaması burada bulunur.', 225, 1498, 820, 1524, 3),
      ];
      final pages = [
        await formattedPage(1, footnote('1')),
        await formattedPage(2, footnote('2')),
      ];
      expect(
        analyzeRepeatedHeaders(
          pages: pages,
          savedDecisions: [],
        ).candidates.where((c) => c.decision.kind == 'page_number'),
        isEmpty,
      );
      List<OcrLine> listItem(String n) => [
        line(n, 200, 80, 220, 100, 0),
        line('Liste maddesinin açıklaması', 225, 80, 900, 110, 0),
        ...positionedNumber(n, 1, false).take(4),
      ];
      final listPages = [
        await formattedPage(1, listItem('1')),
        await formattedPage(2, listItem('2')),
      ];
      expect(
        analyzeRepeatedHeaders(
          pages: listPages,
          savedDecisions: [],
        ).candidates.where((c) => c.decision.kind == 'page_number'),
        isEmpty,
      );
    },
  );

  test('missing or stale OCR mapping never generates a number', () async {
    final original = await formattedPage(1, positionedNumber('9', 1, false));
    final other = await formattedPage(2, positionedNumber('24', 1, false));
    final edited = DocumentPage(
      id: original.id,
      documentId: original.documentId,
      position: original.position,
      text: '${original.text} düzenleme',
      ocrLayout: original.ocrLayout,
    );
    final missing = DocumentPage(
      id: other.id,
      documentId: other.documentId,
      position: other.position,
      text: other.text,
    );
    expect(
      analyzeRepeatedHeaders(
        pages: [edited, missing],
        savedDecisions: [],
      ).candidates.where((c) => c.decision.kind == 'page_number'),
      isEmpty,
    );
  });
}
