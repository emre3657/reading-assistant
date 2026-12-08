import 'dart:math' as math;

import '../../listening/services/sentence_splitter.dart';
import 'document_page.dart';
import 'footnote_detector.dart';
import 'ocr_line_mapping.dart';
import 'page_ocr_layout.dart';

class HeaderOccurrence {
  const HeaderOccurrence({
    required this.pageId,
    required this.pageNumber,
    required this.text,
    required this.centerX,
    required this.centerY,
    required this.range,
  });

  final int pageId;
  final int pageNumber;
  final String text;
  final double centerX;
  final double centerY;
  final SentenceSpan range;
}

class HeaderCandidate {
  const HeaderCandidate({
    required this.decision,
    required this.occurrences,
    this.isAmbiguous = false,
  });

  final HeaderDecision decision;
  final List<HeaderOccurrence> occurrences;
  final bool isAmbiguous;
}

class HeaderAnalysis {
  const HeaderAnalysis({required this.candidates, required this.decisions});

  final List<HeaderCandidate> candidates;
  final List<HeaderDecision> decisions;

  List<SentenceSpan> excludedRanges(int pageId) {
    final excludedByKey = {
      for (final decision in decisions) decision.key: decision.excluded,
    };
    final ranges = <SentenceSpan>[];
    for (final candidate in candidates) {
      final groupExcluded = excludedByKey[candidate.decision.key] ?? false;
      for (final occurrence in candidate.occurrences) {
        if (occurrence.pageId != pageId) continue;
        // A page number can be decided on its own; without its own decision
        // it follows the group decision (older saved approvals).
        final excluded = candidate.decision.kind == 'page_number'
            ? excludedByKey[pageNumberItemKey(occurrence)] ?? groupExcluded
            : groupExcluded;
        if (excluded) ranges.add(occurrence.range);
      }
    }
    return ranges..sort((a, b) => a.start.compareTo(b.start));
  }
}

/// Key of the decision about a single detected page number. It is tied to the
/// page, the text range and the number, so it never applies to anything else.
String pageNumberItemKey(HeaderOccurrence occurrence) =>
    'page-number-item:${occurrence.pageId}:${occurrence.range.start}:'
    '${occurrence.range.end}:${_stableHash(_normalizeHeader(occurrence.text))}';

Set<String> undecidedExclusionKeys(
  Iterable<HeaderCandidate> candidates,
  Iterable<HeaderDecision> savedDecisions,
) {
  final saved = {for (final decision in savedDecisions) decision.key: decision};
  final result = <String>{};
  for (final candidate in candidates) {
    final group = saved[candidate.decision.key];
    if (candidate.decision.kind != 'page_number') {
      if (group == null) result.add(candidate.decision.key);
      continue;
    }
    final itemKeys = candidate.occurrences.map(pageNumberItemKey).toSet();
    // Older group decisions predate per-number keys; newer false groups are
    // only review markers and do not decide subsequently detected numbers.
    final legacyGroup =
        group != null &&
        (group.excluded ||
            RegExp(r'^page-number:(left|right):\d+$').hasMatch(group.key));
    if (!legacyGroup) {
      result.addAll(itemKeys.where((key) => !saved.containsKey(key)));
    }
  }
  return result;
}

HeaderAnalysis analyzeRepeatedHeaders({
  required List<DocumentPage> pages,
  required List<HeaderDecision> savedDecisions,
}) {
  // Older records may lack ranges because of an earlier mapping limitation;
  // they are re-derived here, in memory only, and only when verifiable.
  pages = [for (final page in pages) withRemappedLayout(page)];
  final headerLines = <_LocatedLine>[];
  final numberLines = <_LocatedLine>[];
  for (final page in [
    ...pages,
  ]..sort((a, b) => a.position.compareTo(b.position))) {
    final layout = page.ocrLayout;
    if (layout == null || layout.mappedText != page.text) continue;
    for (final line in layout.lines) {
      final located = _locateLine(page, page.position + 1, layout, line);
      if (located == null) continue;
      final top = line.top / layout.imageHeight;
      final height = (line.bottom - line.top) / layout.imageHeight;
      if (top < 0 || top > 0.18 || height <= 0 || height > 0.07) continue;
      final centerX = (line.left + line.right) / (2 * layout.imageWidth);
      final centerY = (line.top + line.bottom) / (2 * layout.imageHeight);
      final normalized = _normalizeHeader(line.text);
      if (normalized.isEmpty) continue;
      if (RegExp(r'^[0-9]{1,4}$').hasMatch(line.text.trim())) {
        if (centerX <= 0.18 || centerX >= 0.82) {
          numberLines.add(
            _LocatedLine(
              pageId: page.id,
              pageNumber: page.position + 1,
              text: line.text.trim(),
              normalized: normalized,
              centerX: centerX,
              centerY: centerY,
              occurrence: located,
            ),
          );
        }
      } else {
        headerLines.add(
          _LocatedLine(
            pageId: page.id,
            pageNumber: page.position + 1,
            text: line.text.trim(),
            normalized: normalized,
            centerX: centerX,
            centerY: centerY,
            occurrence: located,
          ),
        );
      }
    }
  }

  final textCandidates = _textCandidates(headerLines);
  final spots = _layoutNumberSpots(pages, textCandidates);
  final spotRanges = spots.map((spot) => _rangeKey(spot.occurrence)).toSet();
  final anchoredNumbers = _pageNumberCandidates(numberLines, textCandidates)
      .where(
        (candidate) => candidate.occurrences.every(
          (occurrence) => spotRanges.contains(_rangeKey(occurrence)),
        ),
      )
      .toList();
  final anchoredRanges = {
    for (final candidate in anchoredNumbers)
      for (final occurrence in candidate.occurrences) _rangeKey(occurrence),
  };
  final uniqueCandidates = _makeKeysUnique([
    ...textCandidates,
    ...anchoredNumbers,
    ..._layoutNumberCandidates(spots, anchoredRanges),
  ]);
  final matchedCandidates = _matchSavedDecisions([
    ...uniqueCandidates,
    ..._footnoteCandidates(pages, uniqueCandidates),
  ], savedDecisions);
  final matchedKeys = {
    for (final candidate in matchedCandidates) candidate.decision.key,
  };
  final decisions = <HeaderDecision>[
    for (final candidate in matchedCandidates) candidate.decision,
    for (final saved in savedDecisions)
      if (!matchedKeys.contains(saved.key)) saved,
  ];
  return HeaderAnalysis(
    candidates: List.unmodifiable(matchedCandidates),
    decisions: List.unmodifiable(decisions),
  );
}

String _rangeKey(HeaderOccurrence occurrence) =>
    '${occurrence.pageId}:${occurrence.range.start}:${occurrence.range.end}';

/// One candidate per detected footnote, each with its own decision key tied
/// to the page, every line range and the text. A note that touches a header
/// or page-number range is dropped rather than shared.
List<HeaderCandidate> _footnoteCandidates(
  List<DocumentPage> pages,
  List<HeaderCandidate> others,
) {
  final occupied = <int, List<SentenceSpan>>{};
  for (final candidate in others) {
    for (final occurrence in candidate.occurrences) {
      occupied.putIfAbsent(occurrence.pageId, () => []).add(occurrence.range);
    }
  }
  final result = <HeaderCandidate>[];
  for (final page in pages) {
    final blocked = occupied[page.id] ?? const <SentenceSpan>[];
    for (final note in scanPageFootnotes(page).notes) {
      final overlaps = note.lines.any(
        (line) => blocked.any(
          (range) =>
              line.range.start < range.end && range.start < line.range.end,
        ),
      );
      if (overlaps) continue;
      final text = note.lines.map((line) => line.text).join(' ');
      final evidence = note.lines
          .map((line) => '${line.range.start}:${line.range.end}:${line.text}')
          .join('|');
      result.add(
        HeaderCandidate(
          decision: HeaderDecision(
            key:
                'footnote:${page.id}:${note.lines.first.range.start}:'
                '${note.lines.last.range.end}:${_stableHash(evidence)}',
            kind: 'footnote',
            label:
                'Dipnot: ${text.length > 80 ? '${text.substring(0, 80)}…' : text}',
            excluded: false,
          ),
          occurrences: [
            for (final line in note.lines)
              HeaderOccurrence(
                pageId: page.id,
                pageNumber: page.position + 1,
                text: line.text,
                centerX: line.centerX,
                centerY: line.centerY,
                range: line.range,
              ),
          ],
        ),
      );
    }
  }
  return result;
}

class _LayoutNumberSpot {
  const _LayoutNumberSpot(
    this.documentId,
    this.occurrence,
    this.edge,
    this.side,
  );
  final int documentId;
  final HeaderOccurrence occurrence;
  final String edge;
  final int side;
}

List<_LayoutNumberSpot> _layoutNumberSpots(
  List<DocumentPage> pages,
  List<HeaderCandidate> headers,
) {
  final headerRanges = {
    for (final header in headers)
      if (!header.isAmbiguous)
        for (final occurrence in header.occurrences) _rangeKey(occurrence),
  };
  final result = <_LayoutNumberSpot>[];
  for (final page in pages) {
    final layout = page.ocrLayout;
    if (layout == null ||
        layout.mappedText != page.text ||
        layout.imageWidth <= 0 ||
        layout.imageHeight <= 0) {
      continue;
    }
    final geometry = layout.lines
        .where(
          (line) =>
              line.left >= 0 &&
              line.top >= 0 &&
              line.right > line.left &&
              line.bottom > line.top &&
              line.right <= layout.imageWidth &&
              line.bottom <= layout.imageHeight,
        )
        .toList();
    final lines = <(PageOcrLine, HeaderOccurrence)>[];
    for (final line in geometry) {
      final occurrence = _locateLine(page, page.position + 1, layout, line);
      if (occurrence != null) lines.add((line, occurrence));
    }
    final body = geometry.where((line) {
      final occurrence = _locateLine(page, page.position + 1, layout, line);
      return (occurrence == null ||
              !headerRanges.contains(_rangeKey(occurrence))) &&
          !RegExp(r'^[0-9]{1,4}$').hasMatch(line.text.trim()) &&
          line.right - line.left >= (line.bottom - line.top) * 3;
    }).toList();
    if (body.length < 3) continue;
    double centerY(PageOcrLine line) =>
        (line.top + line.bottom) / (2 * layout.imageHeight);
    for (final (line, occurrence) in lines) {
      // Four-digit standalone values can be dates; line geometry cannot
      // distinguish them reliably from page numbers.
      if (!RegExp(r'^[0-9]{1,3}$').hasMatch(occurrence.text)) continue;
      final y = occurrence.centerY;
      // Lines on the number's own row are neighbours, judged below; they do
      // not define where the body text starts or ends.
      final reference = body
          .where(
            (other) => !(other.top < line.bottom && other.bottom > line.top),
          )
          .toList();
      if (reference.length < 3) continue;
      final centers = reference.map(centerY).toList()..sort();
      final edge = y <= 0.2 && y < centers.first
          ? 'top'
          : y >= 0.8 && y > centers.last
          ? 'bottom'
          : null;
      if (edge == null) continue;
      final nearestBody = edge == 'top'
          ? reference.reduce((a, b) => centerY(a) < centerY(b) ? a : b)
          : reference.reduce((a, b) => centerY(a) > centerY(b) ? a : b);
      final bodyGap = edge == 'top'
          ? nearestBody.top - line.bottom
          : line.top - nearestBody.bottom;
      if (bodyGap < (line.bottom - line.top) * 0.5) continue;
      var detached = true;
      for (final other in geometry) {
        if (identical(line, other)) {
          continue;
        }
        final otherOccurrence = _locateLine(
          page,
          page.position + 1,
          layout,
          other,
        );
        final headerNeighbor =
            otherOccurrence != null &&
            headerRanges.contains(_rangeKey(otherOccurrence));
        final looksLikeListMarker =
            line.right <= other.left &&
            other.left - line.right < line.bottom - line.top &&
            (line.left - nearestBody.left).abs() < (line.bottom - line.top) * 2;
        if (headerNeighbor && !looksLikeListMarker) continue;
        final otherHeight = (other.bottom - other.top) / layout.imageHeight;
        final vertical = (y - centerY(other)).abs();
        final horizontalGap = math.max(
          0.0,
          math.max(other.left - line.right, line.left - other.right),
        );
        // Tilted lines get tall boxes; the row is judged by the smaller box so
        // a tall neighbour does not claim the number's row.
        final numberHeight = (line.bottom - line.top) / layout.imageHeight;
        final sameRowTolerance = math.min(numberHeight, otherHeight) * 0.5;
        if (vertical < sameRowTolerance &&
            horizontalGap < (line.bottom - line.top) * 4) {
          detached = false;
          break;
        }
      }
      if (!detached) continue;
      final x = occurrence.centerX;
      result.add(
        _LayoutNumberSpot(
          page.documentId,
          occurrence,
          edge,
          x < 1 / 3 ? 0 : (x > 2 / 3 ? 2 : 1),
        ),
      );
    }
  }
  return result;
}

List<HeaderCandidate> _layoutNumberCandidates(
  Iterable<_LayoutNumberSpot> spots,
  Set<String> anchoredRanges,
) {
  final groups = <String, List<_LayoutNumberSpot>>{};
  for (final spot in spots) {
    final key = '${spot.documentId}:${spot.edge}:${spot.side}';
    groups.putIfAbsent(key, () => []).add(spot);
  }
  final result = <HeaderCandidate>[];
  for (final group in groups.values) {
    if (group.map((spot) => spot.occurrence.pageId).toSet().length < 2 ||
        group.map((spot) => spot.occurrence.pageId).toSet().length !=
            group.length) {
      continue;
    }
    final ys = group.map((spot) => spot.occurrence.centerY).toList()..sort();
    if (ys.last - ys.first > 0.08) continue;
    final occurrences = group
        .map((spot) => spot.occurrence)
        .where((occurrence) => !anchoredRanges.contains(_rangeKey(occurrence)))
        .toList();
    if (occurrences.isEmpty) continue;
    final evidence =
        group
            .map((spot) => spot.occurrence)
            .map((o) => '${o.pageId}:${o.range.start}:${o.range.end}:${o.text}')
            .toList()
          ..sort();
    final examples = occurrences.map((o) => o.text).toSet().take(3).join(', ');
    result.add(
      HeaderCandidate(
        decision: HeaderDecision(
          key:
              'page-number-layout:${group.first.edge}:${group.first.side}:'
              '${_stableHash(evidence.join('|'))}',
          kind: 'page_number',
          label: 'Sayfa numaraları: $examples',
          excluded: false,
        ),
        occurrences: List.unmodifiable(occurrences),
      ),
    );
  }
  return result;
}

List<HeaderCandidate> _textCandidates(List<_LocatedLine> lines) {
  final clusters = <_TextCluster>[];
  final orderedLines = [...lines]
    ..sort((a, b) {
      final page = a.pageNumber.compareTo(b.pageNumber);
      if (page != 0) return page;
      final top = a.centerY.compareTo(b.centerY);
      if (top != 0) return top;
      final left = a.centerX.compareTo(b.centerX);
      return left != 0 ? left : a.normalized.compareTo(b.normalized);
    });
  for (final line in orderedLines) {
    final matches = <({_TextCluster cluster, double similarity})>[];
    for (final cluster in clusters) {
      if (cluster.lines.any((member) => member.pageId == line.pageId)) continue;
      final similarity = _textSimilarity(cluster.normalized, line.normalized);
      if ((cluster.centerY - line.centerY).abs() <= 0.035 &&
          (cluster.centerX - line.centerX).abs() <= 0.3 &&
          similarity >= 0.8) {
        matches.add((cluster: cluster, similarity: similarity));
      }
    }
    matches.sort((a, b) => b.similarity.compareTo(a.similarity));
    if (matches.isEmpty) {
      clusters.add(_TextCluster(line));
    } else if (matches.length > 1 &&
        matches[0].similarity - matches[1].similarity < 0.04) {
      for (final match in matches) {
        match.cluster.ambiguous = true;
      }
      clusters.add(_TextCluster(line)..ambiguous = true);
    } else {
      matches.first.cluster.add(line);
    }
  }
  return [
    for (final cluster in clusters)
      if (cluster.pageIds.length >= 2)
        HeaderCandidate(
          decision: HeaderDecision(
            key: _headerKey(cluster.centerX, cluster.centerY),
            kind: 'header',
            label: cluster.displayText,
            excluded: false,
          ),
          occurrences: List.unmodifiable(
            cluster.lines.map((line) => line.occurrence),
          ),
          isAmbiguous: cluster.ambiguous,
        ),
  ];
}

List<HeaderCandidate> _pageNumberCandidates(
  List<_LocatedLine> lines,
  List<HeaderCandidate> repeatedHeaders,
) {
  final clusters = <_NumberCluster>[];
  final relatedLines = <_RelatedNumberLine>[];
  for (final line in lines) {
    final headerMatches = <_RelatedNumberLine>[];
    for (final header in repeatedHeaders) {
      if (header.isAmbiguous) continue;
      for (final occurrence in header.occurrences) {
        if (occurrence.pageId != line.pageId) continue;
        final verticalOffset = line.centerY - occurrence.centerY;
        if (verticalOffset.abs() <= 0.08) {
          headerMatches.add(
            _RelatedNumberLine(
              line: line,
              headerKey: header.decision.key,
              headerCenterX: occurrence.centerX,
              headerCenterY: occurrence.centerY,
            ),
          );
        }
      }
    }
    headerMatches.sort((a, b) {
      final vertical = (line.centerY - a.headerCenterY).abs().compareTo(
        (line.centerY - b.headerCenterY).abs(),
      );
      if (vertical != 0) return vertical;
      return (line.centerX - a.headerCenterX).abs().compareTo(
        (line.centerX - b.headerCenterX).abs(),
      );
    });
    if (headerMatches.isEmpty) continue;
    if (headerMatches.length > 1 &&
        (line.centerY - headerMatches[1].headerCenterY).abs() -
                (line.centerY - headerMatches[0].headerCenterY).abs() <
            0.005) {
      continue;
    }
    relatedLines.add(headerMatches.first);
  }

  relatedLines.sort((a, b) {
    final page = a.line.pageNumber.compareTo(b.line.pageNumber);
    if (page != 0) return page;
    final top = a.line.centerY.compareTo(b.line.centerY);
    return top != 0 ? top : a.line.centerX.compareTo(b.line.centerX);
  });
  for (final related in relatedLines) {
    final line = related.line;
    _NumberCluster? selected;
    final matches = <_NumberCluster>[];
    for (final cluster in clusters) {
      if (cluster.lines.any((member) => member.pageId == line.pageId)) continue;
      if ((cluster.centerY - line.centerY).abs() <= 0.025 &&
          (cluster.centerX - line.centerX).abs() <= 0.1) {
        matches.add(cluster);
      }
    }
    if (matches.length > 1) continue;
    if (matches.isEmpty) {
      clusters.add(_NumberCluster(related));
    } else {
      selected = matches.single;
      selected.add(related);
    }
  }
  return [
    for (final cluster in clusters)
      if (cluster.pageIds.length >= 2 && cluster.values.length >= 2)
        if (_hasStableHeaderRelation(cluster))
          HeaderCandidate(
            decision: HeaderDecision(
              key: _pageNumberKey(cluster),
              kind: 'page_number',
              label:
                  'Sayfa numaraları: '
                  '${cluster.sortedValues.take(3).join(', ')}',
              excluded: false,
            ),
            occurrences: List.unmodifiable(
              cluster.lines.map((line) => line.line.occurrence),
            ),
          ),
  ];
}

List<HeaderCandidate> _makeKeysUnique(List<HeaderCandidate> candidates) {
  final byKey = <String, List<HeaderCandidate>>{};
  for (final candidate in candidates) {
    byKey.putIfAbsent(candidate.decision.key, () => []).add(candidate);
  }
  final result = <HeaderCandidate>[];
  for (final group in byKey.values) {
    if (group.length == 1 && !group.single.isAmbiguous) {
      result.add(group.single);
      continue;
    }
    final ordered = [...group]
      ..sort(
        (a, b) => _candidateFingerprint(a).compareTo(_candidateFingerprint(b)),
      );
    for (var i = 0; i < ordered.length; i++) {
      final candidate = ordered[i];
      final fingerprint = _candidateFingerprint(candidate);
      final isAmbiguous = group.length > 1 || candidate.isAmbiguous;
      result.add(
        HeaderCandidate(
          decision: HeaderDecision(
            key:
                '${candidate.decision.key}:ambiguous:'
                '${_stableHash(fingerprint)}:${i + 1}',
            kind: candidate.decision.kind,
            label: candidate.decision.label,
            excluded: false,
          ),
          occurrences: candidate.occurrences,
          isAmbiguous: isAmbiguous,
        ),
      );
    }
  }
  return result..sort((a, b) => a.decision.key.compareTo(b.decision.key));
}

List<HeaderCandidate> _matchSavedDecisions(
  List<HeaderCandidate> candidates,
  List<HeaderDecision> savedDecisions,
) {
  final candidatesBySaved = <int, List<int>>{};
  final savedByCandidate = <int, List<int>>{};
  for (var savedIndex = 0; savedIndex < savedDecisions.length; savedIndex++) {
    final saved = savedDecisions[savedIndex];
    for (
      var candidateIndex = 0;
      candidateIndex < candidates.length;
      candidateIndex++
    ) {
      final candidate = candidates[candidateIndex];
      if (!_savedDecisionMatches(saved, candidate)) {
        continue;
      }
      candidatesBySaved.putIfAbsent(savedIndex, () => []).add(candidateIndex);
      savedByCandidate.putIfAbsent(candidateIndex, () => []).add(savedIndex);
    }
  }

  return [
    for (var index = 0; index < candidates.length; index++)
      _withSavedDecision(
        candidates[index],
        savedByCandidate[index]?.length == 1 &&
                candidatesBySaved[savedByCandidate[index]!.single]?.length == 1
            ? savedDecisions[savedByCandidate[index]!.single]
            : null,
      ),
  ];
}

bool _savedDecisionMatches(HeaderDecision saved, HeaderCandidate candidate) {
  if (saved.kind != candidate.decision.kind) return false;
  if (candidate.isAmbiguous) {
    return saved.key == candidate.decision.key &&
        saved.label == candidate.decision.label;
  }
  if (saved.kind == 'header') {
    final similarity = _textSimilarity(
      _normalizeHeader(saved.label),
      _normalizeHeader(candidate.decision.label),
    );
    if (similarity < 0.8) return false;
    return saved.key == candidate.decision.key ||
        _headerKeysNear(saved.key, candidate.decision.key) ||
        _isLegacyHeaderKey(saved.key);
  }
  if (saved.kind == 'footnote') return saved.key == candidate.decision.key;
  if (saved.kind != 'page_number') return false;
  if (saved.key == candidate.decision.key) return true;
  final legacy = RegExp(r'^page-number:(left|right):(\d+)$')
      .firstMatch(saved.key);
  if (legacy == null) return false;
  final current = RegExp(r'^page-number:(left|right):(\d+):')
      .firstMatch(candidate.decision.key);
  if (current == null || legacy[1] != current[1]) return false;
  return (int.parse(legacy[2]!) - int.parse(current[2]!)).abs() <= 1;
}

HeaderCandidate _withSavedDecision(
  HeaderCandidate candidate,
  HeaderDecision? saved,
) {
  if (saved == null) return candidate;
  return HeaderCandidate(
    decision: HeaderDecision(
      key: saved.key,
      kind: candidate.decision.kind,
      label: candidate.decision.label,
      excluded: saved.excluded,
    ),
    occurrences: candidate.occurrences,
    isAmbiguous: candidate.isAmbiguous,
  );
}

bool _isLegacyHeaderKey(String key) => RegExp(r'^header:[^:]+$').hasMatch(key);

bool _headerKeysNear(String first, String second) {
  final a = RegExp(r'^header:(\d+):(\d+)$').firstMatch(first);
  final b = RegExp(r'^header:(\d+):(\d+)$').firstMatch(second);
  if (a == null || b == null) return false;
  return (int.parse(a[1]!) - int.parse(b[1]!)).abs() <= 1 &&
      (int.parse(a[2]!) - int.parse(b[2]!)).abs() <= 1;
}

String _candidateFingerprint(HeaderCandidate candidate) {
  final occurrences =
      candidate.occurrences
          .map(
            (item) =>
                '${item.pageId}:${item.pageNumber}:${item.centerX}:'
                '${item.centerY}:${item.range.start}:${item.range.end}:'
                '${item.text}',
          )
          .toList()
        ..sort();
  return '${candidate.decision.kind}:${_normalizeHeader(candidate.decision.label)}:'
      '${occurrences.join('|')}';
}

String _stableHash(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16);
}

HeaderOccurrence? _locateLine(
  DocumentPage page,
  int pageNumber,
  PageOcrLayout layout,
  PageOcrLine line,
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
      line.right <= line.left ||
      line.bottom <= line.top ||
      line.right > layout.imageWidth ||
      line.bottom > layout.imageHeight ||
      page.text.substring(start, end) != line.text.trim()) {
    return null;
  }
  final centerX = (line.left + line.right) / (2 * layout.imageWidth);
  final centerY = (line.top + line.bottom) / (2 * layout.imageHeight);
  return HeaderOccurrence(
    pageId: page.id,
    pageNumber: pageNumber,
    text: line.text.trim(),
    centerX: centerX,
    centerY: centerY,
    range: SentenceSpan(start, end),
  );
}

String _headerKey(double centerX, double centerY) =>
    'header:${(centerX * 20).round()}:${(centerY * 25).round()}';

String _pageNumberKey(_NumberCluster cluster) {
  final side = cluster.centerX <= 0.5 ? 'left' : 'right';
  final anchors = cluster.lines.map((line) => line.headerKey).toSet().toList()
    ..sort();
  return 'page-number:$side:${(cluster.centerY * 20).round()}:'
      '${anchors.join('+')}';
}

bool _hasStableHeaderRelation(_NumberCluster cluster) {
  final byHeader = <String, List<_RelatedNumberLine>>{};
  for (final line in cluster.lines) {
    byHeader.putIfAbsent(line.headerKey, () => []).add(line);
  }
  for (final lines in byHeader.values) {
    if (lines.map((line) => line.pageId).toSet().length < 2) continue;
    final verticalOffsets = [
      for (final line in lines) line.line.centerY - line.headerCenterY,
    ]..sort();
    final horizontalOffsets = [
      for (final line in lines) line.line.centerX - line.headerCenterX,
    ]..sort();
    if (verticalOffsets.last - verticalOffsets.first <= 0.025 &&
        horizontalOffsets.last - horizontalOffsets.first <= 0.15) {
      return true;
    }
  }
  return false;
}

String _normalizeHeader(String text) => text
    .toLowerCase()
    .replaceAll('İ', 'i')
    .replaceAll(RegExp(r'[^a-z0-9çğıöşü]+'), '');

double _textSimilarity(String first, String second) {
  if (first == second) return 1;
  if (first.isEmpty || second.isEmpty) return 0;
  final previous = List<int>.generate(second.length + 1, (i) => i);
  for (var i = 0; i < first.length; i++) {
    var diagonal = previous[0];
    previous[0] = i + 1;
    for (var j = 0; j < second.length; j++) {
      final above = previous[j + 1];
      previous[j + 1] = math.min(
        math.min(previous[j + 1] + 1, previous[j] + 1),
        diagonal + (first.codeUnitAt(i) == second.codeUnitAt(j) ? 0 : 1),
      );
      diagonal = above;
    }
  }
  final distance = previous.last;
  return 1 - distance / math.max(first.length, second.length);
}

class _LocatedLine {
  const _LocatedLine({
    required this.pageId,
    required this.pageNumber,
    required this.text,
    required this.normalized,
    required this.centerX,
    required this.centerY,
    required this.occurrence,
  });

  final int pageId;
  final int pageNumber;
  final String text;
  final String normalized;
  final double centerX;
  final double centerY;
  final HeaderOccurrence occurrence;
}

class _TextCluster {
  _TextCluster(_LocatedLine line) : lines = [line];
  final List<_LocatedLine> lines;
  bool ambiguous = false;

  String get normalized => _representative((line) => line.normalized);
  String get displayText =>
      _representative((line) => line.text, normalize: false);
  Set<int> get pageIds => lines.map((line) => line.pageId).toSet();
  double get centerX =>
      lines.map((line) => line.centerX).reduce((a, b) => a + b) / lines.length;
  double get centerY =>
      lines.map((line) => line.centerY).reduce((a, b) => a + b) / lines.length;

  void add(_LocatedLine line) => lines.add(line);

  String _representative(
    String Function(_LocatedLine) select, {
    bool normalize = true,
  }) {
    final counts = <String, int>{};
    for (final line in lines) {
      final value = select(line);
      final key = normalize ? value : line.normalized;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final keys = counts.keys.toList()
      ..sort((a, b) {
        final count = counts[b]!.compareTo(counts[a]!);
        return count != 0 ? count : a.compareTo(b);
      });
    final selected = keys.first;
    final matchingLines =
        lines
            .where(
              (line) =>
                  (normalize ? select(line) : line.normalized) == selected,
            )
            .toList()
          ..sort((a, b) => a.pageNumber.compareTo(b.pageNumber));
    return select(matchingLines.first);
  }
}

class _RelatedNumberLine {
  const _RelatedNumberLine({
    required this.line,
    required this.headerKey,
    required this.headerCenterX,
    required this.headerCenterY,
  });

  final _LocatedLine line;
  final String headerKey;
  final double headerCenterX;
  final double headerCenterY;

  int get pageId => line.pageId;
}

class _NumberCluster {
  _NumberCluster(_RelatedNumberLine line) : lines = [line];
  final List<_RelatedNumberLine> lines;

  Set<int> get pageIds => lines.map((line) => line.pageId).toSet();
  Set<String> get values => lines.map((line) => line.line.normalized).toSet();
  List<String> get sortedValues => values.toList()..sort();
  double get centerX =>
      lines.map((line) => line.line.centerX).reduce((a, b) => a + b) /
      lines.length;
  double get centerY =>
      lines.map((line) => line.line.centerY).reduce((a, b) => a + b) /
      lines.length;

  void add(_RelatedNumberLine line) => lines.add(line);
}
