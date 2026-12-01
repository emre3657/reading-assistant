import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_reading_order.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';

// Native ML Kit boxes and block indices; text below is synthetic.
const cv = [
  (211, 40, 847, 118, 0),
  (58, 235, 462, 269, 1),
  (58, 313, 855, 343, 2),
  (58, 352, 993, 380, 2),
  (57, 428, 244, 469, 3),
  (285, 143, 769, 189, 4),
  (57, 509, 626, 545, 5),
  (58, 558, 396, 582, 5),
  (79, 606, 652, 636, 6),
  (112, 648, 724, 676, 6),
  (112, 687, 656, 717, 6),
  (58, 759, 424, 798, 7),
  (58, 809, 450, 837, 8),
  (111, 856, 527, 884, 9),
  (57, 971, 201, 1009, 10),
  (111, 897, 679, 925, 11),
  (58, 1053, 402, 1082, 12),
  (58, 1089, 300, 1116, 12),
  (57, 1169, 276, 1209, 13),
  (103, 1250, 621, 1279, 14),
  (102, 1291, 566, 1320, 14),
  (102, 1332, 496, 1361, 15),
  (844, 1054, 1001, 1079, 16),
  (201, 1412, 855, 1449, 17),
];

const columns = [
  (73, 82, 983, 188, 0),
  (81, 214, 973, 265, 1),
  (52, 333, 341, 397, 2),
  (51, 420, 332, 465, 3),
  (52, 480, 436, 522, 3),
  (50, 531, 345, 566, 3),
  (52, 586, 419, 626, 3),
  (52, 644, 486, 684, 3),
  (52, 696, 370, 738, 3),
  (69, 750, 480, 795, 3),
  (50, 799, 307, 845, 3),
  (51, 850, 426, 897, 3),
  (52, 954, 488, 1006, 4),
  (52, 1036, 487, 1076, 5),
  (51, 1083, 469, 1132, 5),
  (51, 1137, 420, 1181, 5),
  (50, 1188, 412, 1237, 5),
  (52, 1249, 476, 1281, 5),
  (52, 1304, 170, 1334, 5),
  (563, 337, 907, 395, 6),
  (563, 427, 980, 468, 7),
  (564, 482, 931, 524, 7),
  (564, 538, 908, 578, 7),
  (562, 585, 861, 634, 7),
  (562, 643, 947, 690, 7),
  (563, 699, 989, 745, 7),
  (563, 753, 853, 796, 7),
  (563, 949, 972, 991, 8),
  (564, 1032, 931, 1065, 9),
  (564, 1086, 870, 1128, 9),
  (561, 1136, 1004, 1181, 9),
  (563, 1194, 956, 1235, 9),
  (563, 1242, 961, 1289, 9),
  (564, 1302, 990, 1342, 9),
  (319, 1412, 736, 1447, 10),
];

const recipe = [
  (78, 66, 978, 134, 0),
  (55, 270, 338, 309, 1),
  (79, 343, 643, 382, 2),
  (78, 402, 93, 435, 3),
  (130, 165, 942, 200, 4),
  (78, 457, 93, 492, 5),
  (79, 517, 93, 552, 6),
  (137, 402, 329, 439, 7),
  (140, 457, 460, 499, 8),
  (121, 517, 546, 552, 9),
  (78, 569, 366, 607, 10),
  (53, 673, 317, 725, 11),
  (59, 754, 984, 790, 12),
  (115, 797, 397, 836, 12),
  (57, 864, 935, 900, 13),
  (116, 906, 397, 946, 13),
  (57, 972, 971, 1007, 14),
  (117, 1016, 334, 1056, 14),
  (55, 1081, 971, 1116, 15),
  (118, 1125, 393, 1154, 15),
  (77, 1248, 299, 1296, 16),
  (78, 1316, 893, 1349, 17),
  (350, 1416, 705, 1446, 18),
];

const single = [
  (306, 47, 733, 88, 0),
  (47, 180, 585, 252, 1),
  (98, 299, 931, 335, 2),
  (49, 351, 971, 390, 2),
  (48, 408, 652, 443, 2),
  (98, 483, 979, 519, 3),
  (47, 537, 966, 572, 3),
  (47, 586, 981, 624, 3),
  (48, 704, 434, 755, 4),
  (98, 804, 888, 838, 5),
  (46, 859, 834, 895, 5),
  (46, 908, 536, 948, 5),
  (937, 55, 974, 81, 6),
  (93, 989, 948, 1025, 7),
  (47, 1042, 981, 1076, 7),
  (47, 1094, 738, 1129, 7),
  (49, 1256, 801, 1285, 8),
  (46, 1398, 172, 1430, 9),
  (47, 1306, 971, 1334, 10),
  (46, 1450, 601, 1480, 11),
];

const table = [
  (79, 124, 978, 178, 0),
  (49, 250, 987, 286, 1),
  (118, 370, 198, 402, 2),
  (61, 450, 216, 482, 3),
  (61, 532, 122, 564, 4),
  (60, 610, 230, 651, 5),
  (60, 776, 161, 809, 6),
  (332, 371, 413, 401, 7),
  (326, 451, 416, 481, 8),
  (327, 535, 418, 564, 9),
  (61, 689, 417, 740, 10),
  (48, 1160, 250, 1202, 11),
  (326, 613, 416, 643, 12),
  (327, 777, 418, 806, 13),
  (73, 910, 360, 961, 14),
  (575, 368, 731, 401, 15),
  (495, 450, 726, 481, 16),
  (494, 532, 745, 572, 17),
  (493, 607, 707, 651, 18),
  (494, 688, 775, 732, 19),
  (523, 770, 676, 812, 20),
  (880, 368, 984, 402, 21),
  (917, 453, 945, 481, 22),
  (359, 1398, 715, 1431, 23),
  (919, 535, 943, 565, 24),
  (916, 615, 944, 644, 25),
  (920, 697, 944, 727, 26),
  (49, 997, 987, 1034, 27),
  (47, 1045, 745, 1079, 27),
  (919, 777, 943, 806, 28),
  (49, 1239, 1004, 1275, 29),
];

const book = [
  (0, 221, 43, 261, 0),
  (-4, 454, 38, 491, 1),
  (-2, 755, 34, 784, 2),
  (-1, 796, 32, 822, 3),
  (6, 841, 28, 862, 4),
  (12, 967, 22, 985, 5),
  (-4, 1287, 27, 1319, 6),
  (241, 86, 666, 124, 7),
  (117, 142, 821, 185, 8),
  (84, 178, 679, 215, 8),
  (115, 213, 823, 258, 9),
  (83, 254, 828, 288, 9),
  (82, 289, 254, 325, 9),
  (146, 324, 828, 360, 10),
  (81, 359, 488, 398, 10),
  (800, 112, 816, 127, 11),
  (115, 402, 833, 433, 12),
  (81, 439, 834, 469, 12),
  (80, 476, 837, 506, 12),
  (81, 523, 126, 545, 12),
  (113, 551, 839, 581, 13),
  (80, 585, 663, 622, 13),
  (113, 628, 841, 656, 14),
  (78, 660, 841, 698, 14),
  (77, 699, 373, 742, 14),
  (111, 740, 645, 775, 15),
  (111, 773, 848, 817, 16),
  (77, 814, 789, 857, 16),
  (192, 884, 733, 931, 17),
  (110, 939, 855, 989, 18),
  (76, 979, 856, 1033, 18),
  (76, 1038, 332, 1074, 18),
  (121, 1056, 862, 1115, 19),
  (84, 1096, 866, 1158, 19),
  (75, 1139, 867, 1198, 19),
  (74, 1205, 201, 1238, 19),
  (109, 1217, 871, 1284, 20),
  (74, 1260, 873, 1325, 20),
  (77, 1404, 360, 1432, 21),
  (91, 1438, 329, 1469, 22),
];

OcrResult result(
  List<(int, int, int, int, int)> boxes,
  List<String> texts, {
  double scale = 1,
}) {
  assert(boxes.length == texts.length);
  final lines = [
    for (final (i, box) in boxes.indexed)
      OcrLine(
        text: texts[i],
        blockIndex: box.$5,
        left: box.$1 * scale,
        top: box.$2 * scale,
        right: box.$3 * scale,
        bottom: box.$4 * scale,
      ),
  ];
  return orderOcrResult(
    OcrResult(lines.map((line) => line.text).join('\n'), lines: lines),
  );
}

void preservesContent(OcrResult ordered, String output) {
  String compact(String s) => s.replaceAll(RegExp(r'\s+'), '');
  expect(compact(output), compact(ordered.text));
}

void main() {
  test(
    'real two-column geometry separates headings and keeps body together',
    () {
      final texts = [
        'ANA BAŞLIK',
        'Alt başlık',
        '1. Bölüm',
        'ilk metin',
        'devam',
        'devam',
        'devam',
        'devam',
        'biter.',
        'Sonraki cümle',
        'devam eder',
        've biter.',
        '2. Bölüm',
        'ikinci metin',
        'biter.',
        'Yeni cümle',
        'devam eder.',
        'son satır',
        'biter.',
        '3. Bölüm',
        'üçüncü metin',
        'devam',
        'devam',
        'devam',
        'devam',
        'devam',
        'biter.',
        '4. Bölüm',
        'dördüncü metin',
        'devam eder.',
        'Yeni cümle',
        'devam',
        'devam',
        'biter.',
        'Alt bilgi',
      ];
      for (final scale in [0.4, 1.0, 3.0]) {
        final ordered = result(columns, texts, scale: scale);
        final output = joinOcrResult(ordered);
        expect(output, contains('ANA BAŞLIK\n\nAlt başlık\n\n1. Bölüm\n\n'));
        expect(output, contains('biter. Sonraki cümle devam eder ve biter.'));
        expect(output, contains('son satır biter.\n\n3. Bölüm'));
        for (final heading in ['2. Bölüm', '3. Bölüm', '4. Bölüm']) {
          expect(output, contains('\n\n$heading\n\n'));
        }
        expect(output, endsWith('\n\nAlt bilgi'));
        preservesContent(ordered, output);
      }
    },
  );

  test('real CV geometry keeps list lines, labels and sections separate', () {
    final ordered = result(cv, [
      'AD SOYAD',
      'ÖZET',
      'Bir metin devam',
      've burada biter.',
      'DENEYİM',
      'MESLEK',
      'Görev başlığı',
      'Tarih aralığı',
      '• Birinci görev.',
      'İkinci görev.',
      'Üçüncü görev.',
      'Staj başlığı',
      'Staj tarihi',
      'İlk staj görevi.',
      'EĞİTİM',
      'İkinci staj görevi.',
      'Eğitim bilgisi',
      'Kurum bilgisi',
      'BECERİLER',
      'Bir alan: değer',
      'İkinci alan: değer',
      'Üçüncü alan: değer',
      'Tarih',
      'Alt bilgi',
    ]);
    final output = joinOcrResult(ordered);
    expect(output, startsWith('AD SOYAD\n\nMESLEK\n\nÖZET\n\n'));
    expect(output, contains('• Birinci görev.\nİkinci görev.\nÜçüncü görev.'));
    expect(
      output,
      contains('Staj tarihi\nİlk staj görevi.\nİkinci staj görevi.'),
    );
    expect(output, contains('İkinci staj görevi.\n\nEĞİTİM\n\n'));
    expect(
      output,
      contains('Bir alan: değer\nİkinci alan: değer\nÜçüncü alan: değer'),
    );
    preservesContent(ordered, output);
  });

  test('real recipe geometry joins wrapped items, not adjacent items', () {
    final ordered = result(recipe, [
      'TARİF',
      'Malzemeler',
      '• İlk malzeme',
      '•',
      'Süre bilgisi',
      '•',
      '•',
      'İkinci malzeme',
      'Üçüncü malzeme',
      'Dördüncü malzeme',
      '• Son malzeme',
      'Yapılışı',
      '1. Birinci adım',
      'devam eder.',
      '2. İkinci adım',
      'devam eder.',
      '3. Üçüncü adım',
      'devam eder.',
      '4. Dördüncü adım',
      'devam eder.',
      'Not',
      'Açıklama cümlesi.',
      'Alt bilgi',
    ]);
    final output = joinOcrResult(ordered);
    expect(
      output,
      contains('• İlk malzeme\n• İkinci malzeme\n• Üçüncü malzeme'),
    );
    expect(
      output,
      contains('1. Birinci adım devam eder.\n2. İkinci adım devam eder.'),
    );
    expect(output, contains('4. Dördüncü adım devam eder.\n\nNot\n\n'));
    preservesContent(ordered, output);
  });

  test('real single-column geometry preserves paragraphs and footnotes', () {
    final ordered = result(single, [
      'ÜST BAŞLIK',
      'Başlık',
      'Birinci paragraf',
      'devam',
      'biter.',
      'İkinci paragraf',
      'devam',
      'biter.',
      'Ara başlık',
      'Üçüncü paragraf',
      'devam',
      'biter.',
      '25',
      'Dördüncü paragraf',
      'devam',
      'biter.',
      '1. İlk dipnot.',
      'Kaynak',
      '2. İkinci dipnot.',
      'Kaynak bilgisi.',
    ]);
    final output = joinOcrResult(ordered);
    expect(
      output,
      contains('Birinci paragraf devam biter.\n\nİkinci paragraf'),
    );
    expect(output, contains('\n\nAra başlık\n\nÜçüncü paragraf'));
    expect(output, contains('1. İlk dipnot.\n2. İkinci dipnot.'));
    expect(output, contains('\n\nKaynak\n\nKaynak bilgisi.'));
    preservesContent(ordered, output);
  });

  test('real table and photographed book geometry lose or reorder no text', () {
    for (final boxes in [table, book]) {
      final ordered = result(boxes, [
        for (var i = 0; i < boxes.length; i++) 'öğe$i',
      ]);
      final output = joinOcrResult(ordered);
      preservesContent(ordered, output);
      expect(
        RegExp(r'öğe\d+').allMatches(output).map((m) => m.group(0)).toList(),
        ordered.lines.map((line) => line.text).toList(),
      );
    }
  });

  test('photographed book footnotes remain present and separate', () {
    final texts = [for (var i = 0; i < book.length; i++) 'öğe$i'];
    texts[37] = 'Son cümle.';
    texts[38] = '10. İlk dipnot.';
    texts[39] = 'İkinci kaynak.';
    final ordered = result(book, texts);
    final output = joinOcrResult(ordered);
    expect(output, contains('\n10. İlk dipnot.'));
    expect(output, contains('İkinci kaynak.'));
    preservesContent(ordered, output);
  });
}
