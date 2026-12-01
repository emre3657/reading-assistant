import 'dart:math' as math;

import 'ocr_result.dart';

/// Turns printed line breaks in OCR output into reading text.
///
/// Heuristic, not exact:
/// - CRLF/CR/LF are treated alike.
/// - Blank lines separate paragraphs and are kept as one blank line. If OCR
///   already lost a paragraph boundary, it cannot be restored here.
/// - A single line break becomes a space, except before a line that starts
///   with a list marker (`-`, `•`, `*`, `–`, `1.`, `2)`), which stays on its
///   own line.
/// - A line ending with letter + hyphen followed by a line starting with a
///   lowercase letter is joined as one word without the hyphen. A real
///   hyphenated word split at the line end (for example "sosyo-\nekonomik")
///   is also joined; the two cases cannot always be told apart.
/// - Hyphens inside lines, list markers and punctuation are left alone, and
///   no characters are changed or guessed.
String joinOcrLines(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final paragraphs = normalized
      .split(RegExp(r'\n(?:[ \t]*\n)+'))
      .map(_joinParagraph)
      .where((paragraph) => paragraph.isNotEmpty);
  return paragraphs.join('\n\n');
}

/// Turns printed line breaks into reading text, using line positions to keep
/// paragraph and heading boundaries when the layout allows it.
///
/// Heuristic, never exact. Falls back to [joinOcrLines] on the raw text when
/// the layout is missing, too small, inconsistent with the text, or when the
/// text already contains blank lines. Lines keep the order provided by [result].
/// Local line heights, gaps and alignment provide evidence of headings,
/// paragraphs, list items and column changes. Uncertain boundaries retain a
/// single line break; no OCR blocks are treated as automatic paragraphs.
String joinOcrResult(OcrResult result) {
  final fallback = joinOcrLines(result.text);
  final lines = result.lines
      .where((line) => line.text.trim().isNotEmpty)
      .toList();
  if (lines.length < _minLayoutLines || !_layoutMatchesText(result, lines)) {
    return fallback;
  }

  final n = lines.length;
  final windowSize = n < _windowSize ? n : _windowSize;
  final texts = [for (final line in lines) line.text.trim()];

  // Local column measures per line; null when no reliable column exists.
  final columns = <_Column?>[
    for (var i = 0; i < n; i++)
      _columnAround(
        lines,
        (i - _windowSize ~/ 2).clamp(0, n - windowSize),
        windowSize,
      ),
  ];

  double height(int i) => lines[i].bottom - lines[i].top;

  double localHeight(int i) {
    final neighbors = <double>[];
    for (var j = math.max(0, i - 3); j <= math.min(n - 1, i + 3); j++) {
      if (j != i) neighbors.add(height(j));
    }
    return neighbors.isEmpty ? height(i) : _median(neighbors);
  }

  double gap(int before, int after) => lines[after].top - lines[before].bottom;

  bool sameRow(int i, int j) {
    final a = lines[i];
    final b = lines[j];
    final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    return overlap >= 0.5 * math.min(height(i), height(j)) &&
        (a.right <= b.left || b.right <= a.left);
  }

  bool isHeading(int i) {
    final line = lines[i];
    final text = texts[i];
    if (_endsSentence.hasMatch(text)) return false;
    if (i > 0 &&
        _endsWithSplitWord.hasMatch(texts[i - 1]) &&
        _startsLowercase.hasMatch(text)) {
      return false;
    }
    if ((i > 0 && sameRow(i - 1, i)) || (i + 1 < n && sameRow(i, i + 1))) {
      return false;
    }
    final local = localHeight(i);
    final before = i == 0 ? 0.0 : gap(i - 1, i);
    final after = i == n - 1 ? 0.0 : gap(i, i + 1);
    final larger = height(i) >= 1.12 * local;
    final separated = before >= 0.45 * local || after >= 0.45 * local;
    final column = columns[i];
    final short =
        column != null && line.right - line.left <= 1.15 * column.width;
    final isolated = before >= 0.8 * local && after >= 0.65 * local;
    return (larger && separated) || (short && isolated);
  }

  bool startsIndentedParagraph(int i) {
    final column = columns[i];
    if (i == 0 || column == null) return false;
    final previous = texts[i - 1];
    if (_endsWithSplitWord.hasMatch(previous)) return false;
    final indent = lines[i].left - column.left;
    if (indent < math.max(0.035 * column.width, 0.55 * localHeight(i))) {
      return false;
    }
    final previousIsShort =
        lines[i - 1].right <= column.right - _shortLineMin * column.width;
    return _endsSentence.hasMatch(previous) || previousIsShort;
  }

  final headings = [for (var i = 0; i < n; i++) isHeading(i)];
  final buffer = StringBuffer(texts.first);
  var inList = _startsLayoutListItem.hasMatch(texts.first);
  for (var i = 1; i < n; i++) {
    final previous = lines[i - 1];
    final current = lines[i];
    final local = localHeight(i);
    final verticalGap = gap(i - 1, i);
    final row = sameRow(i - 1, i);
    final marker = _startsLayoutListItem.hasMatch(texts[i]);
    final columnChange =
        current.top < previous.top - local &&
        (current.left >= previous.right || current.right <= previous.left);
    final previousEnded = _endsSentence.hasMatch(texts[i - 1]);
    final aligned = (current.left - previous.left).abs() <= 0.35 * local;
    final column = columns[i];
    final shortPair =
        column != null &&
        previous.right - previous.left < 0.9 * column.width &&
        current.right - current.left < 0.9 * column.width;
    final unmarkedItems =
        aligned &&
        previousEnded &&
        _endsSentence.hasMatch(texts[i]) &&
        shortPair;
    final indentedItem =
        !inList &&
        current.left - previous.left >= local &&
        _endsSentence.hasMatch(texts[i]) &&
        !_endsWithSplitWord.hasMatch(texts[i - 1]);
    final labelPair =
        aligned &&
        _hasInlineLabel.hasMatch(texts[i - 1]) &&
        _hasInlineLabel.hasMatch(texts[i]);
    final indentParagraph = !inList && startsIndentedParagraph(i);
    String separator;
    if (row) {
      separator = ' ';
    } else if (headings[i] || headings[i - 1] || columnChange) {
      separator = '\n\n';
    } else if (marker ||
        (inList && previousEnded) ||
        unmarkedItems ||
        indentedItem ||
        labelPair) {
      separator = '\n';
    } else if (indentParagraph ||
        (verticalGap >= 1.25 * local && previousEnded)) {
      separator = '\n\n';
    } else if (verticalGap >= 0.9 * local ||
        (column == null &&
            !inList &&
            !aligned &&
            !(_endsWithSplitWord.hasMatch(texts[i - 1]) &&
                _startsLowercase.hasMatch(texts[i])))) {
      separator = '\n';
    } else {
      separator = ' ';
    }
    final joinsWord =
        separator == ' ' &&
        !row &&
        _endsWithSplitWord.hasMatch(texts[i - 1]) &&
        _startsLowercase.hasMatch(texts[i]);
    if (joinsWord) {
      final accumulated = buffer.toString();
      buffer
        ..clear()
        ..write(accumulated.substring(0, accumulated.length - 1))
        ..write(texts[i]);
    } else {
      buffer
        ..write(separator)
        ..write(texts[i]);
    }
    if (headings[i] || headings[i - 1] || columnChange || separator == '\n\n') {
      inList = marker && !headings[i];
    } else if (marker || indentedItem) {
      inList = true;
    } else if (inList &&
        !row &&
        (verticalGap > local || current.left < previous.left - local)) {
      inList = false;
    }
  }
  return buffer.toString();
}

const _minLayoutLines = 6;
const _windowSize = 7;
const _shortLineMin = 0.12;

final _endsSentence = RegExp('[.!?…]["\'”»’)\\]]*\$');

class _Column {
  const _Column(this.left, this.right);

  final double left;
  final double right;

  double get width => right - left;
  double get center => (left + right) / 2;
}

/// Median left/right edge of the [size] lines starting at [start]. Null when
/// the lines do not look like a text column (fewer than half are about full
/// width and overlap the estimated column), for example scattered fragments.
_Column? _columnAround(List<OcrLine> lines, int start, int size) {
  final window = lines.sublist(start, start + size);
  final column = _Column(
    _median([for (final line in window) line.left]),
    _median([for (final line in window) line.right]),
  );
  if (column.width <= 0) return null;
  final wide = window
      .where(
        (line) =>
            line.right - line.left >= 0.8 * column.width &&
            math.min(line.right, column.right) -
                    math.max(line.left, column.left) >=
                0.5 * column.width,
      )
      .length;
  return wide * 2 >= size ? column : null;
}

double _median(List<double> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2];
}

/// The layout is used only when it describes exactly the raw text (ignoring
/// whitespace), has valid boxes, and the text has no blank-line paragraphs
/// of its own (those are handled by [joinOcrLines]).
bool _layoutMatchesText(OcrResult result, List<OcrLine> lines) {
  final normalized = result.text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  if (RegExp(r'\n[ \t]*\n').hasMatch(normalized.trim())) return false;
  for (final line in lines) {
    final values = [line.left, line.top, line.right, line.bottom];
    if (values.any((v) => !v.isFinite) ||
        line.right <= line.left ||
        line.bottom <= line.top) {
      return false;
    }
  }
  String strip(String s) => s.replaceAll(RegExp(r'\s+'), '');
  return strip(result.text) == strip(lines.map((l) => l.text).join());
}

final _endsWithSplitWord = RegExp(r'\p{L}[-\u00AD\u2010]$', unicode: true);
final _startsLowercase = RegExp(r'^\p{Ll}', unicode: true);
final _startsListItem = RegExp(r'^(?:[-•*–]|\d+[.)])\s');
final _startsLayoutListItem = RegExp(r'^(?:[-•*–]|\d+[.)])(?:\s|$)');
final _hasInlineLabel = RegExp(r'^[^:]{1,40}:\s+\S');

String _joinParagraph(String paragraph) {
  return _joinLineTexts(paragraph.split('\n'));
}

String _joinLineTexts(Iterable<String> rawLines) {
  final lines = rawLines
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty);
  final buffer = StringBuffer();
  String? previous;
  for (final line in lines) {
    if (previous == null) {
      buffer.write(line);
    } else if (_endsWithSplitWord.hasMatch(previous) &&
        _startsLowercase.hasMatch(line)) {
      final text = buffer.toString();
      buffer
        ..clear()
        ..write(text.substring(0, text.length - 1))
        ..write(line);
    } else if (_startsListItem.hasMatch(line)) {
      buffer
        ..write('\n')
        ..write(line);
    } else {
      buffer
        ..write(' ')
        ..write(line);
    }
    previous = line;
  }
  return buffer.toString();
}
