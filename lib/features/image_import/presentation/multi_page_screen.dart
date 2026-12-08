import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../../library/data/document_store.dart';
import '../../library/data/page_ocr_layout.dart';
import '../../library/data/saved_document.dart';
import '../../library/presentation/save_document_dialog.dart';
import '../../listening/services/speech_service.dart';
import '../../listening/presentation/reading_preferences.dart';
import '../services/image_picker_service.dart';
import '../services/document_scanner_service.dart';
import '../services/image_rotation_service.dart';
import '../services/text_recognition_service.dart';
import 'image_import_controller.dart';
import 'image_import_screen.dart';
import 'widgets/add_page_source.dart';

class MultiPageScreen extends StatefulWidget {
  const MultiPageScreen({
    super.key,
    required this.files,
    required this.pickerService,
    required this.textRecognitionService,
    required this.rotationService,
    this.scannerService = const DocumentScannerService(),
    this.scannedImages,
    required this.previewImageBuilder,
    this.speechService,
    this.store,
    this.onSavePages,
    this.onSavePagesWithLayouts,
    this.documentTitle,
    this.initialController,
    this.initialCategory,
  });

  final List<XFile> files;
  final ImagePickerService pickerService;
  final TextRecognitionService textRecognitionService;
  final ImageRotationService rotationService;
  final DocumentScannerService scannerService;
  final List<ScannedImage>? scannedImages;
  final PreviewImageBuilder previewImageBuilder;
  final SpeechService? speechService;
  final DocumentStore? store;
  final Future<void> Function(List<String>)? onSavePages;
  final Future<void> Function(List<String>, List<PageOcrLayout?>)?
  onSavePagesWithLayouts;
  final String? documentTitle;
  final ImageImportController? initialController;
  final DocumentCategory? initialCategory;

  @override
  State<MultiPageScreen> createState() => _MultiPageScreenState();
}

class _PageDraft {
  _PageDraft(this.id, this.controller);
  final int id;
  final ImageImportController controller;
}

class _MultiPageScreenState extends State<MultiPageScreen> {
  DocumentStore get _store =>
      widget.store ??
      context
          .getInheritedWidgetOfExactType<ReadingPreferencesScope>()
          ?.preferences
          .store ??
      DocumentStore.instance;
  late final List<_PageDraft> _pages;
  bool _processing = false;
  bool _picking = false;
  bool _saving = false;
  bool _allowPop = false;
  bool _confirmingExit = false;
  int _current = 0;
  int _total = 0;
  String? _error;
  bool _validationStarted = false;
  int _nextId = 0;
  bool get _busy =>
      _processing ||
      _saving ||
      _picking ||
      _pages.any((p) => p.controller.isBusy);

  @override
  void initState() {
    super.initState();
    _pages = [];
    if (widget.initialController case final controller?) {
      final page = _PageDraft(_nextId++, controller.copyForBatch());
      _pages.add(page);
      _validationStarted = page.controller.hasEncounteredEmptyOcr;
      page.controller.addListener(_changed);
    }
    _appendFiles(widget.files, scannedImages: widget.scannedImages);
  }

  void _appendFiles(List<XFile> files, {List<ScannedImage>? scannedImages}) {
    assert(scannedImages == null || scannedImages.length == files.length);
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      final controller = ImageImportController(
        pickerService: widget.pickerService,
        textRecognitionService: widget.textRecognitionService,
        rotationService: widget.rotationService,
        previewImageBuilder: widget.previewImageBuilder,
        initialFile: file,
        initialOwnedImage: scannedImages?[index],
      )..addListener(_changed);
      _pages.add(_PageDraft(_nextId++, controller));
    }
  }

  Future<void> _addPages() async {
    final remaining = maxImagesPerSession - _pages.length;
    if (_busy || remaining <= 0) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final source = await chooseAddPageSource(context);
      if (!mounted || source == null) return;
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
            limit: remaining,
          );
        } else {
          scanned = await widget.scannerService.scan(limit: remaining);
          files = [
            for (final image in scanned?.images ?? <ScannedImage>[])
              XFile(image.path),
          ];
        }
      } catch (error, stack) {
        debugPrint('Sayfalar eklenemedi: $error\n$stack');
        if (mounted) {
          setState(() {
            _error = source == AddPageSource.scanner
                ? 'Belge taranamadı. Fotoğraf çek seçeneğini kullanabilir veya tekrar deneyebilirsin.'
                : 'Görseller eklenemedi. Tekrar deneyebilirsin.';
          });
        }
        return;
      }
      try {
        if (!mounted || files.isEmpty) return;
        if (files.length > remaining) {
          setState(
            () => _error =
                'Bu taslağa en fazla $remaining sayfa daha ekleyebilirsin.',
          );
          return;
        }
        setState(() {
          _appendFiles(files, scannedImages: scanned?.images);
          if (scanned != null && scanned.discardedPages > 0) {
            _error =
                '${scanned.discardedPages} sayfa sınırı aştığı için alınmadı; '
                'ilk ${files.length} sayfa eklendi.';
          }
        });
      } finally {
        if (scanned != null) await scanned.release();
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _changed() {
    if (mounted) {
      setState(_refreshEmptyPages);
    }
  }

  void _refreshEmptyPages() {
    if (_pages.any((page) => page.controller.hasEncounteredEmptyOcr)) {
      _validationStarted = true;
    }
  }

  Set<int> get _emptyIds => _validationStarted
      ? {
          for (final page in _pages)
            if (page.controller.textController.text.trim().isEmpty) page.id,
        }
      : {};

  @override
  void dispose() {
    for (final page in _pages) {
      page.controller.removeListener(_changed);
      page.controller.dispose();
    }
    super.dispose();
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _exit() async {
    if (_saving || _picking || _confirmingExit) return;
    _confirmingExit = true;
    final confirm =
        _pages.isEmpty ||
        await _confirm(
          'Taslaklardan çıkılsın mı?',
          widget.initialController != null
              ? 'Eklenen sayfa taslakları kaybolacak; ilk sayfanın taslağı korunacak.'
              : 'Kaydedilmemiş sayfa taslakları kaybolacak.',
          'Kaydetmeden çık',
        );
    if (!mounted) return;
    _confirmingExit = false;
    if (!confirm) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _remove(_PageDraft page) async {
    if (_busy) return;
    if (page.controller.textController.text.isNotEmpty &&
        !await _confirm(
          'Sayfa kaldırılsın mı?',
          'Bu sayfanın metin taslağı da silinecek.',
          'Sayfayı kaldır',
        )) {
      return;
    }
    if (!mounted || _busy) return;
    setState(() {
      _pages.remove(page);
      _refreshEmptyPages();
    });
    page.controller.removeListener(_changed);
    page.controller.dispose();
  }

  Future<void> _open(_PageDraft page, {bool scrollToValidation = false}) async {
    if (_busy) return;
    final preferences = ReadingPreferencesScope.maybeOf(context);
    var index = _pages.indexOf(page);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) {
          final screen = StatefulBuilder(
            builder: (context, updatePage) {
              final current = _pages[index];
              return ImageImportScreen(
                key: ValueKey(current.id),
                batchController: current.controller,
                batchPageNumber: index + 1,
                batchPageCount: _pages.length,
                onBatchPageChange: (delta) => updatePage(() {
                  scrollToValidation = false;
                  index += delta;
                }),
                scrollToBatchValidation: scrollToValidation,
                batchTextValidated:
                    _validationStarted ||
                    current.controller.textController.text.trim().isEmpty,
                pickerService: widget.pickerService,
                textRecognitionService: widget.textRecognitionService,
                rotationService: widget.rotationService,
                scannerService: widget.scannerService,
                store: _store,
                previewImageBuilder: widget.previewImageBuilder,
                speechService: widget.speechService,
              );
            },
          );
          return preferences == null
              ? screen
              : ReadingPreferencesScope(
                  preferences: preferences,
                  child: screen,
                );
        },
      ),
    );
    if (mounted) setState(_refreshEmptyPages);
  }

  Future<void> _recognizeAll() async {
    if (_busy) return;
    final pending = _pages
        .where(
          (p) =>
              !p.controller.hasRecognizedText &&
              p.controller.textController.text.isEmpty,
        )
        .toList();
    if (pending.isEmpty) {
      setState(() => _error = 'İşlenecek yeni sayfa yok.');
      return;
    }
    setState(() {
      _processing = true;
      _current = 0;
      _total = pending.length;
      _error = null;
    });
    try {
      for (final page in pending) {
        if (!mounted) return;
        setState(() => _current++);
        await page.controller.extractText(
          expectedRevision: page.controller.revision,
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _retry(_PageDraft page) async {
    if (_busy || page.controller.textController.text.isNotEmpty) return;
    await page.controller.extractText(
      expectedRevision: page.controller.revision,
    );
  }

  Future<void> _save() async {
    if (_busy || _pages.isEmpty) return;
    final empty = _pages
        .where((p) => p.controller.textController.text.trim().isEmpty)
        .toList();
    if (empty.isNotEmpty) {
      setState(() {
        _validationStarted = true;
        _error = null;
      });
      await _open(empty.first, scrollToValidation: true);
      return;
    }
    final texts = _pages.map((p) => p.controller.textController.text).toList();
    final ocrLayouts = [
      for (var i = 0; i < _pages.length; i++)
        _pages[i].controller.pageOcrLayoutFor(texts[i]),
    ];
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.onSavePagesWithLayouts case final save?) {
        await save(texts, ocrLayouts);
      } else if (widget.onSavePages case final save?) {
        await save(texts);
      } else {
        final saved = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => SaveDocumentDialog(
            text: texts.first,
            pages: texts,
            pageOcrLayouts: ocrLayouts,
            initialCategory: widget.initialCategory,
            store: _store,
          ),
        );
        if (!mounted || saved != true) return;
      }
      if (!mounted) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.of(context).pop(texts.length);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Sayfalar eklenemedi. Taslaklar korundu; tekrar deneyebilirsin.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _allowPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_exit());
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Sayfa taslakları'),
        leading: BackButton(
          onPressed: _saving ? null : () => unawaited(_exit()),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.documentTitle != null)
              Text(
                widget.documentTitle!,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            OutlinedButton.icon(
              key: const ValueKey('add-draft-pages'),
              onPressed: _busy || _pages.length >= maxImagesPerSession
                  ? null
                  : _addPages,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Sayfa ekle'),
            ),
            if (_pages.length >= maxImagesPerSession)
              Text('$maxImagesPerSession sayfa sınırına ulaştın.'),
            if (_pages.isEmpty)
              const Text('Henüz sayfa yok. Sayfa ekleyebilirsin.'),
            if (_picking)
              Semantics(
                liveRegion: true,
                child: const Text('Görsel seçimi bekleniyor…'),
              ),
            FilledButton.icon(
              onPressed: _busy || _pages.isEmpty ? null : _recognizeAll,
              icon: const Icon(Icons.text_snippet_outlined),
              label: const Text('Tüm sayfalardan metin çıkar'),
            ),
            if (_processing)
              Semantics(
                liveRegion: true,
                child: Text('$_current / $_total işleniyor'),
              ),
            if (_emptyIds.isNotEmpty)
              Semantics(
                liveRegion: true,
                child: Text(
                  'Boş sayfalar: ${[for (var i = 0; i < _pages.length; i++)
                    if (_emptyIds.contains(_pages[i].id)) i + 1].join(', ')}. Metin ekleyin.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            for (var i = 0; i < _pages.length; i++) _pageTile(_pages[i], i),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('save-batch'),
              onPressed: _busy || _pages.isEmpty ? null : _save,
              child: Text(
                _saving ? 'Kaydediliyor…' : '${_pages.length} sayfayı ekle',
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _pageTile(_PageDraft page, int index) {
    final controller = page.controller;
    final image = controller.selection?.image;
    return Card(
      key: ValueKey('draft-${page.id}'),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: _busy ? null : () => _open(page),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    height: 64,
                    child: image == null
                        ? const Icon(Icons.broken_image_outlined)
                        : RotatedBox(
                            quarterTurns: controller.quarterTurns,
                            child: Image(
                              image: ResizeImage.resizeIfNeeded(
                                controller.quarterTurns.isEven
                                    ? (64 *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .round()
                                    : null,
                                controller.quarterTurns.isOdd
                                    ? (64 *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .round()
                                    : null,
                                image,
                              ),
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '${index + 1}. sayfa — Görseli ve metni düzenle',
                    ),
                  ),
                ],
              ),
            ),
            if (_emptyIds.contains(page.id))
              Text(
                'Sayfa metni boş.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (controller.errorMessage != null)
              Text(
                controller.errorMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (controller.infoMessage != null) Text(controller.infoMessage!),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _busy || index == 0
                      ? null
                      : () => setState(() {
                          final p = _pages.removeAt(index);
                          _pages.insert(index - 1, p);
                          _refreshEmptyPages();
                        }),
                  icon: const Icon(Icons.arrow_upward),
                  label: const Text('Yukarı'),
                ),
                TextButton.icon(
                  onPressed: _busy || index == _pages.length - 1
                      ? null
                      : () => setState(() {
                          final p = _pages.removeAt(index);
                          _pages.insert(index + 1, p);
                          _refreshEmptyPages();
                        }),
                  icon: const Icon(Icons.arrow_downward),
                  label: const Text('Aşağı'),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : () => _remove(page),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Kaldır'),
                ),
                if (controller.errorMessage != null ||
                    controller.infoMessage != null)
                  TextButton(
                    onPressed:
                        _busy || controller.textController.text.isNotEmpty
                        ? null
                        : () => _retry(page),
                    child: const Text('Yeniden dene'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
