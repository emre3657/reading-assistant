import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

import '../../listening/presentation/sentence_highlight.dart';
import '../../library/data/document_page.dart';
import '../../library/data/footnote_detector.dart';
import '../../library/data/ocr_line_mapping.dart';
import '../../library/data/page_ocr_layout.dart';
import '../services/image_picker_service.dart';
import '../services/image_crop_service.dart';
import '../services/crop_geometry.dart';
import '../services/image_rotation_service.dart';
import '../services/ocr_result.dart';
import '../services/ocr_reading_order.dart';
import '../services/ocr_text_formatter.dart';
import '../services/owned_image.dart';
import '../services/text_recognition_service.dart';

/// Creates the image used to preview a picked file.
typedef PreviewImageBuilder = ImageProvider Function(XFile file);

ImageProvider fileImageProvider(XFile file) => FileImage(File(file.path));

/// One successful pick or recovery. The id tells apart two selections of the
/// same file.
class ImageSelection {
  const ImageSelection(this.id, this.file, this.image);

  final int id;
  final XFile file;
  final ImageProvider image;
}

/// A chosen image that is not applied yet. The screen may ask
/// the user for confirmation, then must call exactly one of
/// [ImageImportController.applyPick] or [ImageImportController.discardPick].
class PickCandidate {
  PickCandidate._(this._id, this.file);

  final int _id;
  final XFile file;
}

/// State and async flows of the image import screen.
///
/// It knows nothing about widgets, dialogs or [BuildContext]. Flows that need
/// a confirmation are split in two: the screen asks, then calls the
/// controller with the [revision] it read before asking. If the state changed
/// while the user was deciding, the call is ignored.
///
/// The controller owns [textController] (creation, listener and dispose).
/// After [dispose] every method is a no-op. A running native OCR call is not
/// cancelled; its result is dropped, and the temporary rotated copy of that
/// run is still deleted when the call finishes.
class ImageImportController extends ChangeNotifier {
  ImageImportController({
    required this.pickerService,
    required this.textRecognitionService,
    required this.rotationService,
    required this.previewImageBuilder,
    this.cropService = const ImageCropService(),
    XFile? initialFile,
    OwnedImage? initialOwnedImage,
  }) {
    textController.addListener(_onTextChanged);
    if (initialFile != null) {
      _replaceSelection(
        ImageSelection(
          ++_lastSelectionId,
          initialFile,
          previewImageBuilder(initialFile),
        ),
      );
      _ownedCrop = initialOwnedImage?.retain();
    }
  }

  final ImagePickerService pickerService;
  final TextRecognitionService textRecognitionService;
  final ImageRotationService rotationService;
  final PreviewImageBuilder previewImageBuilder;
  final ImageCropService cropService;

  /// The text shown in the editable field. Owned and disposed here.
  final HighlightingTextEditingController textController =
      HighlightingTextEditingController();

  ImageSelection? _selection;
  int _quarterTurns = 0;
  int _lastSelectionId = 0;
  int _lastPickId = 0;
  int? _pendingPickId;
  int _revision = 0;
  int _recognitionId = 0;
  bool _isPicking = false;
  bool _isRecognizing = false;
  bool _isCropping = false;
  bool _hasEncounteredEmptyOcr = false;
  bool _disposed = false;
  OwnedImage? _ownedCrop;

  /// Text last placed in the field by the app (OCR or joined text); null when
  /// there is no OCR result. Used to tell whether the user edited the text.
  String? _generatedText;

  /// Unmodified OCR result of the current image; the line-joined text is
  /// always derived from it.
  OcrResult? _ocrResult;
  bool _joinLines = true;
  String? _errorMessage;
  String? _infoMessage;
  bool _lastHasEditedText = false;
  bool _lastHasText = false;
  String _lastText = '';
  List<XFile>? _recoveredBatch;

  ImageSelection? get selection => _selection;
  bool get hasImage => _selection != null;
  OwnedImage? retainOwnedImage() => _ownedCrop?.retain();

  /// Clockwise quarter turns (0-3) applied to the preview and to OCR input.
  /// Reset for every new selection.
  int get quarterTurns => _quarterTurns;
  bool get isPicking => _isPicking;
  bool get isRecognizing => _isRecognizing;
  bool get hasEncounteredEmptyOcr => _hasEncounteredEmptyOcr;
  bool get isBusy => _isPicking || _isRecognizing || _isCropping;
  bool get hasRecognizedText => _generatedText != null;
  bool get hasOcrResult => _ocrResult != null;
  bool get joinLines => _joinLines;
  String? get errorMessage => _errorMessage;
  String? get infoMessage => _infoMessage;
  List<XFile>? takeRecoveredBatch() {
    final files = _recoveredBatch;
    _recoveredBatch = null;
    return files;
  }

  /// Changes whenever the image, rotation or OCR text state changes in a way
  /// that makes an earlier confirmation stale. Typing does not change it.
  int get revision => _revision;

  /// Increases only when a new, non-empty OCR result has been applied to the
  /// text field. Errors, empty results, joining lines and rebuilds leave it
  /// unchanged, so the screen can react to new results (e.g. scroll).
  int get recognitionId => _recognitionId;

  PageOcrLayout? pageOcrLayoutFor(String pageText) {
    final ocr = _ocrResult;
    if (ocr == null) return null;

    final generatedText = _generatedText;
    final canMap = generatedText != null && pageText == generatedText;
    final ordered = orderOcrResult(ocr);
    return _pageOcrLayout(ocr, ordered, pageText, canMap: canMap);
  }

  PageOcrLayout? _pageOcrLayout(
    OcrResult ocr,
    OcrResult ordered,
    String pageText, {
    required bool canMap,
  }) {
    final width = ocr.imageWidth;
    final height = ocr.imageHeight;
    if (width == null || height == null) return null;
    final ranges = canMap
        ? mapOcrLinesToText([
            for (final line in ordered.lines) line.text,
          ], pageText)
        : null;
    final lines = <PageOcrLine>[
      for (var index = 0; index < ordered.lines.length; index++)
        PageOcrLine.fromOcr(
          ordered.lines[index],
          textStart: ranges?[index].start,
          textEnd: ranges?[index].end,
        ),
    ];
    return PageOcrLayout(
      sourceText: ocr.text,
      imageWidth: width,
      imageHeight: height,
      lines: List.unmodifiable(lines),
      mappedText: canMap ? pageText : null,
    );
  }

  String _joinedOcrText(OcrResult ocr, OcrResult ordered) {
    final text = joinOcrResult(ordered);
    final layout = _pageOcrLayout(ocr, ordered, text, canMap: true);
    if (layout == null) return text;
    final notes = scanPageFootnotes(
      DocumentPage(
        id: 0,
        documentId: 0,
        position: 0,
        text: text,
        ocrLayout: layout,
      ),
    ).notes;
    var result = text;
    for (var i = notes.length - 1; i > 0; i--) {
      final end = notes[i - 1].lines.last.range.end;
      final start = notes[i].lines.first.range.start;
      if (end > start) continue;
      final gap = text.substring(end, start);
      if (gap.trim().isNotEmpty || RegExp(r'\n[^\S\r\n]*\r?\n').hasMatch(gap)) {
        continue;
      }
      result = result.replaceRange(end, start, '\n\n');
    }
    return result;
  }

  /// True when the user changed the text after OCR (or typed it themselves).
  bool get hasEditedText {
    if (_disposed) return false;
    final text = textController.text;
    return text.isNotEmpty && text != _generatedText;
  }

  /// Copies a settled draft without sharing its editable state or listeners.
  ImageImportController copyForBatch() {
    if (_disposed || isBusy) {
      throw StateError('Cannot copy a disposed or busy image draft.');
    }
    final copy =
        ImageImportController(
            pickerService: pickerService,
            textRecognitionService: textRecognitionService,
            rotationService: rotationService,
            previewImageBuilder: previewImageBuilder,
            cropService: cropService,
          )
          .._selection = _selection
          .._quarterTurns = _quarterTurns
          .._lastSelectionId = _lastSelectionId
          .._revision = _revision
          .._recognitionId = _recognitionId
          .._hasEncounteredEmptyOcr = _hasEncounteredEmptyOcr
          .._generatedText = _generatedText
          .._ocrResult = _ocrResult == null
              ? null
              : OcrResult(
                  _ocrResult!.text,
                  lines: List.unmodifiable(_ocrResult!.lines),
                  imageWidth: _ocrResult!.imageWidth,
                  imageHeight: _ocrResult!.imageHeight,
                )
          .._joinLines = _joinLines;
    copy._ownedCrop = _ownedCrop?.retain();
    copy.textController.value = textController.value;
    copy
      .._errorMessage = _errorMessage
      .._infoMessage = _infoMessage;
    return copy;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onTextChanged() {
    if (_disposed) return;

    final text = textController.text;
    final edited = hasEditedText;
    final hasText = text.trim().isNotEmpty;
    final clearInfo = hasText && text != _lastText && _infoMessage != null;

    final changed =
        edited != _lastHasEditedText || hasText != _lastHasText || clearInfo;

    _lastText = text;
    _lastHasEditedText = edited;
    _lastHasText = hasText;
    if (clearInfo) _infoMessage = null;

    if (changed) _notify();
  }

  /// Replaces the image and drops everything tied to the old one: rotation,
  /// OCR result, join option and text. Must not be called while disposed.
  void _replaceSelection(ImageSelection? selection) {
    final oldCrop = _ownedCrop;
    _ownedCrop = null;
    _selection = selection;
    _quarterTurns = 0;
    _generatedText = null;
    _ocrResult = null;
    _joinLines = true;
    textController.clear();
    _revision++;
    _releaseAfterFrame(oldCrop);
  }

  void _releaseAfterFrame(OwnedImage? crop) {
    if (crop == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(crop.release()),
    );
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _validateCropPreview(ImageProvider image) async {
    final stream = ResizeImage(
      image,
      width: 1200,
      height: 1200,
      policy: ResizeImagePolicy.fit,
    ).resolve(ImageConfiguration.empty);
    final completer = Completer<void>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        info.dispose();
        if (!completer.isCompleted) completer.complete();
      },
      onError: (Object error, StackTrace? stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    try {
      await completer.future;
    } finally {
      stream.removeListener(listener);
    }
  }

  Future<bool> applyCrop(
    CropQuad bounds, {
    required int expectedRevision,
    required String expectedText,
  }) async {
    final selection = _selection;
    if (_disposed ||
        selection == null ||
        isBusy ||
        expectedRevision != _revision ||
        textController.text != expectedText) {
      return false;
    }
    _isCropping = true;
    _errorMessage = null;
    final source = _ownedCrop?.retain();
    _notify();
    OwnedCrop? result;
    try {
      result = await cropService.createCrop(
        selection.file.path,
        _quarterTurns,
        bounds,
      );
      if (_disposed ||
          _selection?.id != selection.id ||
          _revision != expectedRevision ||
          textController.text != expectedText) {
        await result.release();
        return false;
      }
      final file = XFile(result.path);
      final image = previewImageBuilder(file);
      await _validateCropPreview(image);
      if (_disposed ||
          _selection?.id != selection.id ||
          _revision != expectedRevision ||
          textController.text != expectedText) {
        await result.release();
        result = null;
        return false;
      }
      final oldCrop = _ownedCrop;
      _ownedCrop = result;
      result = null;
      _selection = ImageSelection(++_lastSelectionId, file, image);
      _quarterTurns = 0;
      _generatedText = null;
      _ocrResult = null;
      _hasEncounteredEmptyOcr = false;
      _infoMessage = null;
      _revision++;
      textController.clear();
      _releaseAfterFrame(oldCrop);
      return true;
    } catch (error, stack) {
      debugPrint('Görsel kırpılamadı: $error\n$stack');
      if (result != null) await result.release();
      if (!_disposed) {
        _errorMessage = 'Görsel kırpılamadı. Lütfen tekrar deneyin.';
      }
      return false;
    } finally {
      if (source != null) await source.release();
      if (!_disposed) {
        _isCropping = false;
        _notify();
      }
    }
  }

  /// Applies an image left by an Android activity restart. Needs no
  /// confirmation because nothing can have been edited yet.
  Future<void> recoverLostImage() async {
    if (_disposed || isBusy || !pickerService.canRecoverLostImage) return;
    final revision = _revision;
    _isPicking = true;
    XFile? recovered;
    String? error;
    try {
      recovered = await pickerService.retrieveLostImage();
    } on LostMultipleImagesException catch (lost) {
      if (revision == _revision && !hasEditedText && _selection == null) {
        if (lost.files.length > maxImagesPerSession) {
          error =
              'Tek seferde en fazla $maxImagesPerSession sayfa ekleyebilirsin.';
        } else if (lost.files.length == 1) {
          recovered = lost.files.single;
        } else {
          _recoveredBatch = lost.files;
        }
      } else {
        error = 'Önceki görseller mevcut taslağı korumak için açılmadı. Lütfen yeniden seçin.';
      }
    } on LostMultiplePageException {
      error =
          'Önceki görseller bir taslağa aitti. '
          'İlgili taslağı yeniden oluşturup görselleri seçin.';
    } on LostCameraPageException {
      error =
          'Önceki görsel bir taslağa aitti. '
          'İlgili taslağı yeniden oluşturup görseli seçin.';
    } catch (_) {
      error = 'Önceki fotoğraf seçimi kurtarılamadı. Lütfen tekrar seçin.';
    }
    if (_disposed) return;
    _isPicking = false;
    if (recovered != null &&
        (revision != _revision || hasEditedText || _selection != null)) {
      error =
          'Önceki görsel kurtarıldı ancak mevcut taslağı korumak için '
          'uygulanmadı. Lütfen görseli yeniden seçin.';
    } else if (recovered != null) {
      _replaceSelection(
        ImageSelection(
          ++_lastSelectionId,
          recovered,
          previewImageBuilder(recovered),
        ),
      );
    }
    _errorMessage = error;
    _notify();
  }

  /// Opens the gallery. Returns null when busy, cancelled or failed (the
  /// failure is in [errorMessage]); the busy state is then already released.
  /// On a result the busy state stays on until [applyPick] or [discardPick].
  Future<PickCandidate?> pickImage({
    bool camera = false,
    bool recoverToHome = true,
  }) async {
    if (_disposed || isBusy) return null;
    _isPicking = true;
    _errorMessage = null;
    _infoMessage = null;
    _notify();
    XFile? picked;
    String? error;
    try {
      picked = camera
          ? await pickerService.takePhoto(recoverToHome: recoverToHome)
          : await pickerService.pickFromGallery(recoverToHome: recoverToHome);
    } catch (_) {
      error = camera
          ? 'Fotoğraf çekilemedi. Kamera iznini ve kameranın kullanılabilirliğini kontrol edip tekrar deneyin.'
          : 'Görsel seçilemedi. Lütfen tekrar deneyin.';
    }
    if (_disposed) return null;
    if (picked == null) {
      // A cancelled pick keeps the current image and text.
      _isPicking = false;
      _errorMessage = error;
      _notify();
      return null;
    }
    final id = ++_lastPickId;
    _pendingPickId = id;
    return PickCandidate._(id, picked);
  }

  /// Applies a confirmed candidate. Returns false (and changes nothing) when
  /// the candidate is no longer the pending one.
  bool applyPick(PickCandidate candidate) {
    if (_disposed || _pendingPickId != candidate._id) return false;
    _pendingPickId = null;
    _isPicking = false;
    _replaceSelection(
      ImageSelection(
        ++_lastSelectionId,
        candidate.file,
        previewImageBuilder(candidate.file),
      ),
    );
    _errorMessage = null;
    _notify();
    return true;
  }

  void applySelectedFile(XFile file, {OwnedImage? ownedImage}) {
    if (_disposed || isBusy) return;
    _replaceSelection(
      ImageSelection(++_lastSelectionId, file, previewImageBuilder(file)),
    );
    _ownedCrop = ownedImage?.retain();
    _errorMessage = null;
    _infoMessage = null;
    _notify();
  }

  /// Drops a candidate (declined confirmation or closed screen). The current
  /// image and text stay as they are.
  void discardPick(PickCandidate candidate) {
    if (_disposed || _pendingPickId != candidate._id) return;
    _pendingPickId = null;
    _isPicking = false;
    _notify();
  }

  /// Drops the selection and releases any app-owned crop.
  void removeImage({required int expectedRevision}) {
    if (_disposed || isBusy || expectedRevision != _revision) return;
    _replaceSelection(null);
    _errorMessage = null;
    _infoMessage = null;
    _notify();
  }

  /// Ignores errors that belong to a selection that is no longer active. The
  /// text is kept: the user may have edited it.
  void onPreviewError(int selectionId) {
    if (_disposed || _selection?.id != selectionId) return;
    final oldCrop = _ownedCrop;
    _ownedCrop = null;
    _selection = null;
    _revision++;
    _errorMessage = 'Görsel görüntülenemedi. Lütfen başka bir görsel seçin.';
    _infoMessage = null;
    _releaseAfterFrame(oldCrop);
    _notify();
  }

  /// Rotates the image used for the preview and for the next OCR run. The
  /// recognized or edited text is kept.
  void rotate(int delta) {
    if (_disposed || _selection == null || isBusy) return;
    _quarterTurns = (_quarterTurns + delta) % 4;
    _revision++;
    _errorMessage = null;
    _infoMessage = null;
    _notify();
  }

  bool clearText({
    required int expectedRevision,
    required String expectedText,
  }) {
    if (_disposed ||
        isBusy ||
        expectedRevision != _revision ||
        textController.text != expectedText) {
      return false;
    }
    _generatedText = hasRecognizedText ? '' : null;
    _ocrResult = null;
    textController.clear();
    _revision++;
    _notify();
    return true;
  }

  /// Shows the reading-ordered OCR result, joined or not. Edits are
  /// replaced, so the screen must have confirmed first. [_generatedText]
  /// follows the displayed generated text, which keeps edit detection correct.
  void setJoinLines(bool value, {required int expectedRevision}) {
    final ocr = _ocrResult;
    if (_disposed || _isPicking || expectedRevision != _revision) {
      return;
    }
    _joinLines = value;
    if (ocr != null && !_isRecognizing) {
      final ordered = orderOcrResult(ocr);
      final display = value ? _joinedOcrText(ocr, ordered) : ordered.text;
      _generatedText = display;
      textController.value = TextEditingValue(text: display);
    }
    _revision++;
    _notify();
  }

  /// Runs OCR on the original file (or on a rotated temporary copy owned by
  /// this run). The screen confirms an overwrite of edited text first.
  Future<void> extractText({required int expectedRevision}) async {
    final selection = _selection;
    if (_disposed ||
        selection == null ||
        isBusy ||
        expectedRevision != _revision) {
      return;
    }

    _isRecognizing = true;
    _errorMessage = null;
    _infoMessage = null;
    final quarterTurns = _quarterTurns;
    final sourceCrop = _ownedCrop?.retain();
    _notify();
    OcrResult? ocr;
    String? error;
    // Temporary rotated copy owned by this OCR run; deleted only after OCR has
    // finished, whether it succeeded, failed or the controller was disposed.
    String? rotatedPath;
    var rotationFailed = false;
    try {
      var inputPath = selection.file.path;
      if (quarterTurns != 0) {
        try {
          rotatedPath = await rotationService.createRotatedCopy(
            inputPath,
            quarterTurns,
          );
        } catch (_) {
          rotationFailed = true;
          rethrow;
        }
        inputPath = rotatedPath;
      }
      // Without rotation the original picked file is used, not the downscaled
      // preview.
      ocr = await textRecognitionService.recognizeText(inputPath);
    } catch (_) {
      error = rotationFailed
          ? 'Görsel döndürülemedi. Döndürmeyi değiştirip tekrar deneyebilirsin.'
          : 'Metin çıkarılamadı. Tekrar denemek için "Metni çıkar" düğmesine bas.';
    } finally {
      if (rotatedPath != null) {
        try {
          await rotationService.deleteCopy(rotatedPath);
        } catch (_) {
          error = 'Geçici görsel temizlenemedi. Tekrar deneyebilirsin.';
          ocr = null;
        }
      }
      if (sourceCrop != null) await sourceCrop.release();
    }
    if (_disposed) return;
    if (_selection?.id != selection.id) {
      // The image went away while OCR was running; drop the result.
      _isRecognizing = false;
      _notify();
      return;
    }
    _isRecognizing = false;
    _errorMessage = error;
    if (ocr != null) {
      if (ocr.text.trim().isEmpty) {
        _hasEncounteredEmptyOcr = true;
        _infoMessage =
            'Görselde metin bulunamadı. Daha net veya daha yakın bir '
            'fotoğrafla "Metni çıkar" düğmesine tekrar basabilirsin.';
      } else {
        final ordered = orderOcrResult(ocr);
        final display = _joinLines
            ? _joinedOcrText(ocr, ordered)
            : ordered.text;
        _generatedText = display;
        _ocrResult = ocr;
        textController.value = TextEditingValue(text: display);
        _revision++;
        _recognitionId++;
      }
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _releaseAfterFrame(_ownedCrop);
    _ownedCrop = null;
    textController
      ..removeListener(_onTextChanged)
      ..dispose();
    super.dispose();
  }
}
