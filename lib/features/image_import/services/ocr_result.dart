/// One recognized text line with its position in the OCR image, in pixels.
///
/// Plain data so the UI and the formatter do not depend on the ML Kit types.
class OcrLine {
  const OcrLine({
    required this.text,
    required this.blockIndex,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;

  /// Index of the native OCR block the line belongs to.
  final int blockIndex;
  final double left;
  final double top;
  final double right;
  final double bottom;
}

/// OCR text and its lines. The service returns native order; derived results
/// can use a different reading order. [lines] is empty without layout.
class OcrResult {
  const OcrResult(
    this.text, {
    this.lines = const [],
    this.imageWidth,
    this.imageHeight,
  });

  final String text;
  final List<OcrLine> lines;
  final int? imageWidth;
  final int? imageHeight;
}
