import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_reading_order.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';

// ML Kit boxes from two test documents; all text is synthetic.
OcrResult _result(List<(int, int, int, int, int)> boxes) {
  final lines = [
    for (final (index, box) in boxes.indexed)
      OcrLine(
        text: 'parça$index',
        blockIndex: box.$5,
        left: box.$1.toDouble(),
        top: box.$2.toDouble(),
        right: box.$3.toDouble(),
        bottom: box.$4.toDouble(),
      ),
  ];
  return OcrResult(lines.map((line) => line.text).join('\n'), lines: lines);
}

void _expectOrder(OcrResult raw, List<int> indices) {
  final ordered = orderOcrResult(raw);
  expect(ordered.lines, [for (final i in indices) same(raw.lines[i])]);
  expect(ordered.text, [for (final i in indices) raw.lines[i].text].join('\n'));
  expect(raw.text, raw.lines.map((line) => line.text).join('\n'));
  expect(ordered.lines.length, raw.lines.length);
  final joined = joinOcrResult(ordered);
  var last = -1;
  for (final index in indices) {
    final position = joined.indexOf(raw.lines[index].text, last + 1);
    expect(position, greaterThan(last));
    last = position;
  }
}

void main() {
  test('corrects real CV box order, including a same-row date', () {
    final raw = _result([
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
    ]);
    _expectOrder(raw, [
      0,
      5,
      1,
      2,
      3,
      4,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      15,
      14,
      16,
      22,
      17,
      18,
      19,
      20,
      21,
      23,
    ]);
  });

  test('orders the same two-column boxes from native and shuffled inputs', () {
    final raw = _result([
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
    ]);
    _expectOrder(raw, [for (var i = 0; i < raw.lines.length; i++) i]);
    final shuffledLines = [
      for (var i = 0; i < raw.lines.length; i++)
        raw.lines[(i * 13) % raw.lines.length],
    ];
    final shuffled = OcrResult(
      shuffledLines.map((line) => line.text).join('\n'),
      lines: shuffledLines,
    );
    _expectOrder(shuffled, [
      for (final line in raw.lines) shuffledLines.indexOf(line),
    ]);
  });

  test('orders same-row fragments left to right and preserves duplicates', () {
    final raw = _result([
      (500, 101, 600, 121, 0),
      (20, 100, 200, 120, 1),
      (20, 150, 200, 170, 2),
      (20, 50, 200, 70, 3),
    ]);
    _expectOrder(raw, [3, 1, 0, 2]);
    final duplicate = OcrResult(
      'aynı\naynı',
      lines: [
        OcrLine(
          text: 'aynı',
          blockIndex: 0,
          left: 0,
          top: 20,
          right: 20,
          bottom: 30,
        ),
        OcrLine(
          text: 'aynı',
          blockIndex: 1,
          left: 0,
          top: 0,
          right: 20,
          bottom: 10,
        ),
      ],
    );
    expect(orderOcrResult(duplicate).lines, [
      same(duplicate.lines[1]),
      same(duplicate.lines[0]),
    ]);
  });

  test('repeated short dates do not turn one column into two', () {
    final raw = _result([
      (20, 10, 500, 30, 0),
      (780, 10, 900, 30, 1),
      (20, 40, 650, 60, 2),
      (20, 80, 500, 100, 3),
      (780, 80, 900, 100, 4),
      (20, 110, 650, 130, 5),
      (20, 150, 500, 170, 6),
      (780, 150, 900, 170, 7),
      (20, 180, 650, 200, 8),
    ]);
    _expectOrder(raw, [for (var i = 0; i < raw.lines.length; i++) i]);
  });

  test('full-width lines separate column regions and stay in place', () {
    final boxes = [
      (20, 10, 380, 30, 0),
      (20, 60, 170, 80, 1),
      (230, 60, 380, 80, 2),
      (20, 90, 170, 110, 3),
      (230, 90, 380, 110, 4),
      (20, 120, 170, 140, 5),
      (230, 120, 380, 140, 6),
      (20, 170, 380, 190, 7),
      (20, 220, 170, 240, 8),
      (230, 220, 380, 240, 9),
      (20, 250, 170, 270, 10),
      (230, 250, 380, 270, 11),
      (20, 280, 170, 300, 12),
      (230, 280, 380, 300, 13),
      (80, 350, 320, 370, 14),
    ];
    const expected = [0, 1, 3, 5, 2, 4, 6, 7, 8, 10, 12, 9, 11, 13, 14];
    for (final scale in [1, 2, 5]) {
      _expectOrder(
        _result([
          for (final box in boxes)
            (
              box.$1 * scale,
              box.$2 * scale,
              box.$3 * scale,
              box.$4 * scale,
              box.$5,
            ),
        ]),
        expected,
      );
    }
  });

  test('keeps native text when geometry or content is inconsistent', () {
    final raw = _result([(0, 0, 10, 10, 0), (0, 20, 10, 30, 1)]);
    final mismatch = OcrResult('eksik metin', lines: raw.lines);
    expect(orderOcrResult(mismatch), same(mismatch));
    final invalid = _result([(0, 0, 10, 10, 0), (0, 20, 0, 30, 1)]);
    expect(orderOcrResult(invalid), same(invalid));
  });

  test('keeps raw paragraphs and original order when lines would move', () {
    final lines = _result([
      (0, 40, 100, 60, 0),
      (0, 0, 100, 20, 1),
      (0, 80, 100, 100, 2),
      (0, 120, 100, 140, 3),
      (0, 160, 100, 180, 4),
      (0, 200, 100, 220, 5),
    ]).lines;
    for (final separator in ['\n\n', '\r\n \t\r\n', '\r\r']) {
      final text =
          '${lines[0].text}$separator${lines.skip(1).map((l) => l.text).join('\n')}';
      final raw = OcrResult(text, lines: lines);
      final result = orderOcrResult(raw);
      expect(result, same(raw));
      expect(result.text, text);
      expect(result.lines, lines);
      expect(joinOcrResult(result), joinOcrLines(text));
      expect(joinOcrResult(result), contains('\n\n'));
    }
  });

  test(
    'does not guess where raw text differs from line text in whitespace',
    () {
      final lines = _result([(0, 40, 100, 60, 0), (0, 0, 100, 20, 1)]).lines;
      for (final text in [
        'par ça0\nparça1',
        'parça0 \nparça1',
        '\nparça0\nparça1',
      ]) {
        final raw = OcrResult(text, lines: lines);
        expect(orderOcrResult(raw), same(raw));
      }
    },
  );

  test('preserves line endings when the mapping is exact', () {
    final lines = _result([
      (0, 40, 100, 60, 0),
      (0, 0, 100, 20, 1),
      (0, 80, 100, 100, 2),
    ]).lines;
    for (final separator in ['\n', '\r\n', '\r']) {
      final raw = OcrResult(
        lines.map((line) => line.text).join(separator),
        lines: lines,
      );
      final result = orderOcrResult(raw);
      expect(result.lines, [same(lines[1]), same(lines[0]), same(lines[2])]);
      expect(result.text, 'parça1${separator}parça0${separator}parça2');
    }
  });
}
