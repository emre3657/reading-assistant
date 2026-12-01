import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';

// ML Kit boxes in the existing reading order; all text is synthetic.
OcrResult page(
  List<(int, int, int, int, int, String)> entries, {
  double scale = 1,
}) {
  final lines = [
    for (final (l, t, r, b, block, text) in entries)
      OcrLine(
        text: text,
        blockIndex: block,
        left: l * scale,
        top: t * scale,
        right: r * scale,
        bottom: b * scale,
      ),
  ];
  return OcrResult(lines.map((line) => line.text).join('\n'), lines: lines);
}

void main() {
  test(
    'running headers remain separate with skew and adjacent page fragments',
    () {
      final samples = [
        (
          [
            (247, 157, 890, 210, 0, 'Üst bilgi'),
            (28, 210, 887, 254, 0, 'İlk gövde'),
            (28, 255, 888, 298, 0, 'devam eder'),
            (29, 304, 889, 338, 0, 'devam eder'),
            (29, 347, 655, 386, 0, 've biter.'),
            (86, 388, 886, 425, 1, 'Sonraki paragraf'),
          ],
          'Üst bilgi\n\nİlk gövde',
        ),
        (
          [
            (-1, 284, 140, 397, 0, 'Karşı sayfa'),
            (373, 362, 619, 390, 4, 'Üst bilgi'),
            (214, 386, 803, 439, 5, 'İlk gövde'),
            (-4, 415, 167, 530, 1, 'Parça'),
            (213, 419, 804, 472, 5, 'devam eder'),
            (18, 472, 145, 558, 1, 'Parça'),
            (213, 455, 802, 502, 5, 'devam eder'),
            (214, 487, 803, 536, 5, 'devam eder'),
            (214, 521, 802, 564, 5, 've biter.'),
          ],
          'Üst bilgi\n\nİlk gövde',
        ),
        (
          [
            (449, 317, 694, 334, 0, 'Üst bilgi'),
            (286, 333, 845, 407, 1, 'İlk gövde'),
            (286, 367, 845, 454, 1, 'devam eder'),
            (277, 408, 523, 442, 2, 've biter.'),
            (318, 427, 849, 495, 3, 'İkinci paragraf'),
            (282, 457, 849, 519, 3, 'devam eder'),
            (285, 492, 850, 552, 3, 've sürer.'),
            (280, 509, 851, 596, 3, 'ardından devam eder'),
          ],
          'Üst bilgi\n\nİlk gövde',
        ),
        (
          [
            (193, 127, 730, 211, 1, 'Üst bilgi'),
            (757, 154, 783, 168, 9, '203'),
            (-4, 175, 114, 258, 0, 'Karşı sayfa'),
            (176, 189, 786, 255, 1, 'İlk gövde'),
            (8, 216, 56, 256, 0, 'Parça'),
            (145, 202, 793, 301, 1, 'devam eder'),
            (39, 232, 103, 281, 0, 'Parça'),
            (-3, 244, 99, 310, 0, 'Parça'),
            (147, 246, 791, 328, 1, 'devam eder'),
            (-2, 279, 114, 351, 0, 'Parça'),
            (146, 294, 404, 362, 6, 've biter.'),
            (181, 304, 798, 394, 7, 'Sonraki paragraf'),
          ],
          'Üst bilgi 203\n\n',
        ),
      ];
      for (final (entries, boundary) in samples) {
        for (final scale in [0.4, 1.0, 3.0]) {
          final input = page(entries, scale: scale);
          final output = joinOcrResult(input);
          expect(output, contains(boundary), reason: 'scale $scale');
          expect(
            output.replaceAll(RegExp(r'\s+'), ''),
            input.text.replaceAll(RegExp(r'\s+'), ''),
          );
        }
      }
      final output = joinOcrResult(page(samples[2].$1));
      expect(output, contains('ve biter.\n\nİkinci paragraf'));
      expect(
        joinOcrResult(page(samples[1].$1)),
        contains('Karşı sayfa\n\nÜst bilgi'),
      );
    },
  );

  test('six aligned verses and the following footnote stay separate', () {
    final entries = [
      (966, 1017, 1201, 1100, 21, 'Karşı sayfa'),
      (233, 987, 1207, 1165, 13, 'Karışık algılama'),
      (239, 1062, 1035, 1130, 14, 'Önceki satır'),
      (226, 1104, 938, 1153, 15, 'Ana paragraf sürer'),
      (232, 1133, 941, 1184, 18, 'bir sonraki satır'),
      (223, 1166, 934, 1213, 18, 'devam eder ve'),
      (222, 1193, 474, 1234, 18, 'burada biter:'),
      (293, 1240, 851, 1283, 16, 'Birinci dize,'),
      (290, 1276, 837, 1326, 16, 'İkinci dize,'),
      (289, 1315, 793, 1365, 16, 'Üçüncü dize,'),
      (286, 1355, 821, 1405, 16, 'Dördüncü dize.'),
      (285, 1395, 811, 1443, 16, 'Beşinci dize,'),
      (301, 1428, 832, 1493, 17, 'Altıncı dize.'),
      (220, 1485, 721, 1546, 19, '1] Dipnot bilgisi.'),
    ];
    for (final scale in [0.4, 1.0, 3.0]) {
      final input = page(entries, scale: scale);
      final output = joinOcrResult(input);
      expect(
        output,
        contains(
          'burada biter:\n\nBirinci dize,\nİkinci dize,\nÜçüncü dize,\n'
          'Dördüncü dize.\nBeşinci dize,\nAltıncı dize.\n\n1] Dipnot bilgisi.',
        ),
      );
      expect(
        output.replaceAll(RegExp(r'\s+'), ''),
        input.text.replaceAll(RegExp(r'\s+'), ''),
      );
    }
  });

  test('short ordinary runs without sufficient evidence remain joined', () {
    final input = page([
      (0, 0, 700, 40, 0, 'Metin başlar ve'),
      (0, 45, 700, 85, 0, 'devam eder ve'),
      (0, 90, 700, 130, 0, 'ilerlemeyi sürdürür'),
      (0, 135, 250, 175, 0, 've biter:'),
      (50, 180, 600, 220, 1, 'Bir satır'),
      (50, 225, 600, 265, 1, 'ikinci satır'),
      (50, 270, 600, 310, 1, 'üçüncü satır'),
      (50, 315, 600, 355, 1, 'dördüncü satır'),
      (0, 360, 700, 400, 2, 'sonraki metin'),
    ]);
    expect(
      joinOcrResult(input),
      contains('Bir satır ikinci satır üçüncü satır dördüncü satır'),
    );
  });

  test('small centered page number is separated despite no sentence end', () {
    final input = page([
      (283, 1307, 779, 1383, 7, 'Metin devam eder.'),
      (-1, 1373, 134, 1460, 1, 'Karşı sayfa'),
      (323, 1372, 801, 1439, 8, 'Yeni paragraf'),
      (-2, 1420, 134, 1504, 1, 'Parça'),
      (289, 1407, 805, 1486, 8, 'devam eder'),
      (1, 1462, 137, 1548, 1, 'Parça'),
      (292, 1448, 809, 1529, 8, 've sürer'),
      (551, 1550, 562, 1569, 9, '9'),
    ]);
    final output = joinOcrResult(input);
    expect(output, contains('ve sürer\n\n9'));
    expect(
      output.replaceAll(RegExp(r'\s+'), ''),
      input.text.replaceAll(RegExp(r'\s+'), ''),
    );
  });

  test('a short top line and an inline number are not page furniture', () {
    final input = page([
      (40, 0, 500, 35, 0, 'Kısa bir giriş cümlesi.'),
      (40, 40, 860, 80, 0, 'Normal metin burada devam eder'),
      (40, 85, 860, 125, 0, 've sayısal veriyi açıklar'),
      (40, 130, 400, 170, 0, 'Toplam'),
      (430, 130, 450, 155, 1, '9'),
      (40, 175, 860, 215, 0, 'sonraki satır devam eder'),
      (40, 220, 860, 260, 0, 've burada son bulur.'),
    ]);
    final output = joinOcrResult(input);
    expect(output, startsWith('Kısa bir giriş cümlesi. Normal metin'));
    expect(output, contains('Toplam 9 sonraki satır'));
  });
}
