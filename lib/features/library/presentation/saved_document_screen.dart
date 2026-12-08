import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../theme/app_theme.dart';

import 'package:flutter/rendering.dart';

import '../../listening/presentation/listening_controller.dart';
import '../../listening/presentation/listening_controls.dart';
import '../../listening/presentation/reading_settings_dialog.dart';
import '../../listening/presentation/reading_preferences.dart';
import '../../listening/presentation/reading_page_surface.dart';
import '../../listening/presentation/bookmark_artwork.dart';
import '../../listening/presentation/page_transition.dart';
import '../../listening/presentation/sentence_highlight.dart';
import '../../listening/presentation/sentence_follow.dart';
import '../../listening/services/sentence_splitter.dart';
import '../../listening/services/speech_service.dart';
import '../data/document_page.dart';
import '../data/document_store.dart';
import '../data/page_ocr_layout.dart';
import '../data/reading_position.dart';
import '../data/repeated_header_detector.dart';
import '../data/saved_document.dart';
import 'page_navigation_bar.dart';
import 'page_swipe.dart';
import 'go_to_page_dialog.dart';
import 'header_decision_dialog.dart';

/// Reads and edits one page. Shared title/category are edited separately
/// at content level. Listening and editing lock each other.
class SavedDocumentScreen extends StatefulWidget {
  const SavedDocumentScreen({
    super.key,
    required this.document,
    this.pageId,
    this.pageNumber,
    this.initialSentence,
    this.revealInitialSentence = false,
    this.highlightInitialSentence = false,
    this.store,
    this.speechService,
    this.onUpdated,
    this.capturePageImage,
  });

  final SavedDocument document;

  /// Present when this reader was opened for a specific stored page.
  final int? pageId;
  final int? pageNumber;
  final int? initialSentence;
  final bool revealInitialSentence;
  final bool highlightInitialSentence;

  /// Defaults to [DocumentStore.instance].
  final DocumentStore? store;

  /// An injected service remains owned by its caller.
  final SpeechService? speechService;

  /// Called after the record was updated successfully.
  final VoidCallback? onUpdated;

  @visibleForTesting
  final Future<ui.Image> Function(GlobalKey, double)? capturePageImage;

  @override
  State<SavedDocumentScreen> createState() => _SavedDocumentScreenState();
}

enum _ExitChoice { keepEditing, discard, save }

enum _ExclusionsErrorChoice { retry, readAll }

class _PreviousPage extends StatefulWidget {
  const _PreviousPage({
    required this.text,
    required this.category,
    required this.number,
    required this.offset,
    required this.view,
    required this.alignment,
    required this.style,
  });

  final String text;
  final String category;
  final int? number;
  final double offset;
  final ReadingPageView view;
  final TextAlign alignment;
  final TextStyle? style;

  @override
  State<_PreviousPage> createState() => _PreviousPageState();
}

class _PreviousPageState extends State<_PreviousPage> {
  late final _scroll = ScrollController(initialScrollOffset: widget.offset);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.category, style: Theme.of(context).textTheme.labelLarge),
          if (widget.number != null) ...[
            const SizedBox(height: 8),
            Text('Sayfa ${widget.number}'),
          ],
          const SizedBox(height: 16),
          ReadingPageSurface(
            view: widget.view,
            child: Text(
              widget.text,
              style: widget.style,
              textAlign: widget.alignment,
            ),
          ),
        ],
      ),
    ),
  );
}

class _SentenceBubbleLayout extends SingleChildLayoutDelegate {
  const _SentenceBubbleLayout(this.line);

  final Rect line;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 4.0;
    final left = (line.center.dx - childSize.width / 2).clamp(
      0.0,
      size.width - childSize.width,
    );
    final above = line.top - childSize.height - gap;
    final top = above >= 0 ? above : line.bottom + gap;
    return Offset(left, top.clamp(0.0, size.height - childSize.height));
  }

  @override
  bool shouldRelayout(_SentenceBubbleLayout oldDelegate) =>
      line != oldDelegate.line;
}

class _SavedDocumentScreenState extends State<SavedDocumentScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final ListeningController _listening;
  ReadingPreferences? _preferences;
  ReadingPreferences? _ownedPreferences;
  int _preferencesErrorRevision = 0;
  SpeechService? _ownedSpeechService;

  // Owned here; created once and disposed in dispose().
  final _textController = TextEditingController();
  final _readController = HighlightingTextEditingController(
    neutralReading: true,
  );
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  final _followKey = GlobalKey<SentenceFollowState>();
  final _followTextKey = GlobalKey();
  final _readerBodyKey = GlobalKey();
  final _pageCaptureKey = GlobalKey();
  final _sentenceTapGroup = Object();
  late final _pageAnimation = AnimationController(vsync: this);
  late final _bookmarkAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late final _bookmarkOffset = _bookmarkAnimation
      .drive(CurveTween(curve: Curves.easeIn))
      .drive(Tween<Offset>(begin: Offset.zero, end: const Offset(0, -1)));
  bool _bookmarkRetracting = false;
  bool _selectionStartPending = false;
  bool _readerHasSelection = false;
  Widget? _previousPage;
  ui.Image? _pageSnapshot;
  bool _capturePending = false;
  int _pageTransitionToken = 0;
  bool _pageForward = true;
  PageAnimationEffect _pageEffect = PageAnimationEffect.fade;
  bool _foreground = true;
  int _navigationToken = 0;

  late SavedDocument _saved;

  /// Stored pages in database order; null until loaded or when unavailable.
  final _pageList = ValueNotifier<List<DocumentPage>?>(null);
  List<DocumentPage>? get _pages => _pageList.value;
  set _pages(List<DocumentPage>? value) => _pageList.value = value;
  int? _pageId;
  int? _pageNumber;

  bool _editing = false;
  bool _editingStartPending = false;
  bool _saving = false;
  bool _transitioning = false;
  bool _pageDialogOpen = false;
  bool _managingReadingExclusions = false;
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _otherSnackBars =
      <ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>{};
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _exclusionNotice;
  final _notifiedExclusionCandidates = <String>{};
  bool _readerRouteCurrent = true;
  int _exclusionVisibilityEpoch = 0;
  bool _exitInProgress = false;
  bool _allowPop = false;
  bool _pagesLoading = false;
  bool _pageLoadError = false;
  int? _resumeSentence;
  bool _resumeHighlightVisible = false;
  int? _selectedSentence;
  int? _pendingReadFrom;
  int? _selectedOffset;
  Rect? _selectedLine;
  Size? _readerSize;
  bool _anchorUpdateScheduled = false;
  int _readFromToken = 0;
  int _listeningStartToken = 0;
  bool _listeningStartPending = false;
  int? _tapPointer;
  Offset? _tapOrigin;
  Timer? _tapTimer;
  bool _tapMoved = false;
  bool _positionErrorShown = false;
  ReadingPosition? _bookmark;
  bool _bookmarkReady = false;
  bool _bookmarkBusy = false;

  bool _autoPending = false;
  ListeningStatus _lastStatus = ListeningStatus.idle;

  /// Identifies the current automatic move; cancel, dispose and background
  /// change it so late results are ignored.
  int _autoToken = 0;
  String? _error;

  /// Changes whenever edit mode starts or ends, so an answer to an older
  /// confirmation never applies to a newer edit.
  int _editSession = 0;

  DocumentStore get _store =>
      widget.store ??
      context
          .getInheritedWidgetOfExactType<ReadingPreferencesScope>()
          ?.preferences
          .store ??
      DocumentStore.instance;

  bool get _hasChanges => _textController.text != _saved.text;

  int get _pageIndex => _pages?.indexWhere((page) => page.id == _pageId) ?? -1;

  bool get _hasPageNavigation => _pageIndex >= 0;
  bool get _showVisualBookmark =>
      _bookmarkReady &&
      _bookmark?.pageId == _pageId &&
      _bookmark?.pageText == _saved.text &&
      !_editing &&
      !_exitInProgress &&
      !_listening.isActive &&
      !_autoPending &&
      (!_transitioning || _bookmarkRetracting);

  @override
  void initState() {
    super.initState();
    _saved = widget.document;
    _readController.text = _saved.text;
    _pageId = widget.pageId;
    _pageNumber = widget.pageNumber;
    _resumeSentence = widget.initialSentence;
    if (_pageId != null) {
      unawaited(_loadPages());
      unawaited(_loadBookmark());
    }

    final speechService =
        widget.speechService ?? (_ownedSpeechService = SpeechService());
    _listening = ListeningController(
      speechService: speechService,
      onSentenceStarted: _saveListeningPosition,
    );
    _readController.attachListening(_listening);
    _readController.addListener(_onReaderSelectionChanged);
    _listening.addListener(_onListeningChanged);
    _scrollController.addListener(_scheduleAnchorUpdate);

    final initialSentences = splitSentences(_saved.text);
    if (widget.highlightInitialSentence &&
        _resumeSentence != null &&
        _resumeSentence! >= 0 &&
        _resumeSentence! < initialSentences.length) {
      _resumeHighlightVisible = true;
      _readController.selectSentence(initialSentences[_resumeSentence!]);
    }

    WidgetsBinding.instance.addObserver(this);
    if (widget.revealInitialSentence && _resumeSentence != null) {
      final initialSentence = _resumeSentence!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealPosition(initialSentence);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final routeCurrent = ModalRoute.of(context)?.isCurrent == true;
    if (_readerRouteCurrent && !routeCurrent) _exclusionVisibilityEpoch++;
    _readerRouteCurrent = routeCurrent;
    final notice = _exclusionNotice;
    if (notice != null && !routeCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_exclusionNotice, notice)) {
          _dismissExclusionNotice();
        }
      });
    }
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
    } else {
      unawaited(preferences.load());
    }
  }

  void _onPreferencesChanged() {
    final preferences = _preferences!;
    if (preferences.ready && _listening.speed != preferences.speed) {
      unawaited(_listening.setSpeed(preferences.speed));
    }

    if (!preferences.autoNextPage && _autoPending) _cancelAutoAdvance();
    _scheduleAnchorUpdate();
    if (mounted) setState(() {});
    if (_preferencesErrorRevision != preferences.errorRevision) {
      _preferencesErrorRevision = preferences.errorRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showPreferencesError();
      });
    }
  }

  void _onReaderSelectionChanged() {
    final selection = _readController.selection;
    final selected = selection.isValid && !selection.isCollapsed;
    if (_readerHasSelection == selected) return;
    _readerHasSelection = selected;
    if (mounted) setState(() {});
  }

  void _showPreferencesError() {
    final preferences = _preferences;
    if (!mounted ||
        preferences == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        !preferences.claimError(preferences.errorRevision)) {
      return;
    }
    _showMessage(preferences.errorMessage!);
  }

  Future<void> _openReadingSettings() async {
    if (_editing) FocusManager.instance.primaryFocus?.unfocus();
    await showReadingSettings(
      context,
      preferences: _preferences!,
      pageChanges: _pageList,
      showAutoNextPage: () => _hasPageNavigation && _pages!.length > 1,
      appearanceOnly: _editing,
      showPageAnimation: !_editing,
    );
    if (mounted) _showPreferencesError();
  }

  @override
  void dispose() {
    _autoToken++;
    _navigationToken++;
    _pageTransitionToken++;
    _pageSnapshot?.dispose();
    _readFromToken++;
    _listeningStartToken++;
    _tapTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _listening.removeListener(_onListeningChanged);
    _preferences?.removeListener(_onPreferencesChanged);
    _ownedPreferences?.dispose();
    _readController.removeListener(_onReaderSelectionChanged);
    _readController.dispose();
    _listening.dispose();
    _ownedSpeechService?.dispose();
    _textController.dispose();
    _scrollController.removeListener(_scheduleAnchorUpdate);
    _scrollController.dispose();
    _pageList.dispose();
    _pageAnimation.dispose();
    _bookmarkAnimation.dispose();
    super.dispose();
  }

  Future<void> _loadPages() async {
    if (_pagesLoading) return;
    final pageId = _pageId;
    setState(() => _pagesLoading = true);
    try {
      final pages = await _store.pages(_saved.id);
      if (!mounted || pageId != _pageId) return;
      setState(() {
        _pages = pages;
        _pageLoadError = false;
      });
    } catch (_) {
      if (mounted && pageId == _pageId) {
        setState(() => _pageLoadError = true);
      }
    } finally {
      if (mounted) setState(() => _pagesLoading = false);
    }
  }

  Future<void> _loadBookmark() async {
    if (_bookmarkBusy) return;
    setState(() => _bookmarkBusy = true);
    try {
      final bookmark = await _store.bookmark(_saved.id);
      if (mounted) {
        setState(() {
          _bookmark = bookmark;
          _bookmarkReady = true;
        });
      }
    } catch (_) {
      if (mounted) {
        _showMessage('Ayraç yüklenemedi. Tekrar deneyebilirsin.');
      }
    } finally {
      if (mounted) setState(() => _bookmarkBusy = false);
    }
  }

  void _revealPosition(int index) {
    final sentences = splitSentences(_saved.text);
    if (index >= 0 && index < sentences.length) {
      _followKey.currentState?.revealSentence(sentences[index]);
    }
  }

  Future<void> _putBookmark() async {
    if (_bookmarkBusy ||
        _transitioning ||
        _editing ||
        _saving ||
        _exitInProgress ||
        _pageId == null) {
      return;
    }
    setState(() => _bookmarkBusy = true);
    try {
      final current = await _store.bookmark(_saved.id);
      if (!mounted) return;
      final pageId = _pageId!;
      final text = _saved.text;
      final active = _listening.sentenceForText(text);
      final automatic = active == null && _resumeSentence == null
          ? await _store.readingPosition(_saved.id)
          : null;
      if (!mounted) return;
      final index = active != null
          ? _listening.currentSentence - 1
          : _resumeSentence ??
                (automatic?.pageId == pageId && automatic?.pageText == text
                    ? automatic!.sentenceIndex
                    : 0);
      final sentences = splitSentences(text);
      final safeIndex = index >= 0 && index < sentences.length ? index : 0;
      final same =
          current?.pageId == pageId &&
          current?.pageText == text &&
          current?.sentenceIndex == safeIndex;
      if (same) {
        setState(() => _bookmark = current);
        _showMessage('Ayraç zaten bu konumda.');
        return;
      }
      if (current != null) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Ayraç taşınsın mı?'),
            content: const Text('Mevcut ayraç bu konuma taşınacak.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Taşı'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      await _store.saveBookmark(
        documentId: _saved.id,
        pageId: pageId,
        sentenceIndex: safeIndex,
        pageText: text,
      );
      if (!mounted) return;
      setState(
        () => _bookmark = ReadingPosition(
          pageId: pageId,
          sentenceIndex: safeIndex,
          pageText: text,
        ),
      );
      _showMessage(
        current == null
            ? 'Ayraç buraya konuldu. Okumaya devam etsen de burada kalır.'
            : 'Ayraç taşındı.',
      );
    } catch (_) {
      if (mounted) _showMessage('Ayraç kaydedilemedi. Tekrar deneyebilirsin.');
    } finally {
      if (mounted) setState(() => _bookmarkBusy = false);
    }
  }

  Future<void> _removeBookmark() async {
    if (_bookmarkBusy || _transitioning) return;
    setState(() => _bookmarkBusy = true);
    try {
      await _store.removeBookmark(_saved.id);
      if (!mounted) return;
      setState(() => _bookmark = null);
      _showMessage('Ayraç kaldırıldı.');
    } catch (_) {
      if (mounted) _showMessage('Ayraç kaldırılamadı. Tekrar deneyebilirsin.');
    } finally {
      if (mounted) setState(() => _bookmarkBusy = false);
    }
  }

  Future<void> _goToBookmark() async {
    if (_bookmarkBusy ||
        _transitioning ||
        _editing ||
        _saving ||
        _exitInProgress ||
        _listening.status == ListeningStatus.stopping) {
      return;
    }
    setState(() {
      _bookmarkBusy = true;
      _transitioning = true;
    });
    final token = _navigationToken;
    try {
      if (_listening.isActive) {
        await _listening.stop();
        if (!mounted || token != _navigationToken) return;
        if (_listening.status == ListeningStatus.failed) {
          _showMessage(_listening.message ?? 'Okuma durdurulamadı.');
          return;
        }
      }
      final bookmark = await _store.bookmark(_saved.id);
      final pages = await _store.pages(_saved.id);
      if (!mounted || !_foreground || token != _navigationToken) return;
      final index = pages.indexWhere(
        (page) =>
            page.id == bookmark?.pageId && page.text == bookmark?.pageText,
      );
      if (bookmark == null || index < 0) {
        setState(() => _bookmark = null);
        _showMessage('Ayraç bulunamadı.');
        return;
      }
      final currentIndex = pages.indexWhere((page) => page.id == _pageId);
      final completed = await _transitionToPage(
        pages,
        index,
        index > currentIndex,
        alsoSet: () {
          _bookmark = bookmark;
          _resumeSentence = bookmark.sentenceIndex;
        },
      );
      if (!completed || !mounted || !_foreground || token != _navigationToken) {
        return;
      }
      _revealPosition(bookmark.sentenceIndex);
    } catch (_) {
      if (mounted) _showMessage('Ayraç açılamadı. Tekrar deneyebilirsin.');
    } finally {
      if (mounted) {
        setState(() {
          _bookmarkBusy = false;
          _transitioning = false;
        });
      }
    }
  }

  void _showScreenSnackBar(SnackBar snackBar, {bool replaceCurrent = false}) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    _dismissExclusionNotice();
    if (replaceCurrent) messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(snackBar);
    _otherSnackBars.add(controller);
    unawaited(
      controller.closed.then((_) {
        _otherSnackBars.remove(controller);
      }),
    );
  }

  void _showMessage(String message) => _showScreenSnackBar(
    SnackBar(content: Text(message)),
    replaceCurrent: true,
  );

  bool _isExclusionNoticePage(int? pageId, String text) =>
      mounted &&
      _foreground &&
      !_exitInProgress &&
      !_editing &&
      _pageId == pageId &&
      _saved.text == text &&
      ModalRoute.of(context)?.isCurrent == true;

  void _dismissExclusionNotice() {
    if (_exclusionNotice == null) return;
    _exclusionNotice = null;
    _messengerKey.currentState?.removeCurrentSnackBar();
  }

  void _notifyExclusionCandidates(Set<String> keys) {
    final pageId = _pageId;
    final text = _saved.text;
    final messenger = _messengerKey.currentState;
    if (keys.difference(_notifiedExclusionCandidates).isEmpty ||
        _exclusionNotice != null ||
        _otherSnackBars.isNotEmpty ||
        messenger == null ||
        !_isExclusionNoticePage(pageId, text)) {
      return;
    }
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
    controller;
    controller = messenger.showSnackBar(
      SnackBar(
        content: const Text('Atlanabilecek öğeler bulundu'),
        action: SnackBarAction(
          label: 'İncele',
          onPressed: () {
            if (!identical(_exclusionNotice, controller)) return;
            _exclusionNotice = null;
            if (!_isExclusionNoticePage(pageId, text)) return;
            unawaited(_manageReadingExclusions(notifiedKeys: keys));
          },
        ),
      ),
    );
    _exclusionNotice = controller;
    unawaited(
      controller.closed.then((reason) {
        if (!identical(_exclusionNotice, controller)) return;
        _exclusionNotice = null;
        if (reason == SnackBarClosedReason.timeout &&
            _isExclusionNoticePage(pageId, text)) {
          _notifiedExclusionCandidates.addAll(keys);
        }
      }),
    );
  }

  Future<void> _manageReadingExclusions({Set<String>? notifiedKeys}) async {
    if (_managingReadingExclusions ||
        _listeningStartPending ||
        _exitInProgress ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final pageId = _pageId;
    final text = _saved.text;
    final visibilityEpoch = _exclusionVisibilityEpoch;
    setState(() => _managingReadingExclusions = true);
    try {
      final pages = await _store.pages(_saved.id);
      if (!_isExclusionNoticePage(pageId, text) ||
          visibilityEpoch != _exclusionVisibilityEpoch) {
        return;
      }
      final saved = await _store.headerDecisions(_saved.id);
      if (!_isExclusionNoticePage(pageId, text) ||
          visibilityEpoch != _exclusionVisibilityEpoch) {
        return;
      }
      final analysis = analyzeRepeatedHeaders(
        pages: pages,
        savedDecisions: saved,
      );
      if (notifiedKeys != null) {
        _notifiedExclusionCandidates.addAll(notifiedKeys);
      }
      if (!mounted) return;
      final decisions = await showDialog<List<HeaderDecision>>(
        context: context,
        builder: (_) => HeaderDecisionDialog(
          candidates: analysis.candidates,
          decisions: analysis.decisions,
          showUnverified: true,
        ),
      );
      if (!_isExclusionNoticePage(pageId, text) || decisions == null) return;
      await _store.saveHeaderDecisions(
        documentId: _saved.id,
        decisions: decisions,
      );
      if (!_isExclusionNoticePage(pageId, text)) return;
      _showMessage(
        'Seçimler kaydedildi. Sonraki okuma başlatıldığında uygulanacak.',
      );
    } catch (_) {
      if (_isExclusionNoticePage(pageId, text)) {
        _showMessage(
          'Sesli okuma seçimleri işlenemedi. Tekrar deneyebilirsin.',
        );
      }
    } finally {
      if (mounted) setState(() => _managingReadingExclusions = false);
    }
  }

  /// Moves by a relative offset or a 1-based number in stored order.
  Future<void> _navigate({int? delta, int? pageNumber}) async {
    assert((delta == null) != (pageNumber == null));
    if (_bookmarkBusy ||
        _transitioning ||
        _saving ||
        _exitInProgress ||
        _listening.status == ListeningStatus.stopping) {
      return;
    }
    if (_listeningStartPending) _cancelPendingListeningStart();
    setState(() => _transitioning = true);
    final session = _editSession;
    final token = _navigationToken;

    try {
      if (_editing && _hasChanges) {
        final choice = await _confirmChanges(
          content:
              'Sayfayı değiştirmeden önce değişiklikleri kaydetmek '
              'ister misin?',
          discardLabel: 'Kaydetmeden geç',
          saveLabel: 'Kaydet ve geç',
        );
        if (!mounted || session != _editSession || token != _navigationToken) {
          return;
        }
        if (choice == null || choice == _ExitChoice.keepEditing) return;
        if (choice == _ExitChoice.save) {
          final saved = await _persist();
          if (!saved || !mounted) return;
        }
      }

      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.isActive) {
        await _listening.stop();
        if (!mounted || token != _navigationToken) return;
        if (_listening.status == ListeningStatus.failed) {
          _showMessage(_listening.message ?? 'Okuma durdurulamadı.');
          return;
        }
      }

      final pages = await _store.pages(_saved.id);
      if (!mounted || !_foreground || token != _navigationToken) return;
      final index = pages.indexWhere((page) => page.id == _pageId);
      if (index < 0) {
        _showMessage('Bu sayfa bulunamadı. Sayfa değiştirilemedi.');
        return;
      }
      final targetIndex = pageNumber == null ? index + delta! : pageNumber - 1;
      if (targetIndex < 0 || targetIndex >= pages.length) {
        setState(() => _pages = pages);
        if (pageNumber != null) {
          _showMessage('Bu sayfa bulunamadı. Sayfa değiştirilemedi.');
        }
        return;
      }
      await _transitionToPage(pages, targetIndex, targetIndex > index);
    } catch (_) {
      if (mounted) {
        _showMessage('Sayfa açılamadı. Mevcut sayfa korundu.');
      }
    } finally {
      if (mounted) setState(() => _transitioning = false);
    }
  }

  Future<bool> _transitionToPage(
    List<DocumentPage> pages,
    int index,
    bool forward, {
    VoidCallback? alsoSet,
  }) async {
    if (pages[index].id == _pageId ||
        !_preferences!.pageAnimationEnabled ||
        MediaQuery.disableAnimationsOf(context)) {
      _applyPage(pages, index, alsoSet: alsoSet);
      return true;
    }
    final effect = _preferences!.pageAnimationEffect;
    final token = ++_pageTransitionToken;
    ui.Image? snapshot;
    if (effect == PageAnimationEffect.turn) {
      _capturePending = true;
      try {
        snapshot = await (widget.capturePageImage ?? capturePage)(
          _pageCaptureKey,
          MediaQuery.devicePixelRatioOf(context),
        );
      } catch (error, stack) {
        if (mounted && token == _pageTransitionToken) {
          debugPrint('Sayfa görüntüsü alınamadı: $error\n$stack');
        }
      }
      if (!mounted || token != _pageTransitionToken || !_foreground) {
        snapshot?.dispose();
        return false;
      }
      _capturePending = false;
      if (snapshot == null ||
          !_preferences!.pageAnimationEnabled ||
          MediaQuery.disableAnimationsOf(context)) {
        snapshot?.dispose();
        _applyPage(pages, index, alsoSet: alsoSet);
        return true;
      }
    }
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.bodyLarge;
    final oldPage = _PreviousPage(
      text: _saved.text,
      category: _saved.category.label,
      number: _pageNumber,
      offset: _scrollController.hasClients ? _scrollController.offset : 0,
      view: _preferences!.pageView,
      alignment: _preferences!.textAlignment.textAlign,
      style: baseStyle?.copyWith(
        color: _preferences!.pageView == ReadingPageView.book
            ? ReadingColors.of(context).bookText
            : null,
        fontSize:
            (baseStyle.fontSize ?? 16) * _preferences!.textSize.multiplier,
        height: readingLineHeight(baseStyle, _preferences!.lineSpacing),
      ),
    );
    setState(() {
      _previousPage = oldPage;
      _pageSnapshot = snapshot;
      _pageForward = forward;
      _pageEffect = effect;
    });
    _applyPage(pages, index, alsoSet: alsoSet);
    _pageAnimation.duration = pageTransitionDuration(effect);
    try {
      await _pageAnimation.forward(from: 0).orCancel;
    } on TickerCanceled {
      return false;
    } finally {
      if (mounted && identical(_previousPage, oldPage)) {
        setState(() {
          _previousPage = null;
          _pageSnapshot = null;
        });
        snapshot?.dispose();
      }
    }
    return true;
  }

  void _stopPageAnimation() {
    _pageTransitionToken++;
    _capturePending = false;
    if (_previousPage == null) return;
    _pageAnimation.stop(canceled: true);
    final snapshot = _pageSnapshot;
    if (mounted) {
      setState(() {
        _previousPage = null;
        _pageSnapshot = null;
      });
    }
    snapshot?.dispose();
  }

  /// Shows the page at [index] of [pages] and scrolls its text to the top.
  /// Does not touch the database.
  void _applyPage(
    List<DocumentPage> pages,
    int index, {
    VoidCallback? alsoSet,
  }) {
    final target = pages[index];
    if (target.id != _pageId) {
      _exclusionVisibilityEpoch++;
      _dismissExclusionNotice();
    }
    _readFromToken++;
    _listeningStartToken++;
    _followKey.currentState?.cancelReveal();
    _clearSentenceSelection();
    _readController.text = target.text;
    setState(() {
      _pages = pages;
      _pageLoadError = false;
      _pageId = target.id;
      _pageNumber = index + 1;
      _resumeSentence = null;
      _listeningStartPending = false;
      _saved = SavedDocument(
        id: _saved.id,
        title: _saved.title,
        category: _saved.category,
        text: target.text,
        createdAt: _saved.createdAt,
      );
      _editing = false;
      _error = null;
      _editSession++;
      alsoSet?.call();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  void _onListeningChanged() {
    final status = _listening.status;
    if (status == ListeningStatus.failed &&
        _lastStatus != ListeningStatus.failed &&
        _listening.message != null &&
        mounted) {
      _showMessage(_listening.message!);
    }
    final finishedNow =
        status == ListeningStatus.completed &&
        _lastStatus != ListeningStatus.completed;
    if (finishedNow ||
        (status == ListeningStatus.idle &&
            _lastStatus == ListeningStatus.stopping)) {
      _resumeSentence = null;
    }
    _lastStatus = status;
    if (status == ListeningStatus.failed || status == ListeningStatus.idle) {
      _pendingReadFrom = null;
    }
    if (finishedNow && _pageId != null) {
      unawaited(_recordCompletion(_pageId!));
    }
    // Only a natural end of the last sentence reaches `completed`; stop,
    // pause, errors and jumps end in other states.
    if (finishedNow &&
        (_preferences?.autoNextPage ?? false) &&
        !_editing &&
        !_saving &&
        !_transitioning &&
        !_exitInProgress) {
      unawaited(_advanceToNextPage());
    }
  }

  void _saveListeningPosition(int sentenceIndex) {
    if (_resumeSentence != null) _resumeSentence = sentenceIndex;
    if (_resumeHighlightVisible && mounted) {
      setState(() => _resumeHighlightVisible = false);
      _readController.selectSentence(null);
    }
    if (_pendingReadFrom == sentenceIndex) {
      _pendingReadFrom = null;
      if (mounted && _selectedSentence == sentenceIndex) {
        setState(_clearSentenceSelection);
      }
    }
    final pageId = _pageId;
    if (pageId == null) return;
    unawaited(_savePosition(pageId, sentenceIndex, _saved.text));
  }

  Future<void> _savePosition(int pageId, int index, String text) async {
    try {
      await _store.saveReadingPosition(
        documentId: _saved.id,
        pageId: pageId,
        sentenceIndex: index,
        pageText: text,
      );
    } catch (_) {
      _showPositionError();
    }
  }

  Future<void> _recordCompletion(int pageId) async {
    try {
      await _store.completeReadingPage(documentId: _saved.id, pageId: pageId);
    } catch (_) {
      _showPositionError();
    }
  }

  void _showPositionError() {
    if (!mounted || _positionErrorShown) return;
    _positionErrorShown = true;
    _showMessage('Okuma konumu kaydedilemedi. Okumaya devam edebilirsin.');
  }

  /// Cancels a pending automatic move. A late result of the cancelled move
  /// compares its token and does nothing.
  void _cancelAutoAdvance() {
    _autoToken++;
    if (_autoPending) _stopPageAnimation();
    if (_autoPending && mounted) {
      setState(() {
        _autoPending = false;
        _transitioning = false;
      });
    }
  }

  /// Opens the next stored page and reads it from its first sentence after the
  /// previous page was read to its end.
  Future<void> _advanceToNextPage() async {
    final current = _pageIndex;
    // No page list (or already the last page): the session simply ends.
    if (current < 0 || current >= _pages!.length - 1) return;

    final token = ++_autoToken;
    setState(() {
      _autoPending = true;
      _transitioning = true;
    });

    bool stale() => !mounted || token != _autoToken;

    try {
      final pages = await _store.pages(_saved.id);
      if (stale()) return;
      final index = pages.indexWhere((page) => page.id == _pageId);
      if (index < 0) {
        _showMessage('Bu sayfa bulunamadı. Otomatik devam durdu.');
        return;
      }
      if (index >= pages.length - 1) {
        setState(() => _pages = pages);
        return;
      }

      final nextPage = pages[index + 1];
      final text = nextPage.text;
      final readable = text.trim().isNotEmpty;
      HeaderAnalysis? headerAnalysis;
      while (!stale()) {
        try {
          final decisions = await _store.headerDecisions(_saved.id);
          if (stale()) return;
          headerAnalysis = analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: decisions,
          );
          break;
        } catch (_) {
          if (stale()) return;
          final choice = await _askExclusionsError();
          if (stale() || choice == null) return;
          if (choice == _ExclusionsErrorChoice.retry) continue;
          break;
        }
      }
      if (stale()) return;
      final completed = await _transitionToPage(pages, index + 1, true);
      if (!completed || stale()) return;
      setState(() {
        _autoPending = false;
        _transitioning = false;
      });
      if (readable) {
        unawaited(
          _listening.start(
            text,
            excludedRanges:
                headerAnalysis?.excludedRanges(nextPage.id) ?? const [],
          ),
        );
      } else {
        _showMessage('Bu sayfa boş olduğu için otomatik okuma durdu.');
      }
    } catch (_) {
      if (!stale()) {
        _showMessage('Sonraki sayfa açılamadı. Otomatik okuma durdu.');
      }
    } finally {
      if (!stale() && _autoPending) {
        setState(() {
          _autoPending = false;
          _transitioning = false;
        });
      }
    }
  }

  Widget? _buildPageNavigation({bool compact = false}) {
    if (!_hasPageNavigation) return null;
    final index = _pageIndex;
    final total = _pages!.length;
    final blocked =
        _bookmarkBusy ||
        _transitioning ||
        _saving ||
        _exitInProgress ||
        _listening.status == ListeningStatus.stopping;
    return PageNavigationBar(
      current: index + 1,
      total: total,
      compact: compact,
      onPrevious: blocked || index == 0 ? null : () => _navigate(delta: -1),
      onNext: blocked || index == total - 1 ? null : () => _navigate(delta: 1),
      onGoToPage: blocked || _pageDialogOpen ? null : _showGoToPage,
    );
  }

  Future<void> _showGoToPage() async {
    if (_bookmarkBusy ||
        _pageDialogOpen ||
        _transitioning ||
        _saving ||
        _exitInProgress ||
        _listening.status == ListeningStatus.stopping ||
        !_hasPageNavigation ||
        _pages!.length <= 1) {
      return;
    }
    _pageDialogOpen = true;
    int? number;
    try {
      number = await showDialog<int>(
        context: context,
        builder: (_) => GoToPageDialog(total: _pages!.length),
      );
    } finally {
      _pageDialogOpen = false;
    }
    if (!mounted || number == null || number == _pageIndex + 1) return;
    await _navigate(pageNumber: number);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _foreground = true;
    // Temporary inactive states, such as system dialogs, do not stop reading.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _navigationToken++;
      _readFromToken++;
      _listeningStartToken++;
      if (_selectionStartPending || _listeningStartPending) {
        setState(() {
          _listeningStartPending = false;
          _selectionStartPending = false;
          _transitioning = false;
        });
      }
      _cancelBookmarkRetraction();
      _cancelAutoAdvance();
      _stopPageAnimation();
      _listening.stop();
    }
  }

  Future<void> _startListening() async {
    if (_listeningStartPending) {
      _cancelPendingListeningStart();
      return;
    }
    if (_managingReadingExclusions ||
        _bookmarkBusy ||
        _editing ||
        _saving ||
        _transitioning ||
        _listening.isActive ||
        !(_preferences?.ready ?? false)) {
      return;
    }

    final initialSentence = _resumeSentence ?? 0;
    final requestToken = ++_listeningStartToken;
    final pageId = _pageId;
    final text = _saved.text;
    setState(() => _listeningStartPending = true);
    if (!_showVisualBookmark || MediaQuery.disableAnimationsOf(context)) {
      await _beginListening(
        initialSentence,
        requestToken: requestToken,
        pageId: pageId,
        text: text,
      );
      return;
    }
    final token = ++_readFromToken;
    setState(() => _transitioning = true);
    unawaited(
      _startAfterRetraction(token, requestToken, pageId, text, initialSentence),
    );
  }

  void _stopCompactListening() {
    if (_autoPending) {
      _cancelAutoAdvance();
    } else if (_listeningStartPending) {
      _cancelPendingListeningStart();
    } else if (_bookmarkRetracting) {
      _cancelBookmarkRetraction();
    } else if (_listening.canStop) {
      unawaited(_listening.stop());
    }
  }

  Future<void> _startAfterRetraction(
    int token,
    int requestToken,
    int? pageId,
    String text,
    int initialSentence,
  ) async {
    try {
      if (!await _retractBookmark() ||
          !_isCurrentListeningStart(requestToken, pageId, text) ||
          !_foreground ||
          token != _readFromToken ||
          _pageId != pageId ||
          _saved.text != text) {
        return;
      }
      await _beginListening(
        initialSentence,
        requestToken: requestToken,
        pageId: pageId,
        text: text,
      );
    } finally {
      if (mounted && token == _readFromToken) {
        _bookmarkAnimation.reset();
        setState(() {
          _bookmarkRetracting = false;
          _transitioning = false;
        });
      }
      _clearListeningStartPending(requestToken);
    }
  }

  Future<bool> _retractBookmark() async {
    if (MediaQuery.disableAnimationsOf(context)) return true;
    setState(() => _bookmarkRetracting = true);
    try {
      await _bookmarkAnimation.forward(from: 0).orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  void _cancelBookmarkRetraction() {
    if (!_bookmarkRetracting) return;
    _readFromToken++;
    _listeningStartToken++;
    _bookmarkAnimation.stop(canceled: true);
    _bookmarkAnimation.reset();
    if (mounted) {
      setState(() {
        _listeningStartPending = false;
        _bookmarkRetracting = false;
        _selectionStartPending = false;
        _transitioning = false;
      });
    }
  }

  Future<void> _beginListening(
    int initialSentence, {
    required int requestToken,
    required int? pageId,
    required String text,
  }) async {
    var visibilityEpoch = _exclusionVisibilityEpoch;
    try {
      while (_isCurrentListeningStart(requestToken, pageId, text)) {
        List<SentenceSpan> excludedRanges;
        var unreviewedKeys = <String>{};
        try {
          final cachedPages = _pages;
          final currentPageIsCached =
              cachedPages?.any(
                (page) => page.id == pageId && page.text == text,
              ) ??
              false;
          final pages = currentPageIsCached
              ? cachedPages!
              : await _store.pages(_saved.id);
          if (!_isCurrentListeningStart(requestToken, pageId, text) ||
              visibilityEpoch != _exclusionVisibilityEpoch) {
            return;
          }
          final savedDecisions = await _store.headerDecisions(_saved.id);
          if (!_isCurrentListeningStart(requestToken, pageId, text) ||
              visibilityEpoch != _exclusionVisibilityEpoch) {
            return;
          }
          final analysis = analyzeRepeatedHeaders(
            pages: pages,
            savedDecisions: savedDecisions,
          );
          final savedByKey = {
            for (final decision in savedDecisions) decision.key: decision,
          };
          for (final candidate in analysis.candidates) {
            final group = savedByKey[candidate.decision.key];
            if (candidate.decision.kind != 'page_number') {
              if (group == null) unreviewedKeys.add(candidate.decision.key);
            } else {
              for (final occurrence in candidate.occurrences) {
                final key = pageNumberItemKey(occurrence);
                if (!savedByKey.containsKey(key) &&
                    !(group?.excluded ?? false)) {
                  unreviewedKeys.add(key);
                }
              }
            }
          }
          DocumentPage? currentPage;
          for (final page in pages) {
            if (page.id == pageId && page.text == text) {
              currentPage = page;
              break;
            }
          }
          if (pageId != null && currentPage == null) {
            throw StateError(
              'The current page does not match the stored text.',
            );
          }
          excludedRanges = currentPage == null
              ? const []
              : analysis.excludedRanges(currentPage.id);
        } catch (_) {
          unreviewedKeys = {};
          if (!mounted ||
              !_isCurrentListeningStart(requestToken, pageId, text) ||
              visibilityEpoch != _exclusionVisibilityEpoch) {
            return;
          }
          final choice = await _askExclusionsError();
          if (!_isCurrentListeningStart(requestToken, pageId, text) ||
              choice == null) {
            return;
          }
          if (choice == _ExclusionsErrorChoice.retry) {
            visibilityEpoch = _exclusionVisibilityEpoch;
            continue;
          }
          excludedRanges = const [];
        }
        if (!_isCurrentListeningStart(requestToken, pageId, text)) return;
        _followKey.currentState?.newSession();
        unawaited(
          _listening.start(
            text,
            initialSentence: initialSentence,
            excludedRanges: excludedRanges,
          ),
        );
        if (unreviewedKeys.isNotEmpty) {
          _notifyExclusionCandidates(unreviewedKeys);
        }
        return;
      }
    } finally {
      _clearListeningStartPending(requestToken);
    }
  }

  Future<_ExclusionsErrorChoice?> _askExclusionsError() =>
      showDialog<_ExclusionsErrorChoice>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Sesli okuma seçimleri denetlenemedi'),
          content: const Text(
            'Atlanacaklar uygulanamadı. Tekrar deneyebilir veya bu '
            'okumada tüm metni okuyabilirsin. Kayıtlı seçimler değişmez.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Vazgeç'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExclusionsErrorChoice.retry),
              child: const Text('Tekrar dene'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext)
                      .pop(_ExclusionsErrorChoice.readAll),
              child: const Text('Tüm metni oku'),
            ),
          ],
        ),
      );

  bool _isCurrentListeningStart(int requestToken, int? pageId, String text) =>
      mounted &&
      _foreground &&
      requestToken == _listeningStartToken &&
      _pageId == pageId &&
      _saved.text == text &&
      !_editing &&
      !_exitInProgress &&
      ModalRoute.of(context)?.isCurrent == true;

  void _clearListeningStartPending(int requestToken) {
    if (!mounted || requestToken != _listeningStartToken) return;
    if (_listeningStartPending) {
      setState(() => _listeningStartPending = false);
    }
  }

  void _cancelPendingListeningStart() {
    _listeningStartToken++;
    _readFromToken++;
    if (_bookmarkRetracting) {
      _bookmarkAnimation.stop(canceled: true);
      _bookmarkAnimation.reset();
    }
    if (!mounted) return;
    setState(() {
      _listeningStartPending = false;
      _bookmarkRetracting = false;
      _selectionStartPending = false;
      _transitioning = false;
    });
  }

  void _clearSentenceSelection() {
    _tapPointer = null;
    _tapOrigin = null;
    _tapTimer?.cancel();
    _selectedSentence = null;
    _selectedOffset = null;
    _selectedLine = null;
    _resumeHighlightVisible = false;
    _readController.selectSentence(null);
  }

  void _dismissSentenceSelection() {
    if ((_selectedSentence != null || _resumeHighlightVisible) && mounted) {
      setState(_clearSentenceSelection);
    }
  }

  RenderEditable? _readerEditable() {
    RenderEditable? editable;
    void visit(Element element) {
      if (editable != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        editable = (element.state as EditableTextState).renderEditable;
        return;
      }
      element.visitChildren(visit);
    }

    _followTextKey.currentContext?.visitChildElements(visit);
    return editable;
  }

  void _scheduleAnchorUpdate() {
    if (_selectedOffset == null || _anchorUpdateScheduled) return;
    _anchorUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorUpdateScheduled = false;
      if (!mounted || _selectedOffset == null) return;
      final render = _readerEditable();
      final body = _readerBodyKey.currentContext?.findRenderObject();
      final offset = _selectedOffset!;
      if (render == null ||
          !render.attached ||
          body is! RenderBox ||
          !body.attached ||
          offset >= _saved.text.length) {
        return;
      }
      var end = offset + 1;
      final unit = _saved.text.codeUnitAt(offset);
      if (unit >= 0xD800 && unit <= 0xDBFF && end < _saved.text.length) end++;
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: end),
      );
      if (boxes.isEmpty) return;
      final box = boxes.first.toRect();
      final line = Rect.fromPoints(
        body.globalToLocal(render.localToGlobal(box.topLeft)),
        body.globalToLocal(render.localToGlobal(box.bottomRight)),
      );
      if (line.bottom <= 0 || line.top >= body.size.height) {
        _dismissSentenceSelection();
      } else if (_selectedLine != line) {
        setState(() => _selectedLine = line);
      }
    });
  }

  void _onTextPointerDown(PointerDownEvent event) {
    if (_tapPointer != null || event.buttons != kPrimaryButton) {
      _tapMoved = true;
      return;
    }
    _tapPointer = event.pointer;
    _tapOrigin = event.position;
    _tapMoved = false;
    _tapTimer?.cancel();
    _tapTimer = Timer(kLongPressTimeout, () {
      _tapMoved = true;
      _dismissSentenceSelection();
    });
  }

  void _onTextPointerMove(PointerMoveEvent event) {
    if (event.pointer == _tapPointer &&
        (event.position - _tapOrigin!).distance > kTouchSlop) {
      _tapMoved = true;
      _dismissSentenceSelection();
    }
  }

  void _onTextPointerUp(PointerUpEvent event) {
    if (event.pointer != _tapPointer) return;
    final isTap = !_tapMoved;
    _tapTimer?.cancel();
    _tapPointer = null;
    _tapOrigin = null;
    if (isTap) _selectSentenceAt(event.position);
  }

  void _onTextPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _tapPointer) {
      _tapPointer = null;
      _tapOrigin = null;
      _tapTimer?.cancel();
    }
  }

  void _selectSentenceAt(Offset globalPosition) {
    if (_editing || _transitioning || _saving || _exitInProgress) return;
    final render = _readerEditable();
    if (render == null || !render.attached) return;
    final text = _saved.text;
    final position = render.getPositionForPoint(globalPosition).offset;
    final local = render.globalToLocal(globalPosition);
    int? hit;
    Rect? hitBox;
    for (final offset in [position, position - 1]) {
      if (offset < 0 || offset >= text.length) continue;
      var start = offset;
      var end = offset + 1;
      final unit = text.codeUnitAt(offset);
      if (unit >= 0xDC00 && unit <= 0xDFFF && start > 0) start--;
      if (unit >= 0xD800 && unit <= 0xDBFF && end < text.length) end++;
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      for (final box in boxes) {
        if (box.toRect().contains(local)) {
          hit = start;
          hitBox = box.toRect();
          break;
        }
      }
      if (hit != null) break;
    }
    if (hit == null || text[hit].trim().isEmpty) {
      _dismissSentenceSelection();
      return;
    }
    final sentences = splitSentences(text);
    final index = sentences.indexWhere(
      (sentence) => hit! >= sentence.start && hit < sentence.end,
    );
    if (index < 0) return;
    if (_selectedSentence == index) {
      _dismissSentenceSelection();
      return;
    }
    final body = _readerBodyKey.currentContext?.findRenderObject();
    if (body is! RenderBox || !body.attached || hitBox == null) return;
    final topLeft = body.globalToLocal(render.localToGlobal(hitBox.topLeft));
    final bottomRight = body.globalToLocal(
      render.localToGlobal(hitBox.bottomRight),
    );
    setState(() {
      _resumeHighlightVisible = false;
      _selectedSentence = index;
      _selectedOffset = hit;
      _selectedLine = Rect.fromPoints(topLeft, bottomRight);
      _readController.selectSentence(sentences[index]);
    });
  }

  Future<void> _readFromSelection() async {
    final index = _selectedSentence;
    if (index == null ||
        _managingReadingExclusions ||
        _bookmarkBusy ||
        _editing ||
        _saving ||
        _exitInProgress ||
        (_transitioning && !_autoPending) ||
        !(_preferences?.ready ?? false) ||
        (_listening.isActive && !_listening.canStop)) {
      return;
    }
    if (_listeningStartPending) _cancelPendingListeningStart();
    final retract = _showVisualBookmark;
    if (_autoPending) _cancelAutoAdvance();
    final token = ++_readFromToken;
    final requestToken = ++_listeningStartToken;
    final pageId = _pageId;
    final text = _saved.text;
    setState(() {
      _listeningStartPending = true;
      _selectionStartPending = true;
      _transitioning = true;
    });
    try {
      if (_listening.isActive) {
        await _listening.stop();
        if (!_isCurrentListeningStart(requestToken, pageId, text) ||
            token != _readFromToken) {
          return;
        }
        if (_listening.status == ListeningStatus.failed) {
          _showMessage(_listening.message ?? 'Okuma durdurulamadı.');
          return;
        }
      }
      if (!_isCurrentListeningStart(requestToken, pageId, text) ||
          token != _readFromToken ||
          _selectedSentence != index) {
        return;
      }
      if (retract && !await _retractBookmark()) return;
      if (!_isCurrentListeningStart(requestToken, pageId, text) ||
          !_foreground ||
          token != _readFromToken ||
          _selectedSentence != index) {
        return;
      }
      _pendingReadFrom = index;
      await _beginListening(
        index,
        requestToken: requestToken,
        pageId: pageId,
        text: text,
      );
    } finally {
      if (mounted && token == _readFromToken) {
        _bookmarkAnimation.reset();
        setState(() {
          _bookmarkRetracting = false;
          _selectionStartPending = false;
          _transitioning = false;
        });
      }
      _clearListeningStartPending(requestToken);
    }
  }

  Future<void> _startEditing() async {
    if (_bookmarkBusy ||
        _editing ||
        _saving ||
        _transitioning ||
        (_listening.isActive &&
            !_listening.canPause &&
            !_listening.canResume)) {
      return;
    }

    if (_listeningStartPending) _cancelPendingListeningStart();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _transitioning = true;
      _editingStartPending = true;
    });
    final token = _navigationToken;
    try {
      if (_listening.canPause) {
        await _listening.pause();
        if (!mounted || !_listening.canResume) return;
      }
      if (!mounted || !_foreground || token != _navigationToken) return;
      _exclusionVisibilityEpoch++;
      _dismissExclusionNotice();
      setState(() {
        _readFromToken++;
        _clearSentenceSelection();
        _editSession++;
        _editing = true;
        _error = null;
        _textController.text = _saved.text;
      });
    } finally {
      if (mounted) {
        setState(() {
          _transitioning = false;
          _editingStartPending = false;
        });
      }
    }
  }

  void _leaveEditing() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _editSession++;
      _editing = false;
      _error = null;
    });
  }

  Future<void> _clearDraft() async {
    if (!_editing || _saving || _exitInProgress) return;
    final text = _textController.text;
    if (text.isEmpty) return;
    final session = _editSession;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Metin temizlensin mi?'),
        content: const Text('Düzenlediğin sayfa metni temizlenecek.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Temizle'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!_editing || _saving || session != _editSession) return;
    if (_textController.text != text) {
      _showMessage('Metin değişti. Tekrar deneyebilirsin.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _textController.clear();
  }

  Future<_ExitChoice?> _confirmChanges({
    String content = 'Çıkmadan önce değişiklikleri kaydetmek ister misin?',
    String discardLabel = 'Kaydetmeden çık',
    String saveLabel = 'Kaydet ve çık',
  }) {
    return showDialog<_ExitChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        // Repeated system-back presses must not dismiss the confirmation.
        canPop: false,
        child: AlertDialog(
          title: const Text('Kaydedilmemiş değişiklikler var'),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.keepEditing),
              child: const Text('Düzenlemeye devam et'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.discard),
              child: Text(discardLabel),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.save),
              child: Text(saveLabel),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _requestExit() async {
    if (_listeningStartPending) _cancelPendingListeningStart();
    _cancelBookmarkRetraction();
    if (_previousPage != null || _capturePending) {
      _navigationToken++;
      _cancelAutoAdvance();
      _stopPageAnimation();
      _transitioning = false;
      _bookmarkBusy = false;
    }
    if (_bookmarkBusy ||
        _saving ||
        _transitioning ||
        _exitInProgress ||
        _allowPop ||
        _listening.status == ListeningStatus.stopping) {
      return;
    }
    _exitInProgress = true;
    final session = _editSession;

    try {
      if (_editing && _hasChanges) {
        final choice = await _confirmChanges();
        if (!mounted || session != _editSession || _saving) return;
        if (choice == null || choice == _ExitChoice.keepEditing) return;
        if (choice == _ExitChoice.save) {
          final saved = await _persist();
          // Validation/database errors keep the editable form and its text.
          if (!saved || !mounted) return;
        }
      }

      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      if (_listening.isActive) {
        await _listening.stop();
        if (!mounted) return;
        if (_listening.status == ListeningStatus.failed) {
          _showScreenSnackBar(
            SnackBar(
              content: Text(_listening.message ?? 'Okuma durdurulamadı.'),
            ),
          );
          return;
        }
      }

      // Rebuild PopScope before asking Navigator to leave the route.
      _dismissExclusionNotice();
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      _exitInProgress = false;
    }
  }

  Future<void> _save() async {
    if (_exitInProgress) return;
    final saved = await _persist();
    if (!saved || !mounted) return;
    _showScreenSnackBar(const SnackBar(content: Text('Kayıt güncellendi.')));
  }

  Future<void> _cancelEditing() async {
    if (_saving || _exitInProgress) return;
    _exitInProgress = true;
    final session = _editSession;
    try {
      if (_hasChanges) {
        final choice = await _confirmChanges(
          content: 'Düzenlemeyi bırakmadan önce değişiklikleri kaydetmek ister misin?',
          discardLabel: 'Kaydetmeden vazgeç',
          saveLabel: 'Kaydet ve bitir',
        );
        if (!mounted || session != _editSession || _saving) return;
        if (choice == null || choice == _ExitChoice.keepEditing) return;
        if (choice == _ExitChoice.save) {
          await _persist();
          return;
        }
      }
      if (mounted) _leaveEditing();
    } finally {
      _exitInProgress = false;
    }
  }

  /// Returns true only when a changed record was successfully updated.
  /// An unchanged form leaves editing without a write or success notice.
  Future<bool> _persist() async {
    if (!_editing || _saving) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return false;

    if (!_hasChanges) {
      _leaveEditing();
      return false;
    }

    final text = _textController.text;
    setState(() {
      _saving = true;
      _error = null;
    });

    final bool updated;
    try {
      // Legacy callers without a page id are safe only for single-page content.
      var pageId = _pageId;
      if (pageId == null) {
        final pages = await _store.pages(_saved.id);
        if (pages.length != 1) {
          throw StateError('An explicit page id is required.');
        }
        pageId = pages.single.id;
      }
      updated = await _store.updatePageText(
        documentId: _saved.id,
        pageId: pageId,
        text: text,
      );
    } catch (_) {
      if (!mounted) return false;
      setState(() {
        _saving = false;
        _error = 'Kayıt güncellenemedi. Değişikliklerin korundu, tekrar deneyebilirsin.';
      });
      return false;
    }

    if (!mounted) return false;
    if (!updated) {
      setState(() {
        _saving = false;
        _error = 'Kayıt bulunamadı, güncellenemedi. Değişikliklerin korundu.';
      });
      return false;
    }

    if (_listening.isActive) {
      await _listening.stop();
      if (!mounted) return false;
    }

    setState(() {
      _saved = SavedDocument(
        id: _saved.id,
        title: _saved.title,
        category: _saved.category,
        text: text,
        createdAt: _saved.createdAt,
      );
      _readController.text = text;
      _resumeSentence = null;
      if (_bookmark != null && _bookmark!.pageId == _pageId) {
        _bookmark = ReadingPosition(
          pageId: _pageId!,
          sentenceIndex: 0,
          pageText: text,
        );
      }
      _saving = false;
      _editing = false;
      _error = null;
      _editSession++;
    });
    widget.onUpdated?.call();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      key: _messengerKey,
      child: ListenableBuilder(
        listenable: Listenable.merge([_listening, _textController]),
        builder: (context, _) {
          return PopScope(
            canPop: _allowPop,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) {
                unawaited(_requestExit());
              }
            },
            child: _editing
                ? _buildEditScreen(context)
                : _buildReadScreen(context),
          );
        },
      ),
    );
  }

  Widget _buildReadScreen(BuildContext context) {
    final listeningActive = _listening.isActive;
    final document = _saved;

    return Scaffold(
      appBar: AppBar(
        title: Text(document.title),
        leading: BackButton(onPressed: () => unawaited(_requestExit())),
        actions: [
          IconButton(
            tooltip: 'Görünüm ve sesli okuma',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _previousPage != null || _editingStartPending
                ? null
                : _openReadingSettings,
          ),
          IconButton(
            tooltip: 'Düzenle',
            icon: const Icon(Icons.edit_outlined),
            onPressed:
                _transitioning ||
                    _bookmarkBusy ||
                    (listeningActive &&
                        !_listening.canPause &&
                        !_listening.canResume)
                ? null
                : () => unawaited(_startEditing()),
          ),
          if (_pageId != null)
            PopupMenuButton<String>(
              tooltip: 'Okuma seçenekleri',
              enabled:
                  !_bookmarkBusy &&
                  !_transitioning &&
                  _listening.status != ListeningStatus.stopping,
              onSelected: (value) {
                if (value == 'put') unawaited(_putBookmark());
                if (value == 'go') unawaited(_goToBookmark());
                if (value == 'remove') unawaited(_removeBookmark());
                if (value == 'reload') unawaited(_loadBookmark());
                if (value == 'exclusions') {
                  unawaited(_manageReadingExclusions());
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'exclusions',
                  enabled:
                      !_managingReadingExclusions && !_listeningStartPending,
                  child: const Text('Sesli okumada atlanacaklar'),
                ),
                if (!_bookmarkReady)
                  const PopupMenuItem(
                    value: 'reload',
                    child: Text('Ayracı yeniden yükle'),
                  )
                else ...[
                  PopupMenuItem(
                    value: 'put',
                    child: Text(
                      _bookmark == null ? 'Ayraç koy' : 'Ayracı buraya taşı',
                    ),
                  ),
                  if (_bookmark != null) ...[
                    const PopupMenuItem(value: 'go', child: Text('Ayraca git')),
                    const PopupMenuItem(
                      value: 'remove',
                      child: Text('Ayracı kaldır'),
                    ),
                  ],
                ],
              ],
            ),
        ],
      ),
      body: PageSwipe(
        pageIdentity: _pageId,
        canStart: (_) =>
            !_editing &&
            !_readerHasSelection &&
            _hasPageNavigation &&
            _pages!.length > 1 &&
            !_bookmarkBusy &&
            !_transitioning &&
            !_saving &&
            !_exitInProgress &&
            _listening.status != ListeningStatus.stopping,
        canComplete: () => !_editing && !_readerHasSelection,
        onSwipe: (delta) {
          final index = _pageIndex;
          final pages = _pages;
          if (pages == null ||
              index < 0 ||
              index + delta < 0 ||
              index + delta >= pages.length) {
            return;
          }
          unawaited(_navigate(delta: delta));
        },
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              if (_readerSize != size) {
                _readerSize = size;
                _scheduleAnchorUpdate();
              }
              return Stack(
                key: _readerBodyKey,
                children: [
                  Positioned.fill(
                    top: _bookmark == null ? 0 : 48,
                    child: ReadingPageTransition(
                      animation: _pageAnimation,
                      effect: _pageEffect,
                      forward: _pageForward,
                      previous: _previousPage,
                      snapshot: _pageSnapshot,
                      paperColor: readingPagePaperColor(
                        context,
                        _preferences!.pageView,
                      ),
                      child: RepaintBoundary(
                        key: _pageCaptureKey,
                        child: ColoredBox(
                          color: Theme.of(context).scaffoldBackgroundColor,
                          child: SentenceFollow(
                            key: _followKey,
                            listening: _listening,
                            preferences: _preferences!,
                            textController: _readController,
                            textKey: _followTextKey,
                            scrollController: _scrollController,
                            followTextSizeChanges: true,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                if (notification is UserScrollNotification &&
                                    notification.direction !=
                                        ScrollDirection.idle) {
                                  _dismissSentenceSelection();
                                }
                                return false;
                              },
                              child: SingleChildScrollView(
                                controller: _scrollController,
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (_pageLoadError) ...[
                                      Semantics(
                                        liveRegion: true,
                                        child: Text(
                                          'Sayfalar yüklenemedi. Tekrar deneyebilirsin.',
                                          style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error,
                                          ),
                                        ),
                                      ),
                                      Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: TextButton(
                                          onPressed: _pagesLoading
                                              ? null
                                              : _loadPages,
                                          child: Text(
                                            _pagesLoading
                                                ? 'Yükleniyor…'
                                                : 'Tekrar dene',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                    if (_resumeHighlightVisible) ...[
                                      const Text(
                                        'Kaldığın yer işaretlendi. Dinlemek için '
                                        'Sesli oku düğmesine bas.',
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                    Text(
                                      _pageNumber == null
                                          ? document.category.label
                                          : '${document.category.label} · Sayfa $_pageNumber',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge,
                                    ),
                                    const SizedBox(height: 8),
                                    ReadingPageSurface(
                                      view: _preferences!.pageView,
                                      child: KeyedSubtree(
                                        key: _followTextKey,
                                        child: TapRegion(
                                          groupId: _sentenceTapGroup,
                                          onTapOutside: (_) =>
                                              _dismissSentenceSelection(),
                                          child: Listener(
                                            onPointerDown: _onTextPointerDown,
                                            onPointerMove: _onTextPointerMove,
                                            onPointerUp: _onTextPointerUp,
                                            onPointerCancel:
                                                _onTextPointerCancel,
                                            child: TextField(
                                              key: const ValueKey(
                                                'saved-reading-text',
                                              ),
                                              controller: _readController,
                                              readOnly: true,
                                              showCursor: false,
                                              maxLines: null,
                                              decoration:
                                                  const InputDecoration.collapsed(
                                                    hintText: '',
                                                  ),
                                              textAlign: _preferences!
                                                  .textAlignment
                                                  .textAlign,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyLarge
                                                  ?.copyWith(
                                                    color:
                                                        _preferences!
                                                                .pageView ==
                                                            ReadingPageView.book
                                                        ? ReadingColors.of(
                                                            context,
                                                          ).bookText
                                                        : null,
                                                    fontSize:
                                                        (Theme.of(context)
                                                                .textTheme
                                                                .bodyLarge
                                                                ?.fontSize ??
                                                            16) *
                                                        _preferences!
                                                            .textSize
                                                            .multiplier,
                                                    height: readingLineHeight(
                                                      Theme.of(context)
                                                          .textTheme
                                                          .bodyLarge,
                                                      _preferences!.lineSpacing,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_showVisualBookmark)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: ClipRect(
                        child: SlideTransition(
                          position: _bookmarkOffset,
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: Semantics(
                              label: 'İşaretlediğin yere git',
                              button: true,
                              enabled: !_bookmarkRetracting && !_bookmarkBusy,
                              onTap: _bookmarkRetracting || _bookmarkBusy
                                  ? null
                                  : () => unawaited(_goToBookmark()),
                              child: ExcludeSemantics(
                                child: IconButton(
                                  key: const ValueKey('visual-bookmark'),
                                  tooltip: 'İşaretlediğin yere git',
                                  padding: EdgeInsets.zero,
                                  onPressed:
                                      _bookmarkRetracting || _bookmarkBusy
                                      ? null
                                      : () => unawaited(_goToBookmark()),
                                  icon: SizedBox(
                                    width: 32,
                                    height: 40,
                                    child: BookmarkArtwork(
                                      shape: _preferences!.bookmarkShape,
                                      color: _preferences!.bookmarkColor
                                          .forBrightness(
                                            Theme.of(context).brightness,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_selectedLine case final line?)
                    CustomSingleChildLayout(
                      delegate: _SentenceBubbleLayout(line),
                      child: TapRegion(
                        groupId: _sentenceTapGroup,
                        child: Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          elevation: 4,
                          borderRadius: BorderRadius.circular(12),
                          child: TextButton.icon(
                            key: const ValueKey('read-from-sentence'),
                            onPressed:
                                !_bookmarkBusy &&
                                    (!_transitioning || _autoPending) &&
                                    !_saving &&
                                    !_exitInProgress &&
                                    (_preferences?.ready ?? false) &&
                                    (!listeningActive || _listening.canStop)
                                ? _readFromSelection
                                : null,
                            icon: const Icon(Icons.play_arrow),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 48),
                            ),
                            label: const Text('Buradan oku'),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
      bottomNavigationBar: _buildBottomBar(document, listeningActive),
    );
  }

  Widget? _buildBottomBar(SavedDocument document, bool listeningActive) {
    final media = MediaQuery.of(context);
    final pageText = TextPainter(
      text: TextSpan(
        text: 'Sayfa ${_pageIndex + 1} / ${_pages?.length ?? 0}',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
      maxLines: 1,
    )..layout();
    final availableWidth =
        media.size.width - media.padding.left - media.padding.right;
    final compact =
        media.orientation == Orientation.landscape &&
        availableWidth / 2 >= 240 &&
        availableWidth / 2 >= 96 + pageText.width + 16;
    pageText.dispose();
    final pageNavigation = _buildPageNavigation(compact: compact);
    final controls = document.text.trim().isEmpty
        ? null
        : IgnorePointer(
            ignoring: _editingStartPending,
            child: CompactListeningControls(
              key: const ValueKey('listening-panel'),
              listening: _listening,
              canStart:
                  !_bookmarkBusy &&
                  !_managingReadingExclusions &&
                  !_listeningStartPending &&
                  !listeningActive &&
                  !_transitioning &&
                  (_preferences?.ready ?? false),
              onStart: _startListening,
              onStop: _stopCompactListening,
              nextPagePending: _autoPending,
              onCancelNextPage: _cancelAutoAdvance,
              startPending: _listeningStartPending,
              onCancelStart: _cancelPendingListeningStart,
            ),
          );
    if (pageNavigation == null) {
      return controls == null
          ? null
          : SafeArea(top: false, child: ListeningSurface(child: controls));
    }
    if (controls == null) {
      return SafeArea(top: false, child: pageNavigation);
    }
    return SafeArea(
      top: false,
      child: ListeningSurface(
        child: compact
            ? Row(
                children: [
                  Expanded(child: pageNavigation),
                  Expanded(child: controls),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [pageNavigation, controls],
              ),
      ),
    );
  }

  Widget _buildEditScreen(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sayfa metnini düzenle'),
        leading: BackButton(
          onPressed: _saving ? null : () => unawaited(_requestExit()),
        ),
        actions: [
          IconButton(
            tooltip: 'Görünüm',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _saving ? null : _openReadingSettings,
          ),
          TextButton(
            key: const ValueKey('save-document'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Kaydediliyor…' : 'Kaydet'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Metin',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (_textController.text.isNotEmpty)
                      TextButton(
                        onPressed: _saving ? null : _clearDraft,
                        child: const Text('Temizle'),
                      ),
                  ],
                ),
                ReadingPageSurface(
                  view: _preferences!.pageView,
                  child: Semantics(
                    label: 'Metin',
                    child: TextFormField(
                      key: const ValueKey('document-text'),
                      controller: _textController,
                      enabled: !_saving,
                      textAlign: _preferences!.textAlignment.textAlign,
                      style: readingInputTextStyle(
                        context,
                        _preferences!.textSize,
                        _preferences!.lineSpacing,
                      ),
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      minLines: 8,
                      maxLines: null,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Metin boş olamaz.'
                          : null,
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                ],
                if (_saving) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(semanticsLabel: 'Kaydediliyor'),
                ],
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _saving ? null : _cancelEditing,
                  child: const Text('Düzenlemekten vazgeç'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
