import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/ocr_line_mapping.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';

import 'footnote_real_geometry.dart';

OcrLine fixtureLine(FixtureLine line, {String? text}) => OcrLine(
  text: text ?? line.$6,
  blockIndex: line.$5,
  left: line.$1.toDouble(),
  top: line.$2.toDouble(),
  right: line.$3.toDouble(),
  bottom: line.$4.toDouble(),
);

/// A stored page built like saving builds it: the formatter text first, then
/// the shared line mapping against exactly that text.
DocumentPage pageFromLines(
  int id,
  int position,
  List<OcrLine> lines, {
  required int width,
  required int height,
}) {
  final raw = lines.map((line) => line.text).join('\n');
  final text = joinOcrResult(OcrResult(raw, lines: lines));
  final ranges = mapOcrLinesToText([for (final line in lines) line.text], text);
  return DocumentPage(
    id: id,
    documentId: 7,
    position: position,
    text: text,
    ocrLayout: PageOcrLayout(
      sourceText: raw,
      imageWidth: width,
      imageHeight: height,
      mappedText: text,
      lines: [
        for (var i = 0; i < lines.length; i++)
          PageOcrLine.fromOcr(
            lines[i],
            textStart: ranges[i].start,
            textEnd: ranges[i].end,
          ),
      ],
    ),
  );
}

/// One of the twelve real photographed pages (1-based).
List<OcrLine> realLines(int pageNumber) => [
  for (final line in realFootnotePages[pageNumber - 1].lines) fixtureLine(line),
];

DocumentPage realFootnotePage(int pageNumber, {int? id, int? position}) {
  final fixture = realFootnotePages[pageNumber - 1];
  return pageFromLines(
    id ?? 100 + pageNumber,
    position ?? pageNumber - 1,
    realLines(pageNumber),
    width: fixture.width,
    height: fixture.height,
  );
}

/// A copy of a real page with some line texts replaced and others dropped.
DocumentPage variantPage(
  int pageNumber, {
  Map<int, String> texts = const {},
  Set<int> drop = const {},
  int? id,
}) {
  final fixture = realFootnotePages[pageNumber - 1];
  final lines = <OcrLine>[
    for (var i = 0; i < fixture.lines.length; i++)
      if (!drop.contains(i)) fixtureLine(fixture.lines[i], text: texts[i]),
  ];
  return pageFromLines(
    id ?? 200 + pageNumber,
    pageNumber - 1,
    lines,
    width: fixture.width,
    height: fixture.height,
  );
}

/// Replaces lines by text of the same marker with as many characters as the
/// box needs at the page's body character width: a body-size line.
Map<int, String> bodySizeTexts(
  int pageNumber,
  Iterable<int> indexes, {
  required Iterable<int> bodyIndexes,
}) {
  final lines = realFootnotePages[pageNumber - 1].lines;
  final widths = [
    for (final i in bodyIndexes)
      if (lines[i].$6.length >= 20)
        (lines[i].$3 - lines[i].$1) / lines[i].$6.length,
  ]..sort();
  final charWidth = widths[widths.length ~/ 2];
  return {
    for (final i in indexes)
      i:
          '${RegExp(r'^\d+').stringMatch(lines[i].$6) ?? '1'} '
          '${'a' * (((lines[i].$3 - lines[i].$1) / charWidth).round() - 4)}',
  };
}
