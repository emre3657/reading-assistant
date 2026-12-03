import 'page_ocr_layout.dart';

/// One ordered page. Positions are zero-based in storage.
class DocumentPage {
  const DocumentPage({
    required this.id,
    required this.documentId,
    required this.position,
    required this.text,
    this.ocrLayout,
  });

  final int id;
  final int documentId;
  final int position;
  final String text;
  final PageOcrLayout? ocrLayout;

  factory DocumentPage.fromMap(Map<String, Object?> map) {
    return DocumentPage(
      id: map['id'] as int,
      documentId: map['document_id'] as int,
      position: map['position'] as int,
      text: map['text'] as String,
      ocrLayout: map['ocr_lines_json'] == null
          ? null
          : PageOcrLayout.fromDatabaseMap({
              'image_width': map['image_width'],
              'image_height': map['image_height'],
              'source_text': map['ocr_source_text'],
              'mapped_text': map['ocr_mapped_text'],
              'lines_json': map['ocr_lines_json'],
            }),
    );
  }
}
