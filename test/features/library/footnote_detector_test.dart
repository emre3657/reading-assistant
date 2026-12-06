import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_reading_order.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/footnote_detector.dart';
import 'package:reading_assistant/features/library/data/ocr_line_mapping.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';

import 'footnote_test_support.dart';

// Page-level expectations come from twelve real photographed book pages (real
// ML Kit boxes, real formatter, letters hidden). Numbers are the digits the
// OCR produced; a wrong reading such as 190 for 150 is kept as read.
List<String> _markers(FootnoteScan scan) => [
  for (final note in scan.notes) note.marker,
];

FootnoteScan _scan(int pageNumber) =>
    scanPageFootnotes(withRemappedLayout(realFootnotePage(pageNumber)));

void _expectVerified(DocumentPage page, FootnoteScan scan) {
  for (final note in scan.notes) {
    int? previousEnd;
    for (final line in note.lines) {
      expect(
        page.text.substring(line.range.start, line.range.end),
        line.text,
        reason: 'a range covers exactly its own line',
      );
      if (previousEnd != null) {
        expect(line.range.start, greaterThanOrEqualTo(previousEnd));
        expect(
          page.text.substring(previousEnd, line.range.start).trim(),
          isEmpty,
          reason: 'nothing but whitespace lies between a note\'s lines',
        );
      }
      previousEnd = line.range.end;
    }
  }
}

void main() {
  group('real photographed pages', () {
    test('single numbered notes are found with their own markers', () {
      for (final (page, marker) in [(1, '11'), (2, '2'), (5, '15'), (9, '1')]) {
        final scan = _scan(page);
        expect(_markers(scan), [marker], reason: 'page $page');
        expect(scan.notes.single.lines, hasLength(page == 9 ? 2 : 1));
        _expectVerified(realFootnotePage(page), scan);
      }
    });

    test('several notes on one page stay separate notes', () {
      expect(_markers(_scan(3)), ['6', '7', '8']);
      expect(_markers(_scan(7)), ['190', '15'], reason: 'OCR numbers as read');
      expect(_markers(_scan(8)), ['4', '5']);
      expect(_markers(_scan(10)), ['17', '18', '19', '20']);
      for (final page in [3, 7, 8, 10]) {
        _expectVerified(realFootnotePage(page), _scan(page));
      }
    });

    test('a marker on its own line joins the text beside it', () {
      final note = _scan(8).notes.first;
      expect(note.lines, hasLength(2));
      expect(note.lines.first.text, '4');
      expect(
        note.lines.last.range.start,
        greaterThan(note.lines.first.range.end),
      );
    });

    test('a page without readable markers yields nothing', () {
      final scan = _scan(6);
      expect(scan.notes, isEmpty);
      expect(scan.unresolved, isEmpty);
    });

    test('a note whose lines are out of text order is never partly taken', () {
      final scan = _scan(4);
      expect(scan.notes, isEmpty);
      expect(scan.unresolved.map((note) => note.marker), ['32']);
    });

    test('unmapped lines make only their own notes unresolved', () {
      final scan = _scan(11);
      expect(_markers(scan), ['44']);
      expect(
        {for (final note in scan.unresolved) note.marker: note.issue},
        {'42': FootnoteIssue.unmappedLine, '43': FootnoteIssue.unmappedLine},
      );
    });

    test('independent notes of a page survive a disordered neighbour', () {
      final scan = _scan(12);
      expect(_markers(scan), ['2', '13', '4'], reason: 'as OCR read them');
      expect(
        {for (final note in scan.unresolved) note.marker: note.issue},
        {
          '9': FootnoteIssue.textOrderMismatch,
          '10': FootnoteIssue.textOrderMismatch,
        },
      );
      expect(scan.notes[1].lines, hasLength(2));
      _expectVerified(realFootnotePage(12), scan);
    });
  });

  group('layout evidence', () {
    test('a numbered list in body-size type at the bottom is not a note', () {
      final page = variantPage(
        10,
        texts: bodySizeTexts(
          10,
          [23, 24, 25, 26],
          bodyIndexes: [for (var i = 3; i < 23; i++) i],
        ),
      );
      final scan = scanPageFootnotes(page);
      expect(scan.notes, isEmpty);
      expect(scan.unresolved.map((note) => note.issue).toSet(), {
        FootnoteIssue.weakLayoutEvidence,
      });
    });

    test('a number-led body line at the bottom is not a note', () {
      final page = variantPage(
        5,
        texts: bodySizeTexts(
          5,
          [32],
          bodyIndexes: [for (var i = 3; i < 25; i++) i],
        ),
      );
      expect(scanPageFootnotes(page).notes, isEmpty);
    });

    test('a lone note needs room above it', () {
      final lone = variantPage(10, drop: {24, 25, 26});
      expect(scanPageFootnotes(lone).notes, isEmpty);
      expect(
        scanPageFootnotes(lone).unresolved.single.issue,
        FootnoteIssue.weakLayoutEvidence,
      );
    });

    test('a real numbered recipe list is not a note', () {
      const boxes = <(int, int, int, int, int, String)>[
        (78, 66, 978, 134, 0, 'SEBZELİ MERCİMEK ÇORBASI'),
        (
          130,
          165,
          942,
          200,
          4,
          '4 kişilik • Hazırlık: 15 dakika • Pişirme: 25 dakika',
        ),
        (55, 270, 338, 309, 1, 'Malzemeler'),
        (79, 343, 643, 382, 2, '• 1 su bardağı kırmızı mercimek'),
        (137, 402, 329, 439, 7, '1 adet havuç'),
        (140, 457, 460, 499, 8, '1 adet küçük patates'),
        (121, 517, 546, 552, 9, '2 yemek kaşığı zeytinyağı'),
        (78, 569, 366, 607, 10, '• 5 su bardağı su'),
        (53, 673, 317, 725, 11, 'Hazırlanışı'),
        (
          59,
          754,
          984,
          790,
          12,
          '1. Mercimeği yıkayın. Havuç ve patatesi küçük parçalar',
        ),
        (115, 797, 397, 836, 12, 'hâlinde doğrayın.'),
        (
          57,
          864,
          935,
          900,
          13,
          '2. Zeytinyağını tencerede ısıtın. Sebzeleri ekleyip üç',
        ),
        (116, 906, 397, 946, 13, 'dakika karıştırın.'),
        (
          57,
          972,
          971,
          1007,
          14,
          '3. Mercimeği ve suyu ekleyin. Kaynadıktan sonra kısık',
        ),
        (117, 1016, 334, 1056, 14, 'ateşte pişirin.'),
        (
          55,
          1081,
          971,
          1116,
          15,
          '4. Çorbayı karıştırıcıdan geçirin. Kıvamını kontrol edip',
        ),
        (118, 1125, 393, 1154, 15, 'Sıcak servis edin.'),
        (77, 1248, 299, 1296, 16, 'Küçük not'),
        (
          78,
          1316,
          893,
          1349,
          17,
          'Su miktarını istediğiniz kıvama göre artırabilirsiniz.',
        ),
        (350, 1416, 705, 1446, 18, 'Deneme belgesi • Sayfa 2'),
      ];
      final lines = [
        for (final box in boxes)
          OcrLine(
            text: box.$6,
            blockIndex: box.$5,
            left: box.$1.toDouble(),
            top: box.$2.toDouble(),
            right: box.$3.toDouble(),
            bottom: box.$4.toDouble(),
          ),
      ];
      final raw = OcrResult(
        lines.map((line) => line.text).join('\n'),
        lines: lines,
      );
      final ordered = orderOcrResult(raw);
      final page = pageFromLines(
        1,
        0,
        ordered.lines,
        width: 1080,
        height: 1500,
      );
      final scan = scanPageFootnotes(page);
      expect(scan.notes, isEmpty);
      expect(scan.unresolved, isNotEmpty, reason: 'the markers were seen');
      expect(scan.unresolved.map((note) => note.issue).toSet(), {
        FootnoteIssue.weakLayoutEvidence,
      });
    });

    test('a source heading and line below the last note are not absorbed', () {
      // Real boxes of a fictional test page: two notes, then a heading and a
      // source line that belong to no note.
      const boxes = <(int, int, int, int, int, String)>[
        (306, 47, 733, 88, 0, 'DOĞAYI GÖZLEMLEMEK'),
        (937, 55, 974, 81, 6, '25'),
        (47, 180, 585, 252, 1, 'Bir Ağacın Gölgesi'),
        (
          98,
          299,
          931,
          335,
          2,
          'Bir ağacn gölgesi gün boyunca aynı yerde kalmaz.',
        ),
        (
          49,
          351,
          971,
          390,
          2,
          'Sabah uzun görünen gölge, öğleye doğru kısalır. Öğleden',
        ),
        (48, 408, 652, 443, 2, 'sonra yeniden uzar ve yön değiştirir.'),
        (
          98,
          483,
          979,
          519,
          3,
          'Bu değişimi izlemek için düz bir zemine küçük işaretler',
        ),
        (
          47,
          537,
          966,
          572,
          3,
          'koyabiliriz. Her gözlemde saati not etmek, karşılaştırmayı',
        ),
        (
          47,
          586,
          981,
          624,
          3,
          'kolaylaştırr. Ölçümlerin aynı noktadan yapılması önemlidir.',
        ),
        (48, 704, 434, 755, 4, 'Gözlem Defteri'),
        (
          98,
          804,
          888,
          838,
          5,
          'Deftere yalnız sayları değil, hava durumunu da',
        ),
        (
          46,
          859,
          834,
          895,
          5,
          'yazmalıy1z. Bulutlar ve zeminin eğimi, gözlemin',
        ),
        (46, 908, 536, 948, 5, 'yorumlanmasını etkileyebilir.2'),
        (
          93,
          989,
          948,
          1025,
          7,
          'Tek bir ölçüm yerine farklı günlerde yapılan kayıtları',
        ),
        (
          47,
          1042,
          981,
          1076,
          7,
          'karşılaştırmak daha açıklayıcıdır. Sonuçları değerlendirirken',
        ),
        (47, 1094, 738, 1129, 7, 'koşulların değişebileceğini unutmamalıyız.'),
        (
          49,
          1256,
          801,
          1285,
          8,
          "1. Güvenli gözlem için doğrudan Güneş'e bakılmamalıdr.",
        ),
        (
          47,
          1306,
          971,
          1334,
          10,
          '2. Bu metin, sayfa düzeni denemesi için hazırlanmış kurgu bir örnektir.',
        ),
        (46, 1398, 172, 1430, 9, 'Kaynak'),
        (46, 1450, 601, 1480, 11, 'Kurgu Doğa Notlart, Bölüm 2, s. 18-21.'),
      ];
      final lines = [
        for (final box in boxes)
          OcrLine(
            text: box.$6,
            blockIndex: box.$5,
            left: box.$1.toDouble(),
            top: box.$2.toDouble(),
            right: box.$3.toDouble(),
            bottom: box.$4.toDouble(),
          ),
      ];
      final page = pageFromLines(1, 0, lines, width: 1080, height: 1500);
      final scan = scanPageFootnotes(page);
      expect([for (final note in scan.notes) note.marker], ['1', '2']);
      final texts = [
        for (final note in scan.notes) ...note.lines.map((line) => line.text),
      ];
      expect(texts, isNot(contains('Kaynak')));
      expect(texts.any((text) => text.startsWith('Kurgu Doğa')), isFalse);
      _expectVerified(page, scan);
    });

    test('edited text or a missing layout is never analysed', () {
      final page = realFootnotePage(10);
      final edited = DocumentPage(
        id: page.id,
        documentId: page.documentId,
        position: page.position,
        text: '${page.text} düzenleme',
        ocrLayout: page.ocrLayout,
      );
      expect(scanPageFootnotes(edited).notes, isEmpty);
      expect(
        scanPageFootnotes(
          DocumentPage(id: 1, documentId: 7, position: 0, text: page.text),
        ).notes,
        isEmpty,
      );
    });
  });

  group('line mapping', () {
    test('chains of hyphen-joined lines no longer cut the mapping', () {
      const lines = [
        'Ilk satır sona erer.',
        'gördüler mi, başka tarafa yöneltirler, göz-',
        'leri onu görmez olur. Bir kıza rastlayacak ağızla-',
        'rından arzu dolu tek söz.',
        'Sonraki satır.',
      ];
      const text =
          'Ilk satır sona erer. gördüler mi, başka tarafa yöneltirler, gözleri '
          'onu görmez olur. Bir kıza rastlayacak ağızlarından arzu dolu tek '
          'söz.\nSonraki satır.';
      final ranges = mapOcrLinesToText(lines, text);
      expect(ranges[0].start, 0);
      expect(ranges[1], (start: null, end: null));
      expect(ranges[2], (start: null, end: null));
      expect(ranges[3], (start: null, end: null));
      expect(
        text.substring(ranges[4].start!, ranges[4].end!),
        'Sonraki satır.',
      );
    });

    test('a repeated phrase never captures a line that does not follow', () {
      const lines = [
        'Tekrar eden satır.',
        'Başka satır.',
        'Tekrar eden satır.',
      ];
      const text = 'Tekrar eden satır. Değişmiş. Tekrar eden satır.';
      final ranges = mapOcrLinesToText(lines, text);
      expect(ranges[0].start, 0);
      expect(ranges[1], (start: null, end: null));
      expect(ranges[2], (start: null, end: null));
    });

    test('old records are re-mapped in memory only and only when verified', () {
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
      final remapped = withRemappedLayout(stripped);
      expect(
        [for (final line in remapped.ocrLayout!.lines) line.textStart],
        [for (final line in page.ocrLayout!.lines) line.textStart],
      );
      expect(
        stripped.ocrLayout!.lines.every((line) => line.textStart == null),
        isTrue,
        reason: 'the stored record is never changed',
      );
      expect(remapped.text, page.text);

      final edited = DocumentPage(
        id: page.id,
        documentId: page.documentId,
        position: page.position,
        text: '${page.text}!',
        ocrLayout: stripped.ocrLayout,
      );
      expect(identical(withRemappedLayout(edited), edited), isTrue);
    });

    test('a stored range that disagrees with the text is not repaired', () {
      final page = realFootnotePage(10);
      final lines = [...page.ocrLayout!.lines];
      final first = lines.first;
      lines[0] = PageOcrLine(
        text: first.text,
        blockIndex: first.blockIndex,
        left: first.left,
        top: first.top,
        right: first.right,
        bottom: first.bottom,
        textStart: 3,
        textEnd: 3 + first.text.trim().length,
      );
      final broken = DocumentPage(
        id: page.id,
        documentId: page.documentId,
        position: page.position,
        text: page.text,
        ocrLayout: PageOcrLayout(
          sourceText: page.ocrLayout!.sourceText,
          imageWidth: page.ocrLayout!.imageWidth,
          imageHeight: page.ocrLayout!.imageHeight,
          mappedText: page.text,
          lines: lines,
        ),
      );
      expect(identical(withRemappedLayout(broken), broken), isTrue);
    });
  });
}
