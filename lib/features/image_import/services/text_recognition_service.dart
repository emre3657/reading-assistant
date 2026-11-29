import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_result.dart';

/// Wraps on-device text recognition so screens and tests do not touch platform
/// APIs directly.
class TextRecognitionService {
  const TextRecognitionService();

  static const _androidChannel = MethodChannel(
    'com.emreekincidev.reading_assistant/paddle_ocr',
  );

  /// Recognizes text in the image file at [imagePath].
  ///
  /// The source file is never modified. Lines keep the native reading order.
  Future<OcrResult> recognizeText(String imagePath) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _recognizeAndroid(imagePath);
    }

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    var processingFailed = false;
    try {
      final result = await recognizer.processImage(
        InputImage.fromFilePath(imagePath),
      );
      if (kDebugMode) _logLayout(result);
      return _toOcrResult(result);
    } catch (_) {
      processingFailed = true;
      rethrow;
    } finally {
      try {
        await recognizer.close();
      } catch (_) {
        // A close failure must not replace the original processing error.
        if (!processingFailed) rethrow;
      }
    }
  }

  Future<OcrResult> _recognizeAndroid(String imagePath) async {
    final response = await _androidChannel.invokeListMethod<Object?>(
      'recognize',
      {'path': imagePath},
    );
    if (response == null) {
      throw const FormatException('OCR sonucu eksik.');
    }
    final lines = <OcrLine>[];
    for (final item in response) {
      if (item is! Map ||
          item['text'] is! String ||
          item['left'] is! num ||
          item['top'] is! num ||
          item['right'] is! num ||
          item['bottom'] is! num) {
        throw const FormatException('OCR satır bilgisi geçersiz.');
      }
      final text = item['text'] as String;
      final left = (item['left'] as num).toDouble();
      final top = (item['top'] as num).toDouble();
      final right = (item['right'] as num).toDouble();
      final bottom = (item['bottom'] as num).toDouble();
      if (text.isEmpty ||
          !left.isFinite ||
          !top.isFinite ||
          !right.isFinite ||
          !bottom.isFinite ||
          left < 0 ||
          top < 0 ||
          right <= left ||
          bottom <= top) {
        throw const FormatException('OCR satır bilgisi geçersiz.');
      }
      lines.add(
        OcrLine(
          text: text,
          blockIndex: 0,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
        ),
      );
    }
    return OcrResult(lines.map((line) => line.text).join('\n'), lines: lines);
  }

  OcrResult _toOcrResult(RecognizedText result) {
    final lines = <OcrLine>[];
    for (var b = 0; b < result.blocks.length; b++) {
      for (final line in result.blocks[b].lines) {
        final box = line.boundingBox;
        lines.add(
          OcrLine(
            text: line.text,
            blockIndex: b,
            left: box.left,
            top: box.top,
            right: box.right,
            bottom: box.bottom,
          ),
        );
      }
    }
    return OcrResult(result.text, lines: lines);
  }

  /// Debug-only layout diagnostic: indices and bounding boxes, never the
  /// recognized text. Not compiled into release behavior (kDebugMode is a
  /// constant false there).
  void _logLayout(RecognizedText result) {
    debugPrint('[OCR layout] blocks=${result.blocks.length}');
    for (var b = 0; b < result.blocks.length; b++) {
      final block = result.blocks[b];
      debugPrint(
        '[OCR layout] block $b lines=${block.lines.length} '
        'box=${_box(block.boundingBox)}',
      );
      for (var l = 0; l < block.lines.length; l++) {
        final line = block.lines[l];
        debugPrint(
          '[OCR layout]   line $b.$l chars=${line.text.length} '
          'box=${_box(line.boundingBox)} angle=${line.angle}',
        );
      }
    }
  }

  String _box(Rect r) =>
      'L${r.left.round()} T${r.top.round()} R${r.right.round()} '
      'B${r.bottom.round()}';
}
