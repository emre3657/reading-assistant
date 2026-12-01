import 'dart:math' as math;

import 'ocr_result.dart';

/// Derives reading order without modifying the native OCR result. A column is
/// recognized only when several vertically separated rows support the same
/// gutter; otherwise lines are ordered as a single column. Text with paragraph
/// breaks or an uncertain mapping to the lines is left in native order.
OcrResult orderOcrResult(OcrResult result) {
  final lines = result.lines;
  if (lines.length < 2) return result;

  final separators = _lineSeparators(result);
  if (separators == null) return result;
  for (final line in lines) {
    if ([
          line.left,
          line.top,
          line.right,
          line.bottom,
        ].any((value) => !value.isFinite) ||
        line.right <= line.left ||
        line.bottom <= line.top) {
      return result;
    }
  }

  final indexed = [
    for (var i = 0; i < lines.length; i++) _IndexedLine(i, lines[i]),
  ];
  final cut = _columnCut(indexed);
  final ordered = cut == null
      ? _orderRows(indexed)
      : _orderColumns(indexed, cut);
  if (ordered.indexed.every((entry) => entry.$1 == entry.$2.index)) {
    return result;
  }
  final orderedLines = List<OcrLine>.unmodifiable(
    ordered.map((item) => item.line),
  );
  final text = StringBuffer();
  for (var i = 0; i < orderedLines.length; i++) {
    if (i > 0) text.write(separators[i - 1]);
    text.write(orderedLines[i].text);
  }
  return OcrResult(text.toString(), lines: orderedLines);
}

List<String>? _lineSeparators(OcrResult result) {
  final text = result.text;
  final separators = <String>[];
  var offset = 0;
  for (var i = 0; i < result.lines.length; i++) {
    final line = result.lines[i].text;
    if (line.trim().isEmpty ||
        line.contains('\n') ||
        line.contains('\r') ||
        !text.startsWith(line, offset)) {
      return null;
    }
    offset += line.length;
    if (i == result.lines.length - 1) {
      if (offset != text.length) return null;
    } else {
      final separator = text.startsWith('\r\n', offset)
          ? '\r\n'
          : text.startsWith('\n', offset)
          ? '\n'
          : text.startsWith('\r', offset)
          ? '\r'
          : null;
      if (separator == null) return null;
      separators.add(separator);
      offset += separator.length;
    }
  }
  return separators;
}

class _IndexedLine {
  const _IndexedLine(this.index, this.line);

  final int index;
  final OcrLine line;

  double get centerY => (line.top + line.bottom) / 2;
}

bool _sameRow(OcrLine a, OcrLine b) {
  final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  return overlap >= 0.5 * math.min(a.bottom - a.top, b.bottom - b.top);
}

bool _horizontallySeparate(OcrLine a, OcrLine b) =>
    a.right <= b.left || b.right <= a.left;

List<_IndexedLine> _orderRows(List<_IndexedLine> lines) {
  final byTop = [...lines]
    ..sort((a, b) {
      final top = a.line.top.compareTo(b.line.top);
      return top != 0 ? top : a.index.compareTo(b.index);
    });
  final ordered = <_IndexedLine>[];
  final row = <_IndexedLine>[];
  void flushRow() {
    row.sort((a, b) => a.line.left.compareTo(b.line.left));
    ordered.addAll(row);
    row.clear();
  }

  for (final item in byTop) {
    if (row.isNotEmpty &&
        !row.every(
          (other) =>
              _sameRow(item.line, other.line) &&
              _horizontallySeparate(item.line, other.line),
        )) {
      flushRow();
    }
    row.add(item);
  }
  flushRow();
  return ordered;
}

class _GutterEvidence {
  const _GutterEvidence(this.left, this.right);

  final _IndexedLine left;
  final _IndexedLine right;
}

double? _columnCut(List<_IndexedLine> lines) {
  final heights = [for (final item in lines) item.line.bottom - item.line.top]
    ..sort();
  final typicalHeight = heights[heights.length ~/ 2];
  final leftEdge = lines.map((item) => item.line.left).reduce(math.min);
  final rightEdge = lines.map((item) => item.line.right).reduce(math.max);
  final minimumColumnLineWidth = (rightEdge - leftEdge) * 0.2;
  final evidence = <_GutterEvidence>[];
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      final a = lines[i];
      final b = lines[j];
      if (!_sameRow(a.line, b.line)) continue;
      final left = a.line.left <= b.line.left ? a : b;
      final right = identical(left, a) ? b : a;
      if (left.line.right - left.line.left >= minimumColumnLineWidth &&
          right.line.right - right.line.left >= minimumColumnLineWidth &&
          right.line.left - left.line.right >= typicalHeight * 0.5) {
        evidence.add(_GutterEvidence(left, right));
      }
    }
  }

  double? bestCut;
  var bestScore = 0;
  for (final candidate in evidence) {
    final cut = (candidate.left.line.right + candidate.right.line.left) / 2;
    final matching = evidence.where(
      (pair) => pair.left.line.right <= cut && pair.right.line.left >= cut,
    );
    final left = <int>{};
    final right = <int>{};
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final pair in matching) {
      left.add(pair.left.index);
      right.add(pair.right.index);
      final y = (pair.left.centerY + pair.right.centerY) / 2;
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    final score = math.min(left.length, right.length);
    if (score >= 3 && maxY - minY >= 3 * typicalHeight && score > bestScore) {
      bestCut = cut;
      bestScore = score;
    }
  }
  return bestCut;
}

List<_IndexedLine> _orderColumns(List<_IndexedLine> lines, double cut) {
  final spanning = [
    for (final item in lines)
      if (item.line.left < cut && item.line.right > cut) item,
  ]..sort((a, b) => a.centerY.compareTo(b.centerY));
  final remainder = [
    for (final item in lines)
      if (item.line.right <= cut || item.line.left >= cut) item,
  ];
  final ordered = <_IndexedLine>[];

  void appendBand(double endY) {
    final band = remainder.where((item) => item.centerY < endY).toList();
    remainder.removeWhere((item) => item.centerY < endY);
    ordered.addAll(
      _orderRows(band.where((item) => item.line.right <= cut).toList()),
    );
    ordered.addAll(
      _orderRows(band.where((item) => item.line.left >= cut).toList()),
    );
  }

  for (final item in spanning) {
    appendBand(item.centerY);
    ordered.add(item);
  }
  appendBand(double.infinity);
  return ordered;
}
