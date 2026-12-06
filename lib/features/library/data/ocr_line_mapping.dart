import 'document_page.dart';
import 'page_ocr_layout.dart';

/// Character range of one OCR line inside the page text, or nulls when the
/// line cannot be tied to the text reliably.
typedef OcrLineRange = ({int? start, int? end});

final _endsWithSplitWord = RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true);
final _startsLowercase = RegExp(r'^\p{Ll}', unicode: true);

bool _isTextWhitespace(int unit) =>
    unit == 0x20 ||
    unit == 0x09 ||
    unit == 0x0A ||
    unit == 0x0D ||
    unit == 0xA0;

/// Walks the lines in order with one forward cursor over [pageText]. It never
/// searches ahead, so a repeated phrase cannot capture a line. A line that
/// ends with a hyphen and continues in the next lowercase line was joined by
/// the formatter; neither half gets a range, and the walk continues after the
/// join, including chains of several joined lines. The first line that does
/// not match makes all later lines unmapped.
List<OcrLineRange> mapOcrLinesToText(List<String> lineTexts, String pageText) {
  final result = <OcrLineRange>[];
  var cursor = 0;
  var reliable = true;
  var joinedToPrevious = false;
  for (var index = 0; index < lineTexts.length; index++) {
    int? start;
    int? end;
    final content = lineTexts[index].trim();
    if (reliable && content.isNotEmpty) {
      var match = cursor;
      while (!joinedToPrevious &&
          match < pageText.length &&
          _isTextWhitespace(pageText.codeUnitAt(match))) {
        match++;
      }
      if (pageText.startsWith(content, match)) {
        if (!joinedToPrevious) {
          start = match;
          end = match + content.length;
        }
        cursor = match + content.length;
        joinedToPrevious = false;
      } else if (_joinsNextLine(lineTexts, index, content, pageText, match)) {
        cursor = match + content.length - 1;
        joinedToPrevious = true;
      } else {
        reliable = false;
      }
    }
    result.add((start: start, end: end));
  }
  return result;
}

bool _joinsNextLine(
  List<String> lineTexts,
  int index,
  String content,
  String pageText,
  int match,
) {
  if (index + 1 >= lineTexts.length || !_endsWithSplitWord.hasMatch(content)) {
    return false;
  }
  final next = lineTexts[index + 1].trim();
  if (!_startsLowercase.hasMatch(next)) return false;
  // The next line may itself end with a hyphen of a longer chain; only its
  // body must follow here, and its own turn verifies the rest.
  final nextBody = _endsWithSplitWord.hasMatch(next)
      ? next.substring(0, next.length - 1)
      : next;
  return pageText.startsWith(
    content.substring(0, content.length - 1) + nextBody,
    match,
  );
}

/// Re-derives missing line ranges of a stored layout without writing anything.
/// Only layouts whose snapshot equals the page text qualify, every stored
/// range must agree with the re-derived one, and each new range is checked to
/// cover exactly its own line text.
PageOcrLayout? remappedLayout(DocumentPage page) {
  final layout = page.ocrLayout;
  if (layout == null || layout.mappedText != page.text) return layout;
  final derived = mapOcrLinesToText([
    for (final line in layout.lines) line.text,
  ], page.text);
  var changed = false;
  final lines = <PageOcrLine>[];
  for (var i = 0; i < layout.lines.length; i++) {
    final line = layout.lines[i];
    final range = derived[i];
    final storedStart = line.textStart;
    final storedEnd = line.textEnd;
    if (storedStart != null || storedEnd != null) {
      if (storedStart != range.start || storedEnd != range.end) return layout;
      lines.add(line);
      continue;
    }
    final start = range.start;
    final end = range.end;
    if (start == null ||
        end == null ||
        page.text.substring(start, end) != line.text.trim()) {
      lines.add(line);
      continue;
    }
    changed = true;
    lines.add(
      PageOcrLine(
        text: line.text,
        blockIndex: line.blockIndex,
        left: line.left,
        top: line.top,
        right: line.right,
        bottom: line.bottom,
        textStart: start,
        textEnd: end,
      ),
    );
  }
  if (!changed) return layout;
  return PageOcrLayout(
    sourceText: layout.sourceText,
    imageWidth: layout.imageWidth,
    imageHeight: layout.imageHeight,
    lines: List.unmodifiable(lines),
    mappedText: layout.mappedText,
  );
}

/// The page with its layout ranges re-derived where possible.
DocumentPage withRemappedLayout(DocumentPage page) {
  final layout = remappedLayout(page);
  if (identical(layout, page.ocrLayout)) return page;
  return DocumentPage(
    id: page.id,
    documentId: page.documentId,
    position: page.position,
    text: page.text,
    ocrLayout: layout,
  );
}
