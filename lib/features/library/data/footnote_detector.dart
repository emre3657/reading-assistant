import 'dart:math' as math;

import '../../listening/services/sentence_splitter.dart';
import 'document_page.dart';
import 'page_ocr_layout.dart';

/// One verified line of a detected footnote.
class FootnoteLine {
  const FootnoteLine({
    required this.text,
    required this.range,
    required this.centerX,
    required this.centerY,
  });

  final String text;
  final SentenceSpan range;
  final double centerX;
  final double centerY;
}

/// A numbered note at the bottom of a page. [lines] are in text order and
/// every one has a range that equals its own line text; the notes' ranges
/// are kept apart, so text between them is never covered.
class DetectedFootnote {
  const DetectedFootnote({
    required this.pageId,
    required this.pageNumber,
    required this.marker,
    required this.lines,
  });

  final int pageId;
  final int pageNumber;

  /// The marker exactly as recognized; it is never corrected.
  final String marker;
  final List<FootnoteLine> lines;
}

enum FootnoteIssue {
  /// No layout evidence that the lines form a block apart from the body.
  weakLayoutEvidence,

  /// A line of the note has no verified text range.
  unmappedLine,

  /// The visual order of the note's lines differs from the text order.
  textOrderMismatch,

  /// The text after the note does not continue with the next note, so line
  /// ownership between neighbours is uncertain.
  ambiguousNeighbour,
}

class UnresolvedFootnote {
  const UnresolvedFootnote({
    required this.pageId,
    required this.pageNumber,
    required this.marker,
    required this.preview,
    required this.issue,
  });

  final int pageId;
  final int pageNumber;
  final String marker;
  final String preview;
  final FootnoteIssue issue;
}

class FootnoteScan {
  const FootnoteScan(this.notes, this.unresolved);

  final List<DetectedFootnote> notes;
  final List<UnresolvedFootnote> unresolved;
}

// A marker followed by text: "11. Text", "15 Text" or "150Text".
final _inlineMarker = RegExp(
  r'^(\d{1,3})(?:\s*[.)\]]\s*|\s+|(?=\p{L}))(\S.*)$',
  unicode: true,
);
final _detachedMarker = RegExp(r'^(\d{1,3})[.)\]]?$');
final _restLooksNumeric = RegExp(r'^[\d%:/,]');
final _digitsOnly = RegExp(r'^\d+[.)\]]?$');

/// Notes are accepted only with layout evidence: their characters are
/// clearly narrower than those of the body text. A marker at the bottom of a
/// page is never enough on its own.
const _smallTypeRatio = 0.88;

class _Line {
  _Line(this.index, this.source, this.text, this.range);

  final int index;
  final PageOcrLine source;
  final String text;
  final SentenceSpan? range;

  double get left => source.left;
  double get right => source.right;
  double get top => source.top;
  double get bottom => source.bottom;
  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
}

class _Row {
  _Row(List<_Line> lines)
    : lines = ([...lines]..sort((a, b) => a.left.compareTo(b.left))),
      centerY =
          lines.fold<double>(0, (sum, line) => sum + line.centerY) /
          lines.length;

  final List<_Line> lines;
  final double centerY;

  _Line get leader => lines.first;
}

class _Note {
  _Note(this.rows, this.marker);

  final List<_Row> rows;
  final String marker;

  List<_Line> get lines => [for (final row in rows) ...row.lines];
}

/// Finds numbered footnotes in the bottom block of one page. [page] should
/// already carry re-derived line ranges (see `withRemappedLayout`).
FootnoteScan scanPageFootnotes(DocumentPage page) {
  const none = FootnoteScan([], []);
  final layout = page.ocrLayout;
  if (layout == null ||
      layout.mappedText != page.text ||
      layout.imageWidth <= 0 ||
      layout.imageHeight <= 0) {
    return none;
  }
  final all = <_Line>[];
  for (var i = 0; i < layout.lines.length; i++) {
    final source = layout.lines[i];
    final text = source.text.trim();
    if (text.isEmpty ||
        ![
          source.left,
          source.top,
          source.right,
          source.bottom,
        ].every((value) => value.isFinite) ||
        source.right <= source.left ||
        source.bottom <= source.top) {
      continue;
    }
    all.add(_Line(i, source, text, _verifiedRange(page, layout, source, text)));
  }
  if (all.length < 6) return none;

  // A short isolated line below everything else is the printed page number.
  final lowest = all.reduce((a, b) => a.centerY >= b.centerY ? a : b);
  final pageNumber =
      lowest.text.length <= 4 &&
          !all.any(
            (other) => !identical(other, lowest) && _overlaps(lowest, other),
          )
      ? lowest
      : null;
  final lines = [
    for (final line in all)
      if (!identical(line, pageNumber)) line,
  ];

  final extentTop = lines.map((line) => line.top).reduce(math.min);
  final extentBottom = lines.map((line) => line.bottom).reduce(math.max);
  final extentHeight = extentBottom - extentTop;
  final rows = _rows(lines);

  final markers = <int, String>{};
  for (var i = 0; i < rows.length; i++) {
    if (rows[i].centerY < extentTop + 0.5 * extentHeight) continue;
    final marker = _markerOf(rows[i]);
    if (marker != null) markers[i] = marker;
  }
  if (markers.isEmpty) return none;
  final starts = markers.keys.toList()..sort();

  final first = rows[starts.first];
  final bodyLimit = math.min(first.centerY, extentTop + 0.65 * extentHeight);
  final reference = _referenceMetrics([
    for (final row in rows.sublist(0, starts.first))
      if (row.centerY < bodyLimit) ...row.lines,
  ]);

  // A note continues only over rows that follow closely and are still in
  // small type; a heading, a source line or a footer below is not absorbed.
  final notes = <_Note>[
    for (var n = 0; n < starts.length; n++)
      _Note(
        _continuation(
          rows.sublist(starts[n], n + 1 < starts.length ? starts[n + 1] : null),
          reference,
        ),
        markers[starts[n]]!,
      ),
  ];

  UnresolvedFootnote unresolved(_Note note, FootnoteIssue issue) =>
      UnresolvedFootnote(
        pageId: page.id,
        pageNumber: page.position + 1,
        marker: note.marker,
        preview: note.lines.map((line) => line.text).join(' '),
        issue: issue,
      );

  // From the bottom up: a note counts only while everything below it is
  // also in small type, so a body list above the notes is never taken.
  final accepted = <_Note>[];
  final weak = <_Note>[];
  var stop = false;
  for (final note in notes.reversed) {
    if (!stop && reference != null && _isSmallType(note, reference.charWidth)) {
      accepted.insert(0, note);
    } else {
      stop = true;
      weak.add(note);
    }
  }
  // A lone note needs a second sign of a separate block: clear vertical room
  // above it. Several consecutive small-type numbered items support each
  // other.
  if (accepted.length == 1 && reference != null) {
    final index = rows.indexOf(accepted.first.rows.first);
    final gap = index == 0
        ? null
        : accepted.first.rows.first.lines
                  .map((line) => line.top)
                  .reduce(math.min) -
              rows[index - 1].lines.map((line) => line.bottom).reduce(math.max);
    if (gap == null || gap < 0.25 * reference.height) {
      weak.addAll(accepted);
      accepted.clear();
    }
  }

  final located = [
    for (final line in all)
      if (line.range != null) line,
  ]..sort((a, b) => a.range!.start.compareTo(b.range!.start));

  final detected = <DetectedFootnote>[];
  final issues = <UnresolvedFootnote>[
    for (final note in weak) unresolved(note, FootnoteIssue.weakLayoutEvidence),
  ];
  for (var n = 0; n < accepted.length; n++) {
    final note = accepted[n];
    final nextLeader = n + 1 < accepted.length
        ? accepted[n + 1].rows.first.leader
        : null;
    final problem = _verify(
      page.text,
      note,
      located,
      nextLeader: nextLeader,
      pageNumber: pageNumber,
      apartGap: reference!.height,
    );
    if (problem != null) {
      issues.add(unresolved(note, problem));
      continue;
    }
    final ordered = [...note.lines]
      ..sort((a, b) => a.range!.start.compareTo(b.range!.start));
    detected.add(
      DetectedFootnote(
        pageId: page.id,
        pageNumber: page.position + 1,
        marker: note.marker,
        lines: [
          for (final line in ordered)
            FootnoteLine(
              text: line.text,
              range: line.range!,
              centerX: line.centerX,
              centerY: line.centerY,
            ),
        ],
      ),
    );
  }
  return FootnoteScan(detected, issues);
}

SentenceSpan? _verifiedRange(
  DocumentPage page,
  PageOcrLayout layout,
  PageOcrLine line,
  String text,
) {
  final start = line.textStart;
  final end = line.textEnd;
  if (start == null ||
      end == null ||
      start < 0 ||
      end <= start ||
      end > page.text.length ||
      line.left < 0 ||
      line.top < 0 ||
      line.right > layout.imageWidth ||
      line.bottom > layout.imageHeight ||
      page.text.substring(start, end) != text) {
    return null;
  }
  return SentenceSpan(start, end);
}

bool _overlaps(_Line a, _Line b) {
  final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  return overlap >= 0.4 * math.min(a.height, b.height);
}

bool _sameRow(_Line a, _Line b) {
  if (!_overlaps(a, b)) return false;
  final gap = math.max(a.left - b.right, b.left - a.right);
  return gap >= -0.3 * math.min(a.height, b.height) &&
      gap <= 4 * math.max(a.height, b.height);
}

List<_Row> _rows(List<_Line> lines) {
  final parent = List<int>.generate(lines.length, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      if (_sameRow(lines[i], lines[j])) parent[find(i)] = find(j);
    }
  }
  final groups = <int, List<_Line>>{};
  for (var i = 0; i < lines.length; i++) {
    groups.putIfAbsent(find(i), () => []).add(lines[i]);
  }
  return [for (final group in groups.values) _Row(group)]
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
}

String? _markerOf(_Row row) {
  final leader = row.leader;
  final inline = _inlineMarker.firstMatch(leader.text);
  if (inline != null && !_restLooksNumeric.hasMatch(inline.group(2)!)) {
    return inline.group(1);
  }
  // A marker on its own line with its text beside it.
  final detached = _detachedMarker.firstMatch(leader.text);
  if (detached != null && row.lines.length >= 2) {
    final text = row.lines[1];
    if (!_digitsOnly.hasMatch(text.text)) return detached.group(1);
  }
  return null;
}

/// Median character width and line height of the full-width body lines.
({double charWidth, double height})? _referenceMetrics(List<_Line> body) {
  final long = [
    for (final line in body)
      if (line.text.length >= 20) line,
  ];
  if (long.length < 3) return null;
  final widest = long.map((line) => line.width).reduce(math.max);
  final full = [
    for (final line in long)
      if (line.width >= 0.85 * widest) line,
  ];
  if (full.length < 3) return null;
  return (
    charWidth: _median([
      for (final line in full) line.width / line.text.length,
    ]),
    height: _median([for (final line in full) line.height]),
  );
}

bool _isSmallType(_Note note, double bodyCharWidth) {
  final ratios = [
    for (final line in note.lines)
      if (line.text.length >= 8) line.width / line.text.length / bodyCharWidth,
  ];
  return ratios.isNotEmpty && _median(ratios) <= _smallTypeRatio;
}

double _rowTop(_Row row) => row.lines.map((line) => line.top).reduce(math.min);

double _rowBottom(_Row row) =>
    row.lines.map((line) => line.bottom).reduce(math.max);

/// The rows of one note: its marker row and the following rows as long as
/// each lies within one body line height of the one before and is not in
/// body-size type. Rows beyond that are not part of the note.
List<_Row> _continuation(
  List<_Row> segment,
  ({double charWidth, double height})? reference,
) {
  if (reference == null) return segment;
  final kept = [segment.first];
  for (final row in segment.skip(1)) {
    final ratios = [
      for (final line in row.lines)
        if (line.text.length >= 8)
          line.width / line.text.length / reference.charWidth,
    ];
    final bodySize = ratios.isNotEmpty && _median(ratios) > 0.95;
    if (_rowTop(row) - _rowBottom(kept.last) > reference.height || bodySize) {
      break;
    }
    kept.add(row);
  }
  return kept;
}

double _median(List<double> values) {
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// A note is accepted only when all of its lines are verified, their text
/// order equals their visual order with nothing but whitespace between them,
/// and the text after it continues with the next note, the page number, or a
/// line clearly apart below it (a heading, source line or footer).
FootnoteIssue? _verify(
  String text,
  _Note note,
  List<_Line> located, {
  required _Line? nextLeader,
  required _Line? pageNumber,
  required double apartGap,
}) {
  final lines = note.lines;
  if (lines.any((line) => line.range == null)) {
    return FootnoteIssue.unmappedLine;
  }
  for (var i = 1; i < lines.length; i++) {
    final previous = lines[i - 1].range!;
    final current = lines[i].range!;
    if (current.start < previous.end ||
        text.substring(previous.end, current.start).trim().isNotEmpty) {
      return FootnoteIssue.textOrderMismatch;
    }
  }
  final lastEnd = lines.last.range!.end;
  _Line? successor;
  for (final line in located) {
    if (line.range!.start >= lastEnd) {
      successor = line;
      break;
    }
  }
  if (successor == null) {
    return text.substring(lastEnd).trim().isEmpty
        ? null
        : FootnoteIssue.ambiguousNeighbour;
  }
  if (text.substring(lastEnd, successor.range!.start).trim().isNotEmpty) {
    return FootnoteIssue.ambiguousNeighbour;
  }
  final noteBottom = note.rows.map(_rowBottom).reduce(math.max);
  final continues =
      identical(successor, nextLeader) ||
      identical(successor, pageNumber) ||
      successor.top - noteBottom >= apartGap;
  return continues ? null : FootnoteIssue.ambiguousNeighbour;
}
