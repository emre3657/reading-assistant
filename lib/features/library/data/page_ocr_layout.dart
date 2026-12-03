import 'dart:convert';

import '../../image_import/services/ocr_result.dart';

class PageOcrLayout {
  const PageOcrLayout({
    required this.sourceText,
    required this.imageWidth,
    required this.imageHeight,
    required this.lines,
    required this.mappedText,
  });

  final String sourceText;
  final int imageWidth;
  final int imageHeight;
  final List<PageOcrLine> lines;

  /// Exact saved text snapshot for which line offsets were derived.
  final String? mappedText;

  Map<String, Object?> toDatabaseMap(int pageId) => {
    'page_id': pageId,
    'image_width': imageWidth,
    'image_height': imageHeight,
    'source_text': sourceText,
    'mapped_text': mappedText,
    'lines_json': jsonEncode(lines.map((line) => line.toJson()).toList()),
  };

  factory PageOcrLayout.fromDatabaseMap(Map<String, Object?> map) {
    final decoded = jsonDecode(map['lines_json']! as String);
    if (decoded is! List) throw const FormatException('Invalid OCR lines.');
    return PageOcrLayout(
      sourceText: map['source_text']! as String,
      imageWidth: map['image_width']! as int,
      imageHeight: map['image_height']! as int,
      mappedText: map['mapped_text'] as String?,
      lines: [
        for (final item in decoded)
          PageOcrLine.fromJson(Map<String, Object?>.from(item as Map)),
      ],
    );
  }
}

class PageOcrLine {
  const PageOcrLine({
    required this.text,
    required this.blockIndex,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.textStart,
    required this.textEnd,
  });

  final String text;
  final int blockIndex;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int? textStart;
  final int? textEnd;

  factory PageOcrLine.fromOcr(OcrLine line, {int? textStart, int? textEnd}) =>
      PageOcrLine(
        text: line.text,
        blockIndex: line.blockIndex,
        left: line.left,
        top: line.top,
        right: line.right,
        bottom: line.bottom,
        textStart: textStart,
        textEnd: textEnd,
      );

  factory PageOcrLine.fromJson(Map<String, Object?> json) => PageOcrLine(
    text: json['text']! as String,
    blockIndex: json['blockIndex']! as int,
    left: (json['left']! as num).toDouble(),
    top: (json['top']! as num).toDouble(),
    right: (json['right']! as num).toDouble(),
    bottom: (json['bottom']! as num).toDouble(),
    textStart: json['textStart'] as int?,
    textEnd: json['textEnd'] as int?,
  );

  Map<String, Object?> toJson() => {
    'text': text,
    'blockIndex': blockIndex,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'textStart': textStart,
    'textEnd': textEnd,
  };
}

class HeaderDecision {
  const HeaderDecision({
    required this.key,
    required this.kind,
    required this.label,
    required this.excluded,
  });

  final String key;
  final String kind;
  final String label;
  final bool excluded;

  factory HeaderDecision.fromDatabaseMap(Map<String, Object?> map) =>
      HeaderDecision(
        key: map['candidate_key']! as String,
        kind: map['kind']! as String,
        label: map['label']! as String,
        excluded: map['excluded'] == 1,
      );

  Map<String, Object?> toDatabaseMap(int documentId) => {
    'document_id': documentId,
    'candidate_key': key,
    'kind': kind,
    'label': label,
    'excluded': excluded ? 1 : 0,
  };
}
