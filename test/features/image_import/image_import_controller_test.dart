import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:reading_assistant/features/image_import/presentation/image_import_controller.dart';
import 'package:reading_assistant/features/image_import/services/ocr_reading_order.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';
import 'package:reading_assistant/features/library/data/document_page.dart';
import 'package:reading_assistant/features/library/data/footnote_detector.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/repeated_header_detector.dart';

import '../library/footnote_real_geometry.dart';
import '../library/footnote_test_support.dart';
import 'test_doubles.dart';

ImageProvider _image(XFile file) => ControlledImageProvider();

OcrResult _multipleNotes() {
  const body = 'Uzun bir gövde satırı farklı metinlerle burada devam ediyor.';
  const notes = [
    '1. Birinci notun açıklaması ve kaynak bilgisi',
    'birinci notun devam satırı burada yer alıyor.',
    '2. İkinci notun açıklaması ve kaynak bilgisi',
    'ikinci notun devam satırı burada yer alıyor.',
    '3. Üçüncü notun açıklaması ve kaynak bilgisi',
    'üçüncü notun devam satırı burada yer alıyor.',
  ];
  final lines = <OcrLine>[
    for (var i = 0; i < 6; i++)
      OcrLine(
        text: '$body $i',
        blockIndex: 0,
        left: 50,
        top: 20 + i * 40,
        right: 650,
        bottom: 40 + i * 40,
      ),
    for (var i = 0; i < notes.length; i++)
      OcrLine(
        text: notes[i],
        blockIndex: i ~/ 2 + 1,
        left: 50,
        top: 400 + i * 25,
        right: 330,
        bottom: 418 + i * 25,
      ),
  ];
  return OcrResult(
    lines.map((line) => line.text).join('\n'),
    lines: lines,
    imageWidth: 700,
    imageHeight: 700,
  );
}

void main() {
  late FakeTextRecognitionService ocr;
  late FakeImageRotationService rotation;
  late Future<XFile?> Function() onPick;

  ImageImportController create({bool canRecover = false}) {
    return ImageImportController(
      pickerService: FakeImagePickerService(
        onPick: () => onPick(),
        canRecoverLostImage: canRecover,
        onRetrieveLost: () async => XFile('/lost.jpg'),
      ),
      textRecognitionService: ocr,
      rotationService: rotation,
      previewImageBuilder: _image,
    );
  }

  setUp(() {
    ocr = FakeTextRecognitionService((_) async => 'ham metin');
    rotation = FakeImageRotationService();
    onPick = () async => XFile('/a.jpg');
  });

  Future<ImageImportController> withImage() async {
    final c = create();
    final candidate = await c.pickImage();
    c.applyPick(candidate!);
    return c;
  }

  test('separates multi-line notes only when lines are joined', () async {
    final result = _multipleNotes();
    ocr = FakeTextRecognitionService.withLayout((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    final text = c.textController.text;
    final page = DocumentPage(
      id: 1,
      documentId: 1,
      position: 0,
      text: text,
      ocrLayout: c.pageOcrLayoutFor(text),
    );
    final scan = scanPageFootnotes(page);
    expect(scan.notes.map((note) => note.marker), ['1', '2', '3']);
    expect(scan.notes.map((note) => note.lines.length), [2, 2, 2]);
    for (var i = 1; i < scan.notes.length; i++) {
      expect(
        text.substring(
          scan.notes[i - 1].lines.last.range.end,
          scan.notes[i].lines.first.range.start,
        ),
        '\n\n',
      );
    }
    final original = joinOcrResult(orderOcrResult(result));
    var expected = original;
    for (var i = scan.notes.length - 1; i > 0; i--) {
      final previous = scan.notes[i - 1].lines.last.text;
      final next = scan.notes[i].lines.first.text;
      final end = original.indexOf(previous) + previous.length;
      final start = original.indexOf(next);
      expected = expected.replaceRange(end, start, '\n\n');
    }
    expect(text, expected, reason: 'only note separators change');
    final firstStart = scan.notes.first.lines.first.range.start;
    expect(text.substring(0, firstStart), original.substring(0, firstStart));
    for (final note in scan.notes) {
      for (final line in note.lines) {
        expect(text.substring(line.range.start, line.range.end), line.text);
      }
    }
    final analysis = analyzeRepeatedHeaders(pages: [page], savedDecisions: []);
    final candidates = analysis.candidates.where(
      (candidate) => candidate.decision.kind == 'footnote',
    );
    final decision = candidates.elementAt(1).decision;
    final approved = analyzeRepeatedHeaders(
      pages: [page],
      savedDecisions: [
        HeaderDecision(
          key: decision.key,
          kind: decision.kind,
          label: decision.label,
          excluded: true,
        ),
      ],
    );
    expect(
      [
        for (final span in approved.excludedRanges(page.id))
          text.substring(span.start, span.end),
      ],
      [for (final line in scan.notes[1].lines) line.text],
    );
    c.setJoinLines(false, expectedRevision: c.revision);
    expect(c.textController.text, orderOcrResult(result).text);
    c.setJoinLines(true, expectedRevision: c.revision);
    expect(c.textController.text, text);
  });

  test('preserves existing blank lines between detected notes', () async {
    final fixture = _multipleNotes();
    final result = OcrResult(
      fixture.text
          .replaceFirst('\n2. ', '\n\n2. ')
          .replaceFirst('\n3. ', '\n\n3. '),
      lines: fixture.lines,
      imageWidth: fixture.imageWidth,
      imageHeight: fixture.imageHeight,
    );
    ocr = FakeTextRecognitionService.withLayout((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    final text = c.textController.text;
    expect(text, joinOcrResult(orderOcrResult(result)));
    final scan = scanPageFootnotes(
      DocumentPage(
        id: 1,
        documentId: 1,
        position: 0,
        text: text,
        ocrLayout: c.pageOcrLayoutFor(text),
      ),
    );
    expect(scan.notes, hasLength(3));
    for (var i = 1; i < scan.notes.length; i++) {
      expect(
        text.substring(
          scan.notes[i - 1].lines.last.range.end,
          scan.notes[i].lines.first.range.start,
        ),
        '\n\n',
      );
    }
    c.setJoinLines(false, expectedRevision: c.revision);
    expect(c.textController.text, result.text);
  });

  test('does not alter a single note or body-sized numbered items', () async {
    final replacements = bodySizeTexts(
      10,
      [23, 24, 25, 26],
      bodyIndexes: [for (var i = 3; i < 23; i++) i],
    );
    for (final (number, lines, expectedNotes) in [
      (1, realLines(1), 1),
      (
        10,
        [
          for (var i = 0; i < realFootnotePages[9].lines.length; i++)
            fixtureLine(realFootnotePages[9].lines[i], text: replacements[i]),
        ],
        0,
      ),
    ]) {
      final fixture = realFootnotePages[number - 1];
      final result = OcrResult(
        lines.map((line) => line.text).join('\n'),
        lines: lines,
        imageWidth: fixture.width,
        imageHeight: fixture.height,
      );
      ocr = FakeTextRecognitionService.withLayout((_) async => result);
      final c = await withImage();
      addTearDown(c.dispose);
      await c.extractText(expectedRevision: c.revision);
      final ordered = orderOcrResult(result);
      final text = c.textController.text;
      expect(text, joinOcrResult(ordered), reason: 'fixture $number');
      final scan = scanPageFootnotes(
        DocumentPage(
          id: 1,
          documentId: 1,
          position: 0,
          text: text,
          ocrLayout: c.pageOcrLayoutFor(text),
        ),
      );
      expect(scan.notes, hasLength(expectedNotes));
      c.setJoinLines(false, expectedRevision: c.revision);
      expect(c.textController.text, ordered.text);
    }
  });

  test('leaves uncertain note boundaries unchanged', () async {
    final fixture = _multipleNotes();
    final lines = [...fixture.lines];
    final index = lines.indexWhere((line) => line.text.startsWith('2. '));
    final note = lines[index];
    lines[index] = OcrLine(
      text: note.text,
      blockIndex: note.blockIndex,
      left: -1,
      top: note.top,
      right: note.right - note.left - 1,
      bottom: note.bottom,
    );
    final result = OcrResult(
      lines.map((line) => line.text).join('\n'),
      lines: lines,
      imageWidth: fixture.imageWidth,
      imageHeight: fixture.imageHeight,
    );
    ocr = FakeTextRecognitionService.withLayout((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    final text = c.textController.text;
    final scan = scanPageFootnotes(
      DocumentPage(
        id: 1,
        documentId: 1,
        position: 0,
        text: text,
        ocrLayout: c.pageOcrLayoutFor(text),
      ),
    );
    expect(scan.unresolved, isNotEmpty);
    expect(text, joinOcrResult(orderOcrResult(result)));
  });

  test('does not infer note boundaries without image dimensions', () async {
    final fixture = _multipleNotes();
    final result = OcrResult(fixture.text, lines: fixture.lines);
    ocr = FakeTextRecognitionService.withLayout((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    expect(c.textController.text, joinOcrResult(orderOcrResult(result)));
  });

  test('separates adjacent notes on an existing real OCR fixture', () async {
    final fixture = realFootnotePages[2];
    final lines = realLines(3);
    final result = OcrResult(
      lines.map((line) => line.text).join('\n'),
      lines: lines,
      imageWidth: fixture.width,
      imageHeight: fixture.height,
    );
    ocr = FakeTextRecognitionService.withLayout((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    final text = c.textController.text;
    final scan = scanPageFootnotes(
      DocumentPage(
        id: 1,
        documentId: 1,
        position: 0,
        text: text,
        ocrLayout: c.pageOcrLayoutFor(text),
      ),
    );
    expect(scan.notes.map((note) => note.marker), ['6', '7', '8']);
    for (var i = 1; i < scan.notes.length; i++) {
      expect(
        text.substring(
          scan.notes[i - 1].lines.last.range.end,
          scan.notes[i].lines.first.range.start,
        ),
        '\n\n',
      );
    }
    c.setJoinLines(false, expectedRevision: c.revision);
    expect(c.textController.text, orderOcrResult(result).text);
  });

  test('pick, apply and remove reset everything tied to the image', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    c.rotate(1);
    await c.extractText(expectedRevision: c.revision);
    c.setJoinLines(false, expectedRevision: c.revision);
    expect(c.textController.text, 'ham metin');
    expect(c.hasRecognizedText, isTrue);

    c.removeImage(expectedRevision: c.revision);
    expect(c.selection, isNull);
    expect(c.quarterTurns, 0);
    expect(c.hasRecognizedText, isFalse);
    expect(c.joinLines, isTrue);
    expect(c.textController.text, isEmpty);
    expect(c.isBusy, isFalse);
  });

  test('recognitionId grows only for a new non-empty result', () async {
    var result = 'ham metin';
    ocr = FakeTextRecognitionService((_) async => result);
    final c = await withImage();
    addTearDown(c.dispose);
    expect(c.recognitionId, 0);

    await c.extractText(expectedRevision: c.revision);
    expect(c.recognitionId, 1);

    c.setJoinLines(true, expectedRevision: c.revision);
    c.textController.text = 'ham metin!';
    expect(c.recognitionId, 1, reason: 'toggles and edits are not results');

    result = '   ';
    await c.extractText(expectedRevision: c.revision);
    expect(c.recognitionId, 1, reason: 'empty result');

    result = 'ikinci metin';
    await c.extractText(expectedRevision: c.revision);
    expect(c.recognitionId, 2);
  });

  test('maps OCR boxes only to the unchanged generated text', () async {
    ocr = FakeTextRecognitionService.withLayout(
      (_) async => const OcrResult(
        'Başlık\nGövde',
        imageWidth: 100,
        imageHeight: 200,
        lines: [
          OcrLine(
            text: 'Başlık',
            blockIndex: 0,
            left: 10,
            top: 10,
            right: 80,
            bottom: 30,
          ),
          OcrLine(
            text: 'Gövde',
            blockIndex: 0,
            left: 10,
            top: 40,
            right: 80,
            bottom: 60,
          ),
        ],
      ),
    );
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);

    final generated = c.pageOcrLayoutFor(c.textController.text)!;
    expect(generated.imageWidth, 100);
    expect(generated.imageHeight, 200);
    expect(generated.mappedText, c.textController.text);
    expect(generated.lines.map((line) => (line.textStart, line.textEnd)), [
      (0, 6),
      (7, 12),
    ]);

    final edited = c.pageOcrLayoutFor('${c.textController.text}!');
    expect(edited?.mappedText, isNull);
    expect(edited?.lines.every((line) => line.textStart == null), isTrue);
  });

  test(
    'maps exactly after a formatter line-join without searching repeated text',
    () async {
      ocr = FakeTextRecognitionService.withLayout(
        (_) async => const OcrResult(
          'Üst bilgi\nbu-\nrada\nÜst bilgi',
          imageWidth: 100,
          imageHeight: 300,
          lines: [
            OcrLine(
              text: 'Üst bilgi',
              blockIndex: 0,
              left: 5,
              top: 5,
              right: 80,
              bottom: 20,
            ),
            OcrLine(
              text: 'bu-',
              blockIndex: 0,
              left: 5,
              top: 40,
              right: 35,
              bottom: 55,
            ),
            OcrLine(
              text: 'rada',
              blockIndex: 0,
              left: 5,
              top: 56,
              right: 42,
              bottom: 71,
            ),
            OcrLine(
              text: 'Üst bilgi',
              blockIndex: 0,
              left: 5,
              top: 180,
              right: 80,
              bottom: 195,
            ),
          ],
        ),
      );
      final c = await withImage();
      addTearDown(c.dispose);
      await c.extractText(expectedRevision: c.revision);

      final layout = c.pageOcrLayoutFor(c.textController.text)!;
      expect(c.textController.text, 'Üst bilgi burada Üst bilgi');
      expect(layout.lines.first.textStart, 0);
      expect(layout.lines[1].textStart, isNull);
      expect(layout.lines[2].textStart, isNull);
      expect(layout.lines[3].textStart, 17);
      expect(layout.lines[3].textEnd, 26);
    },
  );

  test(
    'batch copy preserves OCR and edits without sharing draft state',
    () async {
      ocr = FakeTextRecognitionService((_) async => 'bir\niki');
      final original = await withImage();
      addTearDown(original.dispose);
      original.rotate(1);
      await original.extractText(expectedRevision: original.revision);
      original.setJoinLines(false, expectedRevision: original.revision);
      original.textController.value = const TextEditingValue(
        text: 'Düzenleme',
        selection: TextSelection(baseOffset: 1, extentOffset: 4),
      );
      final copy = original.copyForBatch();
      addTearDown(copy.dispose);
      expect(copy.selection?.id, original.selection?.id);
      expect(copy.selection?.file.path, '/a.jpg');
      expect(copy.quarterTurns, 1);
      expect(copy.textController.value, original.textController.value);
      expect(copy.joinLines, isFalse);
      expect(copy.hasEditedText, isTrue);

      copy.setJoinLines(true, expectedRevision: copy.revision);
      expect(copy.textController.text, 'bir iki');
      copy.applySelectedFile(XFile('/replacement.jpg'));
      expect(original.selection?.file.path, '/a.jpg');
      expect(original.quarterTurns, 1);
      expect(original.textController.text, 'Düzenleme');
      expect(original.joinLines, isFalse);
      original.setJoinLines(true, expectedRevision: original.revision);
      expect(original.textController.text, 'bir iki');
    },
  );

  test('detects edits and notifies only when the state flips', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    var notified = 0;
    c.addListener(() => notified++);

    expect(c.hasEditedText, isFalse);
    c.textController.text = 'ham metin!';
    expect(c.hasEditedText, isTrue);
    expect(notified, 1);
    c.textController.text = 'ham metin!!';
    expect(notified, 1);
    c.textController.text = 'ham metin';
    expect(c.hasEditedText, isFalse);
    expect(notified, 2);
  });

  test(
    'empty OCR notice clears on text changes, not selection changes',
    () async {
      ocr = FakeTextRecognitionService((_) async => '');
      final c = await withImage();
      addTearDown(c.dispose);
      c.textController.text = 'El yazısı';
      await c.extractText(expectedRevision: c.revision);
      expect(c.infoMessage, contains('Görselde metin bulunamadı'));

      c.textController.selection = const TextSelection.collapsed(offset: 2);
      expect(c.infoMessage, isNotNull);
      var notified = 0;
      c.addListener(() => notified++);
      c.textController.text = 'El yazısı!';
      expect(c.infoMessage, isNull);
      expect(notified, 1);
      c.textController.clear();
      expect(c.infoMessage, isNull);

      await c.extractText(expectedRevision: c.revision);
      expect(c.infoMessage, contains('Görselde metin bulunamadı'));
    },
  );

  test('joining lines does not count as an edit', () async {
    ocr = FakeTextRecognitionService((_) async => 'a\nb');
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    c.setJoinLines(true, expectedRevision: c.revision);
    expect(c.joinLines, isTrue);
    expect(c.textController.text, 'a b');
    expect(c.hasEditedText, isFalse);
  });

  test(
    'clearing OCR rejects stale confirmations and preserves the image',
    () async {
      final c = await withImage();
      addTearDown(c.dispose);
      c.rotate(1);
      await c.extractText(expectedRevision: c.revision);
      c.setJoinLines(false, expectedRevision: c.revision);
      final revision = c.revision;
      c.textController.text = 'yeni taslak';
      expect(
        c.clearText(expectedRevision: revision, expectedText: 'ham metin'),
        isFalse,
      );
      expect(c.textController.text, 'yeni taslak');
      expect(
        c.clearText(expectedRevision: revision, expectedText: 'yeni taslak'),
        isTrue,
      );
      expect(c.selection!.file.path, '/a.jpg');
      expect(c.quarterTurns, 1);
      expect(c.textController.text, isEmpty);
      expect(c.hasOcrResult, isFalse);
      expect(c.joinLines, isFalse);
      c.setJoinLines(true, expectedRevision: c.revision);
      expect(c.textController.text, isEmpty);
      expect(
        c.clearText(expectedRevision: revision, expectedText: ''),
        isFalse,
      );
    },
  );

  test('blocks a second pick and OCR while busy', () async {
    final gate = Completer<XFile?>();
    onPick = () => gate.future;
    final c = create();
    addTearDown(c.dispose);
    final first = c.pickImage();
    expect(c.isPicking, isTrue);
    expect(await c.pickImage(), isNull);
    gate.complete(XFile('/b.jpg'));
    final candidate = await first;
    expect(c.isBusy, isTrue);
    c.applyPick(candidate!);
    expect(c.isBusy, isFalse);
    expect(c.selection?.file.path, '/b.jpg');
  });

  test('a cancelled or failed pick keeps image and text', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    c.textController.text = 'düzenlendi';

    onPick = () async => null;
    expect(await c.pickImage(), isNull);
    expect(c.isBusy, isFalse);
    expect(c.selection?.file.path, '/a.jpg');
    expect(c.textController.text, 'düzenlendi');

    onPick = () async => throw Exception('boom');
    expect(await c.pickImage(), isNull);
    expect(c.isBusy, isFalse);
    expect(c.errorMessage, contains('Görsel seçilemedi'));
    expect(c.textController.text, 'düzenlendi');
  });

  test('discarding a candidate releases busy and keeps state', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    onPick = () async => XFile('/c.jpg');
    final candidate = await c.pickImage();
    c.discardPick(candidate!);
    expect(c.isBusy, isFalse);
    expect(c.selection?.file.path, '/a.jpg');
    expect(c.applyPick(candidate), isFalse);
    expect(c.selection?.file.path, '/a.jpg');
  });

  test('rejects a confirmation made against an older revision', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    final stale = c.revision;
    c.rotate(1);

    c.removeImage(expectedRevision: stale);
    expect(c.selection, isNotNull);
    c.setJoinLines(false, expectedRevision: stale);
    expect(c.joinLines, isTrue);
    final calls = ocr.paths.length;
    await c.extractText(expectedRevision: stale);
    expect(ocr.paths.length, calls);
  });

  test('a preview error drops the image but keeps the text', () async {
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    c.textController.text = 'düzenlendi';
    final id = c.selection!.id;

    c.onPreviewError(id + 1);
    expect(c.selection, isNotNull);
    c.onPreviewError(id);
    expect(c.selection, isNull);
    expect(c.textController.text, 'düzenlendi');
    expect(c.errorMessage, isNotNull);
  });

  test('a failed OCR shows an error and releases busy', () async {
    ocr = FakeTextRecognitionService((_) async => throw Exception('x'));
    final c = await withImage();
    addTearDown(c.dispose);
    await c.extractText(expectedRevision: c.revision);
    expect(c.errorMessage, contains('Metin çıkarılamadı'));
    expect(c.isBusy, isFalse);
    expect(c.hasRecognizedText, isFalse);
  });

  test(
    'a late OCR result after dispose changes nothing but cleans up',
    () async {
      final gate = Completer<OcrResult>();
      ocr = FakeTextRecognitionService.withLayout((_) => gate.future);
      final c = await withImage();
      c.rotate(1);
      final run = c.extractText(expectedRevision: c.revision);
      await pumpEventQueue();
      expect(rotation.created, hasLength(1));
      expect(rotation.deleted, isEmpty);

      var notified = 0;
      c.addListener(() => notified++);
      c.dispose();
      gate.complete(const OcrResult('geç sonuç'));
      await run;

      expect(notified, 0);
      expect(rotation.deleted, ['/tmp/rotated_1.jpg']);
    },
  );

  test('recovers a lost image without confirmation', () async {
    final c = create(canRecover: true);
    addTearDown(c.dispose);
    await c.recoverLostImage();
    expect(c.selection?.file.path, '/lost.jpg');
    expect(c.isBusy, isFalse);
  });

  test('late recovery does not overwrite a draft', () async {
    final gate = Completer<XFile?>();
    final c = ImageImportController(
      pickerService: FakeImagePickerService(
        canRecoverLostImage: true,
        onRetrieveLost: () => gate.future,
      ),
      textRecognitionService: ocr,
      rotationService: rotation,
      previewImageBuilder: _image,
    );
    addTearDown(c.dispose);
    final recovery = c.recoverLostImage();
    c.textController.text = 'Korunan taslak';
    gate.complete(XFile('/lost.jpg'));
    await recovery;
    expect(c.selection, isNull);
    expect(c.textController.text, 'Korunan taslak');
    expect(c.errorMessage, contains('taslağı korumak'));
  });
}
