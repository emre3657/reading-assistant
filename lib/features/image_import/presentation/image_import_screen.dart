import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../theme/theme_settings_dialog.dart';
import '../../guide/guide_screen.dart';

import 'package:image_picker/image_picker.dart';

import '../../listening/presentation/listening_controller.dart';
import '../../listening/presentation/listening_controls.dart';
import '../../listening/presentation/reading_settings_dialog.dart';
import '../../listening/presentation/reading_preferences.dart';
import '../../listening/presentation/reading_page_surface.dart';
import '../../listening/presentation/sentence_follow.dart';
import '../../listening/services/speech_service.dart';

import '../../library/presentation/library_screen.dart';
import '../../library/presentation/page_swipe.dart';
import '../../library/presentation/backup_screen.dart';
import '../../library/presentation/save_document_dialog.dart';
import '../../library/data/document_store.dart';
import '../../library/data/saved_document.dart';
import '../../library/data/page_ocr_layout.dart';

import '../services/image_picker_service.dart';
import '../services/image_rotation_service.dart';
import '../services/crop_geometry.dart';
import '../services/document_scanner_service.dart';
import '../services/text_recognition_service.dart';

import 'image_import_controller.dart';
import 'crop_screen.dart';
import 'multi_page_screen.dart';
import 'widgets/add_page_source.dart';
import 'widgets/image_preview.dart';

export 'image_import_controller.dart'
    show PreviewImageBuilder, fileImageProvider;

const _externalLinks = {
  'support': 'https://emreekincidev.com/okuma-asistani/destek',
  'privacy': 'https://emreekincidev.com/okuma-asistani/gizlilik',
};

/// UI and dialogs of the image import flow. Controllers own processing state.
class ImageImportScreen extends StatefulWidget {
  const ImageImportScreen({
    super.key,
    this.pickerService = const ImagePickerService(),
    this.textRecognitionService = const TextRecognitionService(),
    this.rotationService = const ImageRotationService(),
    this.scannerService = const DocumentScannerService(),
    this.previewImageBuilder = fileImageProvider,
    this.speechService,
    this.returnText = false,
    this.onSavePage,
    this.onSavePageWithLayout,
    this.pageDocumentTitle,
    this.store,
    this.onSavePages,
    this.onSavePagesWithLayouts,
    this.batchController,
    this.batchPageNumber,
    this.batchPageCount,
    this.onBatchPageChange,
    this.batchTextValidated = false,
    this.scrollToBatchValidation = false,
    this.backupFileService = const BackupFileService(),
    this.createFromLibrary = false,
    this.initialCategory,
  });

  final ImagePickerService pickerService;
  final TextRecognitionService textRecognitionService;
  final ImageRotationService rotationService;
  final DocumentScannerService scannerService;
  final PreviewImageBuilder previewImageBuilder;

  /// An injected service remains owned by its caller.
  final SpeechService? speechService;

  /// When true, returns the visible text to the calling page editor.
  final bool returnText;

  /// Appends the visible text to an existing content. The caller owns storage.
  final Future<void> Function(String text)? onSavePage;
  final Future<void> Function(String text, PageOcrLayout? ocrLayout)?
  onSavePageWithLayout;
  final String? pageDocumentTitle;
  final DocumentStore? store;
  final Future<void> Function(List<String> texts)? onSavePages;
  final Future<void> Function(
    List<String> texts,
    List<PageOcrLayout?> ocrLayouts,
  )?
  onSavePagesWithLayouts;
  final ImageImportController? batchController;
  final int? batchPageNumber;
  final int? batchPageCount;
  final ValueChanged<int>? onBatchPageChange;
  final bool batchTextValidated;
  final bool scrollToBatchValidation;
  final BackupFileService backupFileService;

  /// Creates a new document on a route pushed from the library and pops with
  /// a result once saved.
  final bool createFromLibrary;
  final DocumentCategory? initialCategory;

  @override
  State<ImageImportScreen> createState() => _ImageImportScreenState();
}

class _ImageImportScreenState extends State<ImageImportScreen>
    with WidgetsBindingObserver {
  Future<void> _openExternalLink(String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on PlatformException {
      // The platform could not open the link.
    } on MissingPluginException {
      // The platform launcher is unavailable.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Bağlantı açılamadı.')));
  }

  late final ImageImportController _controller;
  late final ListeningController _listening;
  ReadingPreferences? _preferences;
  ReadingPreferences? _ownedPreferences;
  int _preferencesErrorRevision = 0;

  SpeechService? _ownedSpeechService;

  final _joinSectionKey = GlobalKey();
  final _batchErrorKey = GlobalKey();
  final _followKey = GlobalKey<SentenceFollowState>();
  final _followTextKey = GlobalKey();
  final _contentScrollController = ScrollController();
  final _textFocus = FocusNode();

  int _lastRecognitionId = 0;
  int _scrollToken = 0;
  ListeningStatus _lastListeningStatus = ListeningStatus.idle;

  bool _stopActionPending = false;
  bool _stopActionStopping = false;
  bool _saveDialogOpen = false;
  bool _openingLibrary = false;
  bool _foreground = true;
  int _lifecycleToken = 0;
  bool _openingBackup = false;
  bool _pickingBatch = false;
  bool _pickerActive = false;
  bool _cropOpen = false;
  bool _batchNavigationPending = false;
  bool _manualEntry = false;
  bool _pageSaving = false;
  bool _pageExitInProgress = false;
  bool _allowPagePop = false;
  String? _lastSavedHomeText;
  int? _lastSavedHomeSelectionId;
  String? _pageError;
  bool _pageHasHadValidText = false;
  bool _pageTextError = false;
  bool _validationScrollPending = false;
  int? _readyPreviewId;
  bool get _batchEmptyTextError =>
      widget.batchController != null &&
      (widget.batchTextValidated || _controller.hasEncounteredEmptyOcr) &&
      _controller.textController.text.trim().isEmpty;

  bool get _creating => widget.createFromLibrary;
  bool get _addingPage =>
      widget.onSavePage != null || widget.onSavePageWithLayout != null;
  bool get _hasUnsavedHomeContent =>
      (_controller.textController.text.isNotEmpty &&
          _controller.textController.text != _lastSavedHomeText) ||
      (_controller.hasImage &&
          _controller.selection?.id != _lastSavedHomeSelectionId);
  DocumentStore get _store =>
      widget.store ?? _preferences?.store ?? DocumentStore.instance;
  bool get _pageLocked =>
      _pageSaving ||
      _pageExitInProgress ||
      _saveDialogOpen ||
      _openingLibrary ||
      _pickingBatch ||
      _openingBackup ||
      _cropOpen ||
      _stopActionStopping;

  bool get _listeningTransitioning =>
      _listening.status == ListeningStatus.starting ||
      _listening.status == ListeningStatus.stopping;

  @override
  void initState() {
    super.initState();

    _controller =
        widget.batchController ??
        ImageImportController(
          pickerService: widget.pickerService,
          textRecognitionService: widget.textRecognitionService,
          rotationService: widget.rotationService,
          previewImageBuilder: widget.previewImageBuilder,
        );
    if (widget.batchController != null) {
      _manualEntry = true;
      _lastRecognitionId = _controller.recognitionId;
      if (widget.scrollToBatchValidation && _batchEmptyTextError) {
        _scheduleValidationScroll();
      }
    }
    if (!_addingPage && !widget.returnText && widget.batchController == null) {
      unawaited(_controller.recoverLostImage());
    }

    _controller.addListener(_onImportChanged);

    final speechService =
        widget.speechService ?? (_ownedSpeechService = SpeechService());

    _listening = ListeningController(
      speechService: speechService,
      selectedVoice: () => _preferences?.deviceVoice,
      onVoiceProblem: (key, unavailable) {
        if (!mounted || _preferences?.deviceVoice != key) return;
        if (unavailable) _preferences!.setDeviceVoice(null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              unavailable
                  ? 'Seçilen ses bulunamadı. Sistem varsayılanı kullanılacak.'
                  : 'Seçilen ses doğrulanamadı. Bu okumada sistem varsayılanı kullanılacak.',
            ),
          ),
        );
      },
    );
    _controller.textController.attachListening(_listening);
    _listening.addListener(_onListeningChanged);

    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final preferences =
        ReadingPreferencesScope.maybeOf(context) ??
        (widget.store == null
            ? ReadingPreferences.instance
            : (_ownedPreferences ??= ReadingPreferences(store: widget.store)));
    if (_preferences == preferences) return;
    _preferences?.removeListener(_onPreferencesChanged);
    if (_ownedPreferences != null && _ownedPreferences != preferences) {
      _ownedPreferences!.dispose();
      _ownedPreferences = null;
    }
    _preferences = preferences;
    preferences.addListener(_onPreferencesChanged);
    if (preferences.ready) {
      unawaited(_listening.setSpeed(preferences.speed));
      if (preferences.errorRevision > 0) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showPreferencesError(),
        );
      }
    } else {
      unawaited(preferences.load());
    }
  }

  void _onPreferencesChanged() {
    final preferences = _preferences!;
    if (preferences.ready && _listening.speed != preferences.speed) {
      unawaited(_listening.setSpeed(preferences.speed));
    }
    if (mounted) setState(() {});
    if (_preferencesErrorRevision != preferences.errorRevision) {
      _preferencesErrorRevision = preferences.errorRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showPreferencesError();
      });
    }
  }

  void _showPreferencesError() {
    final preferences = _preferences;
    if (!mounted ||
        preferences == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        !preferences.claimError(preferences.errorRevision)) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(preferences.errorMessage!)));
  }

  Future<void> _openReadingSettings() async {
    await showReadingSettings(
      context,
      preferences: _preferences!,
      listening: _listening,
    );
    if (mounted) _showPreferencesError();
  }

  Future<void> _openThemeSettings() async {
    await showThemeSettings(context, _preferences!);
    if (mounted) _showPreferencesError();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollToken++;

    _controller.removeListener(_onImportChanged);
    if (widget.batchController == null) {
      _controller.dispose();
    } else {
      _controller.textController.detachListening();
    }
    _preferences?.removeListener(_onPreferencesChanged);
    _ownedPreferences?.dispose();
    _contentScrollController.dispose();
    _textFocus.dispose();

    _listening.removeListener(_onListeningChanged);
    _listening.dispose();
    _ownedSpeechService?.dispose();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _foreground = true;
    // Temporary inactive states, such as system dialogs, do not stop reading.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _lifecycleToken++;
      _listening.stop();
    }
  }

  void _onListeningChanged() {
    final status = _listening.status;
    if (status == ListeningStatus.failed &&
        _lastListeningStatus != ListeningStatus.failed &&
        _listening.message != null &&
        mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(_listening.message!)));
    }
    _lastListeningStatus = status;
  }

  Future<void> _afterListeningConfirmation({
    required String title,
    required String content,
    String confirmLabel = 'Durdur ve devam et',
    required FutureOr<void> Function() action,
  }) async {
    if (_stopActionPending || _pageLocked || _listeningTransitioning) return;
    if (!_listening.isActive) {
      await action();
      return;
    }
    _stopActionPending = true;
    final token = _lifecycleToken;
    try {
      final confirmed = await _confirm(
        title: title,
        content: content,
        confirmLabel: confirmLabel,
      );
      if (!mounted || !confirmed || !_foreground || token != _lifecycleToken) {
        return;
      }
      if (_listening.isActive) {
        if (!_listening.canStop) return;
        setState(() => _stopActionStopping = true);
        await _listening.stop();
        if (!mounted || !_foreground || token != _lifecycleToken) return;
        if (_listening.status == ListeningStatus.failed) return;
        if (_listening.isActive) return;
      } else if (_listening.status == ListeningStatus.failed) {
        return;
      }
      if (_controller.isBusy) return;
      if (_stopActionStopping) setState(() => _stopActionStopping = false);
      await action();
    } finally {
      _stopActionPending = false;
      if (mounted && _stopActionStopping) {
        setState(() => _stopActionStopping = false);
      }
    }
  }

  Future<void> _editText() => _afterListeningConfirmation(
    title: 'Metin düzenlensin mi?',
    content: 'Metni düzenlemek için sesli okuma durdurulacak.',
    confirmLabel: 'Durdur ve düzenle',
    action: () async {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted &&
          !_pageLocked &&
          !_controller.isBusy &&
          !_listening.isActive) {
        _textFocus.requestFocus();
      }
    },
  );

  Future<void> _moveBatchPage(int delta) async {
    final number = widget.batchPageNumber;
    final count = widget.batchPageCount;
    if (_batchNavigationPending ||
        _controller.isBusy ||
        _pickerActive ||
        _pageLocked ||
        _listeningTransitioning ||
        number == null ||
        count == null ||
        number + delta < 1 ||
        number + delta > count ||
        widget.onBatchPageChange == null) {
      return;
    }
    setState(() => _batchNavigationPending = true);
    try {
      await _afterListeningConfirmation(
        title: 'Sayfa değiştirilsin mi?',
        content: 'Sayfayı değiştirmek için sesli okuma durdurulacak.',
        action: () {
          if (!mounted || _controller.isBusy || _pageLocked) return;
          FocusManager.instance.primaryFocus?.unfocus();
          _validationScrollPending = false;
          _scrollToken++;
          widget.onBatchPageChange!(delta);
        },
      );
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (mounted) setState(() => _batchNavigationPending = false);
    }
  }

  bool _canStartBatchSwipe(Offset position) {
    if (widget.batchController == null ||
        (widget.batchPageCount ?? 0) <= 1 ||
        _batchNavigationPending ||
        _controller.isBusy ||
        _pickerActive ||
        _pageLocked ||
        _listeningTransitioning) {
      return false;
    }
    final editable = _followTextKey.currentContext?.findRenderObject();
    if (editable is! RenderBox || !editable.attached) return true;
    return !(editable.localToGlobal(Offset.zero) & editable.size).contains(
      position,
    );
  }

  Future<void> _selectImage({bool camera = false}) async {
    if (_listening.isActive) return;

    final candidate = await _controller.pickImage(
      camera: camera,
      recoverToHome:
          !_addingPage &&
          !widget.returnText &&
          widget.batchController == null &&
          !_controller.hasImage &&
          _controller.textController.text.isEmpty,
    );
    if (candidate == null) return;

    var applied = false;

    try {
      // A cancelled picker never asks for confirmation.
      if (_controller.hasEditedText) {
        if (!mounted) return;

        final confirmed = await _confirm(
          title: 'Düzenlediğin metin silinsin mi?',
          content:
              'Yeni görsel seçilirse düzenlediğin metin silinecek. '
              'Metin henüz kaydedilmedi.',
          confirmLabel: 'Metni sil ve değiştir',
        );

        if (!confirmed || !mounted) return;
      }

      applied = _controller.applyPick(candidate);
      if (applied && mounted) setState(() => _manualEntry = false);
    } finally {
      if (!applied) _controller.discardPick(candidate);
    }
  }

  Future<void> _selectMultipleImages() async {
    if (_pickingBatch ||
        _controller.isBusy ||
        _listening.isActive ||
        _pageLocked) {
      return;
    }
    setState(() {
      _pickingBatch = true;
      _pickerActive = true;
    });
    List<XFile> files;
    try {
      files = await widget.pickerService.pickMultipleFromGallery(
        recoverToHome: !_addingPage && _controller.textController.text.isEmpty,
        limit: maxImagesPerSession,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _pickingBatch = false;
          _pickerActive = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Görsel seçilemedi. Lütfen tekrar deneyin.'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _pickerActive = false);
    if (files.isEmpty) {
      setState(() => _pickingBatch = false);
      return;
    }
    try {
      if (files.length > maxImagesPerSession) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Tek seferde en fazla $maxImagesPerSession sayfa ekleyebilirsin.',
            ),
          ),
        );
        return;
      }
      if (files.length == 1) {
        if (_controller.hasEditedText) {
          final confirmed = await _confirm(
            title: 'Düzenlediğin metin silinsin mi?',
            content: 'Yeni görsel seçilirse düzenlediğin metin silinecek. Metin henüz kaydedilmedi.',
            confirmLabel: 'Metni sil ve değiştir',
          );
          if (!mounted || !confirmed) return;
        }
        _controller.applySelectedFile(files.single);
        setState(() => _manualEntry = false);
        return;
      }
      if (_addingPage &&
          (_controller.hasImage ||
              _controller.textController.text.isNotEmpty)) {
        final confirmed = await _confirm(
          title: 'Mevcut sayfa taslağı kapatılsın mı?',
          content:
              'Toplu kayıt tamamlanırsa mevcut sayfa taslağın kapatılacak. '
              'Toplu işlemden kaydetmeden çıkarsan taslağın korunur.',
          confirmLabel: 'Toplu işleme devam et',
        );
        if (!mounted || !confirmed) return;
      }
      await _openBatch(files);
    } finally {
      if (mounted) setState(() => _pickingBatch = false);
    }
  }

  Future<void> _scanImages() async {
    if (_pickingBatch ||
        _controller.isBusy ||
        _listening.isActive ||
        _pageLocked) {
      return;
    }
    final replace =
        _controller.hasImage ||
        widget.batchController != null ||
        widget.returnText;
    setState(() {
      _pickingBatch = true;
      _pickerActive = true;
    });
    ScannedImages? result;
    try {
      try {
        result = await widget.scannerService.scan(
          limit: replace ? 1 : maxImagesPerSession,
        );
      } catch (error, stack) {
        debugPrint('Belge taranamadı: $error\n$stack');
        if (mounted) {
          _showScanMessage(
            'Belge taranamadı. Kamera iznini kontrol edebilir veya '
            'Fotoğraf çek seçeneğini kullanabilirsin.',
          );
        }
        return;
      }
      if (!mounted || result == null || result.images.isEmpty) return;
      setState(() => _pickerActive = false);
      if (replace && (result.discardedPages > 0 || result.images.length != 1)) {
        _showScanMessage('Görsel değiştirmek için yalnız bir sayfa tarayın.');
        return;
      }
      if (result.discardedPages > 0) {
        _showScanMessage(
          '${result.discardedPages} sayfa sınırı aştığı için alınmadı; '
          'ilk ${result.images.length} sayfa kullanılacak.',
        );
      }
      if (result.images.length == 1) {
        if (_controller.hasEditedText) {
          final confirmed = await _confirm(
            title: 'Düzenlediğin metin silinsin mi?',
            content: 'Yeni görsel seçilirse düzenlediğin metin silinecek. Metin henüz kaydedilmedi.',
            confirmLabel: 'Metni sil ve değiştir',
          );
          if (!mounted || !confirmed) return;
        }
        final image = result.images.single;
        _controller.applySelectedFile(XFile(image.path), ownedImage: image);
        setState(() => _manualEntry = false);
      } else {
        if (_addingPage &&
            (_controller.hasImage ||
                _controller.textController.text.isNotEmpty)) {
          final confirmed = await _confirm(
            title: 'Mevcut sayfa taslağı kapatılsın mı?',
            content:
                'Toplu kayıt tamamlanırsa mevcut sayfa taslağın kapatılacak. '
                'Toplu işlemden kaydetmeden çıkarsan taslağın korunur.',
            confirmLabel: 'Toplu işleme devam et',
          );
          if (!mounted || !confirmed) return;
        }
        await _openBatch([
          for (final image in result.images) XFile(image.path),
        ], scannedImages: result.images);
      }
    } finally {
      try {
        if (result != null) await result.release();
      } finally {
        if (mounted) {
          setState(() {
            _pickingBatch = false;
            _pickerActive = false;
          });
        }
      }
    }
  }

  void _showScanMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addPages() async {
    if (_pickingBatch ||
        _controller.isBusy ||
        _listening.isActive ||
        _pageLocked) {
      return;
    }
    setState(() => _pickingBatch = true);
    try {
      final source = await chooseAddPageSource(context);
      if (!mounted || source == null) return;
      setState(() => _pickerActive = true);
      final List<XFile> files;
      ScannedImages? scanned;
      try {
        if (source == AddPageSource.camera) {
          final file = await widget.pickerService.takePhoto(
            recoverToHome: false,
          );
          files = [?file];
        } else if (source == AddPageSource.gallery) {
          files = await widget.pickerService.pickMultipleFromGallery(
            recoverToHome: false,
            limit: maxImagesPerSession - 1,
          );
        } else {
          scanned = await widget.scannerService.scan(
            limit: maxImagesPerSession - 1,
          );
          files = [
            for (final image in scanned?.images ?? <ScannedImage>[])
              XFile(image.path),
          ];
        }
      } catch (error, stack) {
        debugPrint('Sayfalar eklenemedi: $error\n$stack');
        if (mounted) {
          _showScanMessage(
            source == AddPageSource.scanner
                ? 'Belge taranamadı. Fotoğraf çek seçeneğini kullanabilir veya tekrar deneyebilirsin.'
                : 'Görseller eklenemedi. Tekrar deneyebilirsin.',
          );
        }
        return;
      }
      try {
        if (!mounted || files.isEmpty) return;
        setState(() => _pickerActive = false);
        final remaining = maxImagesPerSession - 1;
        if (files.length > remaining) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Bu taslağa en fazla $remaining sayfa daha ekleyebilirsin.',
              ),
            ),
          );
          return;
        }
        if (scanned != null && scanned.discardedPages > 0) {
          _showScanMessage(
            '${scanned.discardedPages} sayfa sınırı aştığı için alınmadı; '
            'ilk ${files.length} sayfa kullanılacak.',
          );
        }
        await _openBatch(
          files,
          initialController: _controller,
          scannedImages: scanned?.images,
        );
      } finally {
        if (scanned != null) await scanned.release();
      }
    } finally {
      if (mounted) {
        setState(() {
          _pickingBatch = false;
          _pickerActive = false;
        });
      }
    }
  }

  Future<void> _openBatch(
    List<XFile> files, {
    ImageImportController? initialController,
    List<ScannedImage>? scannedImages,
  }) async {
    final savedCount = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ReadingPreferencesScope(
          preferences: _preferences!,
          child: MultiPageScreen(
            files: files,
            pickerService: widget.pickerService,
            textRecognitionService: widget.textRecognitionService,
            rotationService: widget.rotationService,
            scannerService: widget.scannerService,
            scannedImages: scannedImages,
            previewImageBuilder: widget.previewImageBuilder,
            speechService: _listening.speechService,
            store: _store,
            onSavePages: widget.onSavePages,
            onSavePagesWithLayouts: widget.onSavePagesWithLayouts,
            documentTitle: widget.pageDocumentTitle,
            initialController: initialController,
            initialCategory: widget.initialCategory,
          ),
        ),
      ),
    );
    if (!mounted || savedCount == null) return;
    if (_addingPage || _creating) {
      await _closePage(savedCount);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Sayfalar kaydedildi.')));
    }
  }

  Future<void> _removeImage() async {
    if (_controller.isBusy || _listening.isActive) return;

    final revision = _controller.revision;

    if (_controller.hasEditedText) {
      final confirmed = await _confirm(
        title: 'Düzenlediğin metin silinsin mi?',
        content:
            'Görsel kaldırılırsa düzenlediğin metin de silinecek. '
            'Metin henüz kaydedilmedi.',
        confirmLabel: 'Metni sil ve kaldır',
      );

      if (!confirmed || !mounted) return;
    }

    _controller.removeImage(expectedRevision: revision);
  }

  Future<void> _cropImage() async {
    final selection = _controller.selection;
    if (selection == null ||
        _controller.isBusy ||
        _listening.isActive ||
        _pageLocked) {
      return;
    }
    final revision = _controller.revision;
    final text = _controller.textController.text;
    final retained = _controller.retainOwnedImage();
    setState(() => _cropOpen = true);
    try {
      final route = MaterialPageRoute<CropQuad>(
        builder: (_) => CropScreen(
          image: selection.image,
          quarterTurns: _controller.quarterTurns,
        ),
      );
      final bounds = await Navigator.of(context).push(route);
      await route.completed;
      if (!mounted || bounds == null || bounds == const CropQuad.full()) {
        return;
      }
      if (_controller.revision != revision ||
          _controller.textController.text != text ||
          _controller.selection?.id != selection.id) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Görsel veya metin değişti. Kırpmayı tekrar deneyin.',
            ),
          ),
        );
        return;
      }
      if (text.isNotEmpty || _controller.hasOcrResult) {
        final confirmed = await _confirm(
          title: 'Mevcut metin temizlensin mi?',
          content: 'Kırpma uygulanınca mevcut metin temizlenecek. Görselden yeniden metin çıkarabilirsin.',
          confirmLabel: 'Kırpmayı uygula',
        );
        if (!mounted || !confirmed) return;
      }
      final applied = await _controller.applyCrop(
        bounds,
        expectedRevision: revision,
        expectedText: text,
      );
      if (mounted && !applied && _controller.errorMessage == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Görsel veya metin değişti. Kırpmayı tekrar deneyin.',
            ),
          ),
        );
      }
    } finally {
      if (retained != null) await retained.release();
      if (mounted) setState(() => _cropOpen = false);
    }
  }

  Future<void> _setJoinLines(bool value) async {
    if (_controller.isPicking || _listening.isActive || !_controller.hasImage) {
      return;
    }

    final revision = _controller.revision;

    if (!_controller.isRecognizing &&
        _controller.hasOcrResult &&
        _controller.hasEditedText) {
      final confirmed = await _confirm(
        title: 'Düzenlediğin metin silinsin mi?',
        content:
            'Satır birleştirme ayarı değiştirilirse düzenlediğin metin '
            'ham OCR sonucundan yeniden oluşturulacak. Metin henüz '
            'kaydedilmedi.',
        confirmLabel: 'Metni sil ve uygula',
      );

      if (!confirmed || !mounted) return;
    }

    _controller.setJoinLines(value, expectedRevision: revision);
  }

  Future<void> _extractText() async {
    if (!_controller.hasImage || _controller.isBusy || _listening.isActive) {
      return;
    }

    final revision = _controller.revision;

    if (_controller.hasEditedText ||
        (widget.batchController != null &&
            _controller.textController.text.isNotEmpty)) {
      final confirmed = await _confirm(
        title: 'Metnin üzerine yazılsın mı?',
        content:
            'Düzenlediğin metin, yeniden çıkarılan metinle değiştirilecek.',
        confirmLabel: 'Üzerine yaz',
      );

      if (!confirmed || !mounted) return;
    }

    await _controller.extractText(expectedRevision: revision);
  }

  Future<void> _clearText({bool close = false}) async {
    if (_controller.isBusy || _listening.isActive || _pageLocked) return;
    final text = _controller.textController.text;
    final revision = _controller.revision;
    if (text.isNotEmpty) {
      final confirmed = await _confirm(
        title: 'Metin temizlensin mi?',
        content: close
            ? 'Metin temizlenecek ve yazma alanı kapatılacak.'
            : 'Metin temizlenecek.',
        confirmLabel: close ? 'Temizle ve kapat' : 'Temizle',
      );
      if (!mounted || !confirmed) return;
    }
    if (_controller.isBusy || _listening.isActive || _pageLocked) return;
    _scrollToken++;
    if (!_controller.clearText(
      expectedRevision: revision,
      expectedText: text,
    )) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Metin değişti. Tekrar deneyebilirsin.'),
          ),
        );
      }
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (close && mounted) setState(() => _manualEntry = false);
  }

  Future<bool> _confirm({
    required String title,
    required String content,
    required String confirmLabel,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );

    return confirmed ?? false;
  }

  Future<void> _startListening() async {
    if (_controller.isBusy ||
        _listening.isActive ||
        !(_preferences?.ready ?? false)) {
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();

    _followKey.currentState?.newSession();
    await _listening.start(_controller.textController.text);
  }

  void _onImportChanged() {
    if (_addingPage) {
      final hasText = _controller.textController.text.trim().isNotEmpty;
      if (hasText) {
        _pageHasHadValidText = true;
        if (_pageTextError) {
          setState(() => _pageTextError = false);
          _validationScrollPending = false;
          _scrollToken++;
        }
      } else if (_pageHasHadValidText && !_pageTextError) {
        setState(() => _pageTextError = true);
        _scheduleValidationScroll();
      }
    }
    final recovered = _controller.takeRecoveredBatch();
    if (recovered != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openBatch(recovered));
      });
    }
    final id = _controller.recognitionId;
    if (id == _lastRecognitionId) return;

    _lastRecognitionId = id;
    _scheduleScrollToText();
  }

  /// Scrolls to formatting options without requesting input focus.
  void _scheduleScrollToText() {
    if (_batchEmptyTextError || _pageTextError) {
      _scheduleValidationScroll();
      return;
    }
    _validationScrollPending = false;
    final token = ++_scrollToken;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _scrollToken) return;

      final sectionContext = _batchEmptyTextError
          ? _batchErrorKey.currentContext
          : _joinSectionKey.currentContext;
      if (sectionContext == null) return;

      final animate = !MediaQuery.disableAnimationsOf(context);

      Scrollable.ensureVisible(
        sectionContext,
        alignment: 0,
        duration: animate ? const Duration(milliseconds: 250) : Duration.zero,
        curve: Curves.easeOut,
      );
    });
  }

  void _scheduleValidationScroll() {
    _validationScrollPending = true;
    _queueValidationScroll(++_scrollToken);
  }

  void _queueValidationScroll(int token) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _scrollToken || !_validationScrollPending) {
        return;
      }
      if (!_batchEmptyTextError && !_pageTextError) {
        _validationScrollPending = false;
        return;
      }
      final selection = _controller.selection;
      if (selection != null && selection.id != _readyPreviewId) return;
      final target = _batchErrorKey.currentContext;
      if (target == null ||
          !_contentScrollController.hasClients ||
          !_contentScrollController.position.hasContentDimensions) {
        return;
      }
      _validationScrollPending = false;
      Scrollable.ensureVisible(
        target,
        alignment: 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onPreviewReady(int selectionId) {
    if (_controller.selection?.id != selectionId) return;
    _readyPreviewId = selectionId;
    if (_validationScrollPending) _queueValidationScroll(_scrollToken);
  }

  Future<void> _saveDocument() async {
    if (_saveDialogOpen ||
        _controller.isBusy ||
        (_listening.isActive &&
            (_addingPage ||
                widget.returnText ||
                (!_listening.canPause && !_listening.canResume))) ||
        _pageLocked) {
      return;
    }

    if (_addingPage) {
      await _persistPage();
      return;
    }

    final text = _controller.textController.text;
    if (text.trim().isEmpty) return;

    if (widget.returnText) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(text);
      return;
    }

    setState(() => _saveDialogOpen = true);
    final token = _lifecycleToken;

    try {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.canPause) {
        await _listening.pause();
        if (!mounted || !_listening.canResume) return;
      }
      if (!mounted || !_foreground || token != _lifecycleToken) return;

      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => SaveDocumentDialog(
          text: text,
          ocrLayout: _controller.pageOcrLayoutFor(text),
          initialCategory: widget.initialCategory,
          store: _store,
        ),
      );

      if (!mounted || saved != true) return;
      if (_creating) {
        await _closePage(1);
        return;
      }

      _lastSavedHomeText = text;
      _lastSavedHomeSelectionId = _controller.selection?.id;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Metin kaydedildi.')));
    } finally {
      if (mounted) setState(() => _saveDialogOpen = false);
    }
  }

  Future<void> _closePage(int? savedCount) async {
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _allowPagePop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop(savedCount);
  }

  Future<void> _persistPage() async {
    if (!_addingPage ||
        _pageSaving ||
        _controller.isBusy ||
        _listening.isActive) {
      return;
    }
    final text = _controller.textController.text;
    if (text.trim().isEmpty) {
      setState(() => _pageTextError = true);
      _scheduleValidationScroll();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _pageSaving = true;
      _pageError = null;
    });
    try {
      final layout = _controller.pageOcrLayoutFor(text);
      if (widget.onSavePageWithLayout case final save?) {
        await save(text, layout);
      } else {
        await widget.onSavePage?.call(text);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pageSaving = false;
        _pageError = 'Sayfa eklenemedi. Metnin korundu; tekrar deneyebilirsin.';
      });
      return;
    }
    if (mounted) await _closePage(1);
  }

  Future<void> _requestPageExit() async {
    if (!(_addingPage || _creating) ||
        _pageLocked ||
        _controller.isBusy ||
        _allowPagePop) {
      return;
    }
    setState(() => _pageExitInProgress = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.isActive) {
        await _listening.stop();
        if (!mounted) return;
        if (_listening.status == ListeningStatus.failed) {
          setState(
            () => _pageError = _listening.message ?? 'Okuma durdurulamadı.',
          );
          return;
        }
      }
      if (_controller.textController.text.isNotEmpty) {
        final choice = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => PopScope(
            canPop: false,
            child: AlertDialog(
              title: const Text('Kaydedilmemiş değişiklikler var'),
              content: const Text(
                'Bu sayfayı çıkmadan önce kaydetmek ister misin?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop('continue'),
                  child: const Text('Düzenlemeye devam et'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop('discard'),
                  child: const Text('Kaydetmeden çık'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop('save'),
                  child: const Text('Kaydet ve çık'),
                ),
              ],
            ),
          ),
        );
        if (!mounted || choice == null || choice == 'continue') return;
        if (choice == 'save') {
          if (_creating) {
            setState(() => _pageExitInProgress = false);
            await _saveDocument();
          } else {
            await _persistPage();
          }
          return;
        }
      }
      await _closePage(null);
    } finally {
      if (mounted) setState(() => _pageExitInProgress = false);
    }
  }

  Future<void> _requestHomeExit() async {
    if (_pageLocked || _controller.isBusy || _allowPagePop) return;
    setState(() => _pageExitInProgress = true);
    try {
      if (_hasUnsavedHomeContent) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            scrollable: true,
            title: const Text('Kaydedilmemiş içerik var'),
            content: const Text('Çıkarsan kaydedilmemiş içerik kaybolacak.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Kaydetmeden çık'),
              ),
            ],
          ),
        );
        if (!mounted || discard != true) return;
      }
      if (!mounted) return;
      if (Navigator.of(context).canPop()) {
        setState(() => _allowPagePop = true);
        await WidgetsBinding.instance.endOfFrame;
        if (mounted) Navigator.of(context).pop();
      } else {
        await SystemNavigator.pop();
      }
    } finally {
      if (mounted) setState(() => _pageExitInProgress = false);
    }
  }

  Future<void> _openLibrary() async {
    if (_controller.isBusy ||
        (_listening.isActive &&
            !_listening.canPause &&
            !_listening.canResume) ||
        _saveDialogOpen ||
        _pageLocked) {
      return;
    }

    setState(() => _openingLibrary = true);
    final token = _lifecycleToken;
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.canPause) {
        await _listening.pause();
        if (!mounted || !_listening.canResume) return;
      }
      if (!mounted || !_foreground || token != _lifecycleToken) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => ReadingPreferencesScope(
            preferences: _preferences!,
            child: LibraryScreen(
              store: _store,
              speechService: _listening.speechService,
              pickerService: widget.pickerService,
              textRecognitionService: widget.textRecognitionService,
              rotationService: widget.rotationService,
              previewImageBuilder: widget.previewImageBuilder,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingLibrary = false);
    }
  }

  Future<void> _openBackup() async {
    if (_openingBackup ||
        _controller.isBusy ||
        _saveDialogOpen ||
        _pageLocked ||
        _listening.status == ListeningStatus.stopping) {
      return;
    }
    setState(() => _openingBackup = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.isActive) {
        await _listening.stop();
        if (!mounted) return;
        if (_listening.status == ListeningStatus.failed) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_listening.message ?? 'Okuma durdurulamadı.'),
            ),
          );
          return;
        }
      }
      final restored = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BackupScreen(
            store: _store,
            preferences: _preferences!,
            files: widget.backupFileService,
          ),
        ),
      );
      if (mounted && restored == true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Yedek geri yüklendi.')));
      }
    } finally {
      if (mounted) setState(() => _openingBackup = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _controller,
        _controller.textController,
        _listening,
      ]),
      builder: (context, _) {
        final screen = _buildScreen(context);
        if (!_addingPage) {
          if (widget.returnText || widget.batchController != null) {
            return screen;
          }
          if (!_creating) {
            return PopScope(
              canPop:
                  _allowPagePop ||
                  (!_pageLocked &&
                      !_controller.isBusy &&
                      !_hasUnsavedHomeContent),
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) unawaited(_requestHomeExit());
              },
              child: screen,
            );
          }
          return PopScope(
            canPop: _allowPagePop,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) unawaited(_requestPageExit());
            },
            child: screen,
          );
        }
        return PopScope(
          canPop: _allowPagePop,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_requestPageExit());
          },
          child: screen,
        );
      },
    );
  }

  Widget _buildListeningPanel(BuildContext context) {
    if (_pageLocked && !_stopActionStopping) return const SizedBox.shrink();
    final hasText = _controller.textController.text.trim().isNotEmpty;

    if (!hasText) return const SizedBox.shrink();

    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final visible = !(keyboardOpen && !_listening.isActive);

    return _AnimatedPanel(
      visible: visible,
      child: AbsorbPointer(
        absorbing: _stopActionStopping,
        child: SafeArea(
          top: false,
          child: ListeningSurface(
            child: CompactListeningControls(
              key: const ValueKey('listening-panel'),
              listening: _listening,
              canStart:
                  !_listening.isActive &&
                  !_controller.isBusy &&
                  (_preferences?.ready ?? false),
              onStart: _startListening,
              onStop: () => unawaited(_listening.stop()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScreen(BuildContext context) {
    final controller = _controller;
    final selection = controller.selection;
    final hasImage = selection != null;
    final colorScheme = Theme.of(context).colorScheme;
    final errorMessage = controller.errorMessage;
    final infoMessage = controller.infoMessage;
    final listeningActive = _listening.isActive;
    final listeningTransitioning = _listeningTransitioning;
    final isHome =
        !widget.returnText && !_addingPage && widget.batchController == null;
    final homeTitle = _creating ? 'Yeni kayıt' : 'Okuma Asistanı';
    final media = MediaQuery.of(context);
    double? homeToolbarHeight;
    int? homeTitleLines;
    var scrollHomeTitle = false;
    if (isHome) {
      // AppBar normally clamps title scaling, so measure the system-scaled text.
      final titleWidth =
          media.size.width -
          media.padding.horizontal -
          3 * kMinInteractiveDimension -
          32 -
          ((ModalRoute.of(context)?.canPop ?? false) ? kToolbarHeight : 0);
      final title = TextPainter(
        text: TextSpan(
          text: homeTitle,
          style:
              Theme.of(context).appBarTheme.titleTextStyle ??
              Theme.of(context).textTheme.titleLarge,
        ),
        textDirection: Directionality.of(context),
        textScaler: media.textScaler,
      )..layout(maxWidth: titleWidth.clamp(1.0, double.infinity));
      homeToolbarHeight = (title.height + 16).clamp(
        kToolbarHeight,
        double.infinity,
      );
      homeTitleLines = title.computeLineMetrics().length;
      if (homeToolbarHeight > media.size.height / 2) {
        // Keep the content usable in a very short viewport.
        scrollHomeTitle = true;
        title.layout();
        homeToolbarHeight = (title.height + 16).clamp(
          kToolbarHeight,
          double.infinity,
        );
        homeTitleLines = 1;
      }
      title.dispose();
    }

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: homeToolbarHeight,
        backgroundColor: colorScheme.inversePrimary,
        bottom:
            widget.batchController != null &&
                widget.batchPageNumber != null &&
                widget.batchPageCount != null &&
                widget.onBatchPageChange != null
            ? PreferredSize(
                preferredSize: Size.fromHeight(_batchNavigationHeight(context)),
                child: MediaQuery(
                  data: media,
                  child: _buildBatchNavigation(context),
                ),
              )
            : null,
        title: isHome
            ? MediaQuery(
                data: media,
                child: scrollHomeTitle
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Text(homeTitle, maxLines: homeTitleLines),
                      )
                    : Text(homeTitle, maxLines: homeTitleLines),
              )
            : Text(
                widget.batchController != null
                    ? 'Sayfa taslağı'
                    : _addingPage
                    ? 'Sayfa ekle'
                    : 'Metin Çıkar',
              ),
        leading: _addingPage
            ? BackButton(
                onPressed: _pageSaving || _controller.isBusy
                    ? null
                    : () => unawaited(_requestPageExit()),
              )
            : null,
        actions: [
          if (!isHome)
            IconButton(
              tooltip: 'Görünüm ve sesli okuma',
              icon: const Icon(Icons.settings_outlined),
              onPressed: _pageLocked ? null : _openReadingSettings,
            ),
          if (widget.batchController != null)
            const SizedBox.shrink()
          else if (_addingPage)
            TextButton(
              key: const ValueKey('save-page'),
              onPressed:
                  _pageLocked ||
                      controller.isBusy ||
                      listeningTransitioning ||
                      controller.textController.text.trim().isEmpty
                  ? null
                  : () => _afterListeningConfirmation(
                      title: 'Sayfa kaydedilsin mi?',
                      content:
                          'Sayfayı kaydetmek için sesli okuma durdurulacak.',
                      action: _saveDocument,
                    ),
              child: Text(_pageSaving ? 'Kaydediliyor…' : 'Kaydet'),
            )
          else if (widget.returnText)
            TextButton(
              key: const ValueKey('use-ocr-text'),
              onPressed:
                  controller.isBusy ||
                      listeningTransitioning ||
                      controller.textController.text.trim().isEmpty
                  ? null
                  : () => _afterListeningConfirmation(
                      title: 'Metin kullanılsın mı?',
                      content: 'Metni kullanmak için sesli okuma durdurulacak.',
                      action: _saveDocument,
                    ),
              child: const Text('Metni kullan'),
            )
          else
            IconButton(
              tooltip: 'Metni kaydet',
              icon: const Icon(Icons.save_outlined),
              onPressed:
                  controller.isBusy ||
                      (listeningActive &&
                          !_listening.canPause &&
                          !_listening.canResume) ||
                      _pageLocked ||
                      _openingBackup ||
                      controller.textController.text.trim().isEmpty
                  ? null
                  : _saveDocument,
            ),
          if (isHome && !_creating)
            IconButton(
              tooltip: 'Kayıtlarım',
              icon: const Icon(Icons.library_books_outlined),
              onPressed:
                  controller.isBusy ||
                      _pageLocked ||
                      (listeningActive &&
                          !_listening.canPause &&
                          !_listening.canResume) ||
                      _openingBackup
                  ? null
                  : _openLibrary,
            ),
          if (isHome)
            PopupMenuButton<String>(
              tooltip: 'Diğer seçenekler',
              enabled: !_pageLocked,
              onSelected: (value) {
                if (value == 'reading-settings') {
                  if (!_pageLocked) unawaited(_openReadingSettings());
                } else if (_pageLocked || controller.isBusy) {
                  return;
                } else if (value == 'theme') {
                  unawaited(_openThemeSettings());
                } else if (value == 'backup') {
                  unawaited(_openBackup());
                } else if (value == 'guide') {
                  unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const GuideScreen(),
                      ),
                    ),
                  );
                } else if (_externalLinks.containsKey(value)) {
                  unawaited(_openExternalLink(_externalLinks[value]!));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'reading-settings',
                  child: Text('Görünüm ve sesli okuma'),
                ),
                PopupMenuItem(
                  value: 'theme',
                  enabled: !controller.isBusy,
                  child: const Text('Tema'),
                ),
                PopupMenuItem(
                  value: 'guide',
                  enabled: !controller.isBusy,
                  child: const Text('Kullanım rehberi'),
                ),
                PopupMenuItem(
                  value: 'backup',
                  enabled: !controller.isBusy,
                  child: const Text('Yedekle ve geri yükle'),
                ),
                PopupMenuItem(
                  value: 'support',
                  enabled: !controller.isBusy,
                  child: const Text('Destek'),
                ),
                PopupMenuItem(
                  value: 'privacy',
                  enabled: !controller.isBusy,
                  child: const Text('Gizlilik Politikası'),
                ),
              ],
            ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _pageLocked || _pickingBatch,
        child: PageSwipe(
          pageIdentity: widget.batchController,
          canStart: _canStartBatchSwipe,
          onSwipe: (delta) => unawaited(_moveBatchPage(delta)),
          child: SafeArea(
            child: SentenceFollow(
              key: _followKey,
              listening: _listening,
              preferences: _preferences!,
              textController: controller.textController,
              textKey: _followTextKey,
              scrollController: _contentScrollController,
              followTextSizeChanges: true,
              child: NotificationListener<ScrollStartNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0 &&
                      notification.dragDetails != null &&
                      _validationScrollPending) {
                    _validationScrollPending = false;
                    _scrollToken++;
                  }
                  return false;
                },
                child: SingleChildScrollView(
                  key: const ValueKey('content-scroll'),
                  controller: _contentScrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_addingPage) ...[
                        Text(
                          widget.pageDocumentTitle ?? '',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_pageError != null) ...[
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _pageError!,
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_pageSaving) ...[
                        const LinearProgressIndicator(
                          semanticsLabel: 'Sayfa kaydediliyor',
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (selection != null)
                        ImagePreview(
                          key: ValueKey(selection.id),
                          image: selection.image,
                          quarterTurns: controller.quarterTurns,
                          onReady: () => _onPreviewReady(selection.id),
                          onError: () {
                            controller.onPreviewError(selection.id);
                            if (_validationScrollPending) {
                              _queueValidationScroll(_scrollToken);
                            }
                          },
                        )
                      else
                        _EmptyState(
                          kind: _addingPage
                              ? _EmptyStateKind.addPage
                              : isHome
                              ? (_creating
                                    ? _EmptyStateKind.newRecord
                                    : _EmptyStateKind.home)
                              : _EmptyStateKind.other,
                        ),
                      if (errorMessage != null) ...[
                        const SizedBox(height: 16),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            errorMessage,
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ),
                      ],
                      if (infoMessage != null) ...[
                        const SizedBox(height: 16),
                        Semantics(liveRegion: true, child: Text(infoMessage)),
                      ],
                      const SizedBox(height: 16),
                      if (controller.isBusy || _pickerActive)
                        Center(
                          child: Column(
                            children: [
                              const CircularProgressIndicator(
                                semanticsLabel: 'Yükleniyor',
                              ),
                              if (controller.isRecognizing) ...[
                                const SizedBox(height: 8),
                                const Text('Metin çıkarılıyor…'),
                              ],
                            ],
                          ),
                        )
                      else ...[
                        if (hasImage) ...[
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: listeningTransitioning || _pageLocked
                                    ? null
                                    : () => _afterListeningConfirmation(
                                        title: 'Görsel kırpılsın mı?',
                                        content: 'Kırpmaya geçmek için sesli okuma durdurulacak.',
                                        action: _cropImage,
                                      ),
                                icon: const Icon(Icons.crop),
                                label: const Text('Kırp'),
                              ),
                              OutlinedButton.icon(
                                onPressed: listeningTransitioning
                                    ? null
                                    : () => _afterListeningConfirmation(
                                        title: 'Görsel sola döndürülsün mü?',
                                        content: 'Görseli döndürmek için sesli okuma durdurulacak.',
                                        action: () => controller.rotate(3),
                                      ),
                                icon: const Icon(Icons.rotate_left),
                                label: const Text('Sola döndür'),
                              ),
                              OutlinedButton.icon(
                                onPressed: listeningTransitioning
                                    ? null
                                    : () => _afterListeningConfirmation(
                                        title: 'Görsel sağa döndürülsün mü?',
                                        content: 'Görseli döndürmek için sesli okuma durdurulacak.',
                                        action: () => controller.rotate(1),
                                      ),
                                icon: const Icon(Icons.rotate_right),
                                label: const Text('Sağa döndür'),
                              ),
                            ],
                          ),
                          if (controller.quarterTurns != 0) ...[
                            const SizedBox(height: 8),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                'Görsel saat yönünde '
                                '${controller.quarterTurns * 90}° döndürüldü. '
                                'Metin çıkarma bu yönle yapılır.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: listeningTransitioning
                                ? null
                                : () => _afterListeningConfirmation(
                                    title: 'Metin çıkarılsın mı?',
                                    content: 'Görselden metin çıkarmak için sesli okuma durdurulacak.',
                                    action: _extractText,
                                  ),
                            icon: const Icon(Icons.text_snippet),
                            label: const Text('Metni çıkar'),
                          ),
                          ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: listeningTransitioning
                                  ? null
                                  : () => _afterListeningConfirmation(
                                      title: 'Görsel değiştirilsin mi?',
                                      content: 'Görseli değiştirmek için sesli okuma durdurulacak.',
                                      action: _selectImage,
                                    ),
                              icon: const Icon(Icons.photo_library),
                              label: const Text('Görseli değiştir'),
                            ),
                            if (widget.batchController == null) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: listeningTransitioning
                                    ? null
                                    : () => _afterListeningConfirmation(
                                        title: 'Görsel kaldırılsın mı?',
                                        content: 'Görseli kaldırmak için sesli okuma durdurulacak.',
                                        action: _removeImage,
                                      ),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Görseli kaldır'),
                              ),
                            ],
                          ],
                        ] else
                          FilledButton.icon(
                            key: const ValueKey('pick-multiple'),
                            onPressed: listeningTransitioning
                                ? null
                                : () => _afterListeningConfirmation(
                                    title: 'Görsel seçilsin mi?',
                                    content: 'Görsel seçmek için sesli okuma durdurulacak.',
                                    action:
                                        (widget.returnText ||
                                            widget.batchController != null
                                        ? () => _selectImage()
                                        : _selectMultipleImages),
                                  ),
                            icon: const Icon(Icons.photo_library),
                            label: const Text('Galeriden görsel seç'),
                          ),
                        if (widget.batchController == null) ...[
                          if (hasImage &&
                              !widget.returnText &&
                              (!_addingPage ||
                                  widget.onSavePages != null ||
                                  widget.onSavePagesWithLayouts != null)) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const ValueKey('add-draft-pages'),
                              onPressed: listeningTransitioning || _pickingBatch
                                  ? null
                                  : () => _afterListeningConfirmation(
                                      title: 'Sayfa eklensin mi?',
                                      content: 'Sayfa eklemek için sesli okuma durdurulacak.',
                                      action: _addPages,
                                    ),
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                              ),
                              label: const Text('Sayfa ekle'),
                            ),
                          ],
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: listeningTransitioning
                                ? null
                                : () => _afterListeningConfirmation(
                                    title: 'Fotoğraf çekilsin mi?',
                                    content: 'Fotoğraf çekmek için sesli okuma durdurulacak.',
                                    action: () => _selectImage(camera: true),
                                  ),
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: const Text('Fotoğraf çek'),
                          ),
                        ],
                        if (widget.batchController != null) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: listeningTransitioning
                                ? null
                                : () => _afterListeningConfirmation(
                                    title: 'Fotoğraf çekilsin mi?',
                                    content: 'Fotoğraf çekmek için sesli okuma durdurulacak.',
                                    action: () => _selectImage(camera: true),
                                  ),
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: const Text('Fotoğraf çek'),
                          ),
                        ],
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const ValueKey('scan-document'),
                          onPressed: listeningTransitioning || _pickingBatch
                              ? null
                              : () => _afterListeningConfirmation(
                                  title: 'Belge taransın mı?',
                                  content: 'Belge taramak için sesli okuma durdurulacak.',
                                  action: _scanImages,
                                ),
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: Text(
                            hasImage
                                ? 'Belge tarayarak değiştir'
                                : 'Belge tara',
                          ),
                        ),
                      ],
                      if (!widget.returnText &&
                          !hasImage &&
                          !controller.hasRecognizedText &&
                          !_manualEntry) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const ValueKey('create-text'),
                          onPressed: controller.isBusy || listeningActive
                              ? null
                              : () {
                                  setState(() => _manualEntry = true);
                                  _scheduleScrollToText();
                                },
                          icon: const Icon(Icons.edit_note),
                          label: const Text('Metin yaz veya yapıştır'),
                        ),
                      ],
                      if (hasImage) ...[
                        const SizedBox(height: 24),
                        SwitchListTile(
                          key: _joinSectionKey,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Satırları birleştir'),
                          subtitle: const Text(
                            'Satırları birleştirir; paragraf ve başlık ayrımlarını '
                            'tahmin eder.',
                          ),
                          value: controller.joinLines,
                          onChanged:
                              controller.isPicking || listeningTransitioning
                              ? null
                              : (value) => _afterListeningConfirmation(
                                  title: 'Satır ayarı değiştirilsin mi?',
                                  content: 'Satır ayarını değiştirmek için sesli okuma durdurulacak.',
                                  action: () => _setJoinLines(value),
                                ),
                        ),
                      ],
                      if (controller.hasRecognizedText || _manualEntry) ...[
                        if (!hasImage) const SizedBox(height: 24),
                        const SizedBox(height: 8),
                        ListenableBuilder(
                          listenable: controller.textController,
                          builder: (context, _) => Wrap(
                            key: hasImage ? null : _joinSectionKey,
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _addingPage
                                    ? 'Sayfa metni'
                                    : controller.hasRecognizedText
                                    ? 'Çıkarılan metin'
                                    : 'Metin',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              if (listeningActive) const _EditLockIcon(),
                              if (controller.textController.text.isNotEmpty)
                                TextButton(
                                  onPressed:
                                      controller.isBusy ||
                                          listeningTransitioning ||
                                          _pageLocked
                                      ? null
                                      : () => _afterListeningConfirmation(
                                          title: 'Metin temizlensin mi?',
                                          content: 'Metni temizlemek için sesli okuma durdurulacak.',
                                          action: _clearText,
                                        ),
                                  child: const Text('Temizle'),
                                ),
                              if (_manualEntry &&
                                  !controller.hasRecognizedText &&
                                  widget.batchController == null)
                                TextButton(
                                  onPressed:
                                      controller.isBusy ||
                                          listeningTransitioning ||
                                          _pageLocked
                                      ? null
                                      : () => _afterListeningConfirmation(
                                          title: 'Metin alanı kapatılsın mı?',
                                          content: 'Metin alanını kapatmak için sesli okuma durdurulacak.',
                                          action: () => _clearText(close: true),
                                        ),
                                  child: const Text('Kapat'),
                                ),
                            ],
                          ),
                        ),
                        if (_batchEmptyTextError || _pageTextError) ...[
                          const SizedBox(height: 4),
                          Semantics(
                            key: _batchErrorKey,
                            liveRegion: true,
                            child: Text(
                              _pageTextError ? 'Sayfa metni boş olamaz.' : 'Bu sayfanın metni boş. Metni çıkarın veya yazın.',
                              style: TextStyle(color: colorScheme.error),
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        ReadingPageSurface(
                          view: _preferences!.pageView,
                          child: Semantics(
                            label: listeningActive
                                ? 'Metin, düzenlemek için dokun'
                                : (controller.hasRecognizedText
                                      ? 'Çıkarılan metin'
                                      : 'Metin'),
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap:
                                  listeningActive &&
                                      !listeningTransitioning &&
                                      !controller.isBusy
                                  ? _editText
                                  : null,
                              child: KeyedSubtree(
                                key: _followTextKey,
                                child: TextField(
                                  key: ValueKey(
                                    _addingPage
                                        ? 'new-page-text'
                                        : 'import-text',
                                  ),
                                  controller: controller.textController,
                                  focusNode: _textFocus,
                                  style: readingInputTextStyle(
                                    context,
                                    _preferences!.textSize,
                                    _preferences!.lineSpacing,
                                  ),
                                  textAlign:
                                      _preferences!.textAlignment.textAlign,
                                  readOnly:
                                      controller.isRecognizing ||
                                      listeningActive ||
                                      _pageLocked,
                                  canRequestFocus: !listeningActive,
                                  enableInteractiveSelection: !listeningActive,
                                  // While locked, the parent handles taps.
                                  ignorePointers: listeningActive,
                                  minLines: 6,
                                  maxLines: null,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction: TextInputAction.newline,
                                  decoration: InputDecoration(
                                    hintText: controller.hasRecognizedText
                                        ? null
                                        : 'Metnini yaz veya buraya yapıştır.',
                                    alignLabelWithHint: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _controller.textController,
        builder: (context, _) => _buildListeningPanel(context),
      ),
    );
  }

  double _batchNavigationHeight(BuildContext context) {
    final text = TextPainter(
      text: TextSpan(
        text: '${widget.batchPageNumber} / ${widget.batchPageCount}',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final height = text.height.clamp(48.0, double.infinity);
    text.dispose();
    return height;
  }

  Widget _buildBatchNavigation(BuildContext context) {
    final number = widget.batchPageNumber!;
    final count = widget.batchPageCount!;
    final locked =
        _batchNavigationPending ||
        _controller.isBusy ||
        _pickerActive ||
        _pageLocked ||
        _listeningTransitioning;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Material(
      color: colors.surfaceContainerLow,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Semantics(
          container: true,
          label: 'Taslak sayfa gezinme',
          child: IconButtonTheme(
            data: IconButtonThemeData(
              style: IconButton.styleFrom(
                foregroundColor: colors.primary,
                disabledForegroundColor: colors.onSurface.withValues(
                  alpha: 0.38,
                ),
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('previous-draft-page'),
                  tooltip: 'Önceki sayfa',
                  onPressed: locked || number == 1
                      ? null
                      : () => unawaited(_moveBatchPage(-1)),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$number / $count',
                        key: const ValueKey('draft-page-indicator'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSurface,
                        ),
                        semanticsLabel: 'Sayfa $number / $count',
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('next-draft-page'),
                  tooltip: 'Sonraki sayfa',
                  onPressed: locked || number == count
                      ? null
                      : () => unawaited(_moveBatchPage(1)),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Original lock icon and tap-triggered tooltip.
class _EditLockIcon extends StatelessWidget {
  const _EditLockIcon();

  static const message = 'Düzenlemek için metne dokun';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Düzenleme kilitli. $message',
      excludeSemantics: true,
      child: Tooltip(
        message: message,
        triggerMode: TooltipTriggerMode.tap,
        excludeFromSemantics: true,
        child: const SizedBox(
          width: 48,
          height: 48,
          child: Icon(Icons.lock_outline, size: 20),
        ),
      ),
    );
  }
}

/// Animates keyboard-driven visibility while immediately disabling interaction.
class _AnimatedPanel extends StatelessWidget {
  const _AnimatedPanel({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);

    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
      curve: Curves.easeOut,
      child: child,
      builder: (context, factor, child) {
        if (factor == 0 && !visible) return const SizedBox.shrink();

        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: factor,
            child: IgnorePointer(
              key: const ValueKey('listening-panel-guard'),
              ignoring: !visible,
              child: ExcludeFocus(
                excluding: !visible,
                child: ExcludeSemantics(excluding: !visible, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _EmptyStateKind { home, newRecord, addPage, other }

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.kind});

  final _EmptyStateKind kind;

  @override
  Widget build(BuildContext context) {
    if (kind != _EmptyStateKind.other) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            _EmptyStateIcon(kind: kind),
            const SizedBox(height: 4),
            Text(
              kind == _EmptyStateKind.home
                  ? 'Bir sayfayı tara veya metin ekle, sonra sesli dinle.'
                  : kind == _EmptyStateKind.newRecord
                  ? 'Yeni bir kayıt için ilk sayfanı oluştur.'
                  : 'Eklemek istediğin sayfayı tara veya metnini ekle.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 32),
      child: Text(
        'Görselden metin çıkarabilir '
        'ya da kendin yazıp yapıştırabilirsin.',
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _EmptyStateIcon extends StatelessWidget {
  const _EmptyStateIcon({required this.kind});

  final _EmptyStateKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (kind) {
      _EmptyStateKind.home => Icons.description_outlined,
      _EmptyStateKind.newRecord => Icons.note_add_outlined,
      _EmptyStateKind.addPage => Icons.library_add_outlined,
      _EmptyStateKind.other => throw StateError('No icon for this empty state'),
    };
    return ExcludeSemantics(
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          shape: BoxShape.circle,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: 25, color: colors.onPrimaryContainer),
            if (kind == _EmptyStateKind.home)
              Positioned(
                right: 6,
                bottom: 8,
                child: Icon(
                  Icons.volume_up,
                  size: 14,
                  color: colors.onPrimaryContainer,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
