import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/sentence_splitter.dart';
import '../services/speech_service.dart';
import '../services/speech_text_splitter.dart';

/// Reading speed choices, relative to the app's base speed (1×). The values
/// are mapped to the engine by [speechRateFor]; they are not exact duration
/// ratios.
enum ReadingSpeed {
  slow(0.75, '0.75×'),
  slow08(0.8, '0.8×'),
  slow09(0.9, '0.9×'),
  normal(1, '1×'),
  fast(1.25, '1.25×'),
  faster(1.5, '1.5×');

  const ReadingSpeed(this.multiplier, this.label);

  final double multiplier;
  final String label;
}

enum ListeningStatus {
  idle,
  starting,
  speaking,
  paused,
  stopping,
  completed,
  failed,
}

/// State of reading a text aloud with the device speech engine, sentence by
/// sentence.
///
/// Independent of the image import flow: the screen passes the text in.
///
/// Position: the controller tracks the current sentence itself. Pause stops
/// the engine; resume reads the paused sentence again from its beginning (no
/// word-level resume, no native pause). Previous/next/restart move the
/// position; while reading they cut the current speech and read the target.
///
/// Safety: every change of playback (start, pause, resume, jump, stop,
/// dispose) opens a new run number, so an older reading loop never starts
/// another piece or changes state. Engine stops are queued one after another
/// and a new speak waits for them. `flutter_tts` callbacks carry no utterance
/// id, so this Dart-side counter cannot prove that a late native callback
/// belongs to the old utterance; see [SpeechService].
///
/// The service is owned by whoever created it; this controller only uses it.
class ListeningController extends ChangeNotifier {
  ListeningController({
    required this.speechService,
    this.onSentenceStarted,
    this.selectedVoice,
    this.onVoiceProblem,
  });

  /// Largest piece handed to the engine in one call. A sentence longer than
  /// this (or the platform limit) is read in several pieces.
  static const preferredChunkLength = 1000;

  static const _stopErrorMessage =
      'Okuma durdurulamadı. Cihazın konuşma motoru yanıt vermiyor.';

  final SpeechService speechService;
  final void Function(int sentenceIndex)? onSentenceStarted;
  final String? Function()? selectedVoice;
  final void Function(String voiceKey, bool unavailable)? onVoiceProblem;
  static const voiceSample =
      'Merhaba, bu sesi dinleyerek sana uygun olup olmadığına karar verebilirsin.';

  ListeningStatus _status = ListeningStatus.idle;
  String? _message;
  int _run = 0;

  // Run whose engine stop is still pending in a jump; any newer run clears it.
  int _switchingRun = -1;
  bool _disposed = false;
  bool _previewing = false;
  int _previewRun = 0;
  Future<void>? _previewPreparation;
  Future<void>? _previewStop;
  Future<void> _stopTail = Future.value();

  String _text = '';
  List<SentenceSpan> _sentences = const [];
  List<SentenceSpan> _excludedRanges = const [];
  int _chunkLength = preferredChunkLength;
  int _index = 0;
  final ValueNotifier<SentenceSpan?> wordProgress = ValueNotifier(null);
  int _chunkRevision = 0;

  ReadingSpeed _speed = ReadingSpeed.normal;

  ListeningStatus get status => _status;
  bool get isPreviewing => _previewing;

  /// Chosen speed. It belongs to the controller, not to a session, so it
  /// survives stop, completion and new texts (not the app restart).
  ReadingSpeed get speed => _speed;

  /// Turkish message for the user: an error, a hint or a short result.
  String? get message => _message;

  /// True from the start request until the session has ended. A paused
  /// session is active, so the screen stays locked until Stop.
  bool get isActive =>
      _status == ListeningStatus.starting ||
      _status == ListeningStatus.speaking ||
      _status == ListeningStatus.paused ||
      _status == ListeningStatus.stopping;

  bool get canStop =>
      _status == ListeningStatus.starting ||
      _status == ListeningStatus.speaking ||
      _status == ListeningStatus.paused;

  bool get canPause => _status == ListeningStatus.speaking;
  bool get canResume => _status == ListeningStatus.paused;

  bool get _canNavigate =>
      _status == ListeningStatus.speaking || _status == ListeningStatus.paused;

  bool get canGoPrevious => _canNavigate && _index > 0;
  bool get canGoNext => _canNavigate && _index < _sentences.length - 1;

  /// Works on any sentence (also the first) in a live session, except while
  /// a jump is cutting the current speech.
  bool get canRestart => _canNavigate && _switchingRun != _run;

  /// 1-based number of the current sentence; 0 when there is no session.
  int get currentSentence => _canNavigate ? _index + 1 : 0;
  int get sentenceCount => _canNavigate ? _sentences.length : 0;

  /// The current sentence only while the displayed text matches this session.
  SentenceSpan? sentenceForText(String displayedText) {
    if (!_canNavigate ||
        displayedText != _text ||
        _index >= _sentences.length) {
      return null;
    }
    return _sentences[_index];
  }

  SentenceSpan? wordForText(String displayedText) =>
      sentenceForText(displayedText) == null ? null : wordProgress.value;

  List<SentenceSpan> excludedRangesForText(String displayedText) =>
      displayedText == _text ? _excludedRanges : const [];

  void _setState(ListeningStatus status, [String? message]) {
    _status = status;
    _message = message;
    if (!_disposed) notifyListeners();
  }

  void _clearDocument() {
    _chunkRevision++;
    wordProgress.value = null;
    _text = '';
    _sentences = const [];
    _excludedRanges = const [];
    _index = 0;
  }

  /// Reads [text] from its first sentence. A copy is taken now, later changes
  /// of the source do not affect the running session. Ignored while active.
  /// Completes when this reading ends (completed, stopped, paused or failed).
  Future<void> start(
    String text, {
    int initialSentence = 0,
    List<SentenceSpan> excludedRanges = const [],
  }) async {
    if (_disposed || isActive) return;
    if (text.trim().isEmpty) {
      _setState(ListeningStatus.idle, 'Okunacak metin yok.');
      return;
    }

    final run = ++_run;
    wordProgress.value = null;
    _setState(ListeningStatus.starting);

    final SpeechSetup setup;
    final voiceKey = selectedVoice?.call();
    try {
      if (_previewing || _previewStop != null) await cancelPreview();
      if (_disposed || run != _run) return;
      setup = await speechService.prepare(voiceKey: voiceKey);
    } catch (_) {
      if (run != _run) return;
      _setState(
        ListeningStatus.failed,
        'Sesli okuma başlatılamadı. Cihazın konuşma motoru kullanılamıyor '
        'olabilir.',
      );
      return;
    }
    if (run != _run) return;
    if (voiceKey != null &&
        (setup.voiceUnavailable || setup.voiceCheckFailed)) {
      onVoiceProblem?.call(voiceKey, setup.voiceUnavailable);
    }
    if (setup.availability != SpeechAvailability.ready) {
      _setState(
        ListeningStatus.failed,
        'Cihazda kullanılabilir Türkçe ses bulunamadı. Cihazın '
        'ayarlarından Metin okuma (TTS) bölümünü açıp Türkçe sesi yükleyin.',
      );
      return;
    }

    final maxInput = setup.maxInputLength;
    _chunkLength = maxInput != null && maxInput >= 2
        ? (maxInput < preferredChunkLength ? maxInput : preferredChunkLength)
        : preferredChunkLength;
    _text = text;
    _sentences = splitSentences(text);
    _excludedRanges =
        excludedRanges
            .where(
              (range) =>
                  range.start >= 0 &&
                  range.end > range.start &&
                  range.end <= text.length,
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    _index = initialSentence >= 0 && initialSentence < _sentences.length
        ? initialSentence
        : 0;

    _setState(ListeningStatus.speaking);
    await _play(run);
  }

  /// Samples a voice only while no reading session is active.
  Future<SpeechOutcome> previewVoice(String? voiceKey) async {
    if (_disposed || isActive || _previewing || _previewStop != null) {
      throw StateError('A speech session is active.');
    }
    _previewing = true;
    final run = ++_previewRun;
    notifyListeners();
    try {
      final preparation = () async {
        final setup = await speechService.prepare(voiceKey: voiceKey);
        if (setup.availability == SpeechAvailability.ready &&
            !setup.voiceUnavailable &&
            !setup.voiceCheckFailed) {
          await speechService.setSpeechRate(1);
        }
        return setup;
      }();
      _previewPreparation = preparation.then<void>(
        (_) {},
        onError: (Object _) {},
      );
      final setup = await preparation;
      if (_disposed || run != _previewRun) return SpeechOutcome.stopped;
      if (setup.availability != SpeechAvailability.ready ||
          setup.voiceUnavailable ||
          setup.voiceCheckFailed) {
        return SpeechOutcome.failed;
      }
      return await speechService.speak(voiceSample);
    } finally {
      if (run == _previewRun) {
        _previewPreparation = null;
        _previewing = false;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<void> cancelPreview() {
    final existing = _previewStop;
    if (existing != null) return existing;
    if (!_previewing) return Future.value();
    _previewRun++;
    final preparation = _previewPreparation;
    final stopping = () async {
      await preparation;
      await _engineStop();
    }();
    final completed = stopping.whenComplete(() {
      _previewStop = null;
      _previewPreparation = null;
      _previewing = false;
      if (!_disposed) notifyListeners();
    });
    _previewStop = completed;
    return completed;
  }

  /// Pauses by stopping the engine. The position stays on the current
  /// sentence.
  Future<void> pause() async {
    if (_disposed || !canPause) return;
    final run = ++_run;
    _setState(ListeningStatus.paused);
    try {
      await _engineStop();
    } catch (_) {
      if (!_disposed && run == _run) _failAfterStopError();
    }
  }

  /// Reads the paused sentence again from its beginning.
  Future<void> resume() async {
    if (_disposed || !canResume) return;
    final run = ++_run;
    wordProgress.value = null;
    _setState(ListeningStatus.speaking);
    unawaited(_play(run));
  }

  /// Chooses the reading speed.
  /// - Speaking: cuts the speech and reads the same sentence again from its
  ///   beginning at the new speed.
  /// - Paused or idle (or starting/stopping): only remembers the speed; the
  ///   next reading or resume uses it.
  /// - While a jump is already cutting the speech: only remembers the speed,
  ///   because that jump has not applied the rate yet and will pick it up.
  Future<void> setSpeed(ReadingSpeed speed) async {
    if (_disposed || speed == _speed) return;
    _speed = speed;
    if (_status == ListeningStatus.speaking && _switchingRun != _run) {
      await _jump(_index);
      return;
    }
    notifyListeners();
  }

  Future<void> previousSentence() => _jump(_index - 1);

  Future<void> nextSentence() => _jump(_index + 1);

  Future<void> restartFromBeginning() => _jump(0);

  /// While reading: cuts the current speech and reads the target sentence.
  /// While paused: only moves the position.
  Future<void> _jump(int target) async {
    if (_disposed || !_canNavigate) return;
    if (target < 0 || target >= _sentences.length) return;
    final wasPaused = _status == ListeningStatus.paused;
    _chunkRevision++;
    wordProgress.value = null;
    _index = target;
    if (wasPaused) {
      notifyListeners();
      return;
    }
    final run = ++_run;
    _switchingRun = run;
    notifyListeners();
    try {
      await _engineStop();
    } catch (_) {
      if (!_disposed && run == _run) _failAfterStopError();
      return;
    }
    if (_disposed || run != _run) return;
    _switchingRun = -1;
    notifyListeners();
    unawaited(_play(run));
  }

  /// Stops reading and ends the session. The position is reset, so reading
  /// again starts from the beginning. The state returns to idle when the
  /// engine has been told to stop.
  Future<void> stop() async {
    if (_disposed || !canStop) return;
    final run = ++_run;
    wordProgress.value = null;
    _setState(ListeningStatus.stopping);
    String? error;
    try {
      await _engineStop();
    } catch (_) {
      error = _stopErrorMessage;
    }
    if (_disposed || run != _run) return;
    _clearDocument();
    _setState(
      error == null ? ListeningStatus.idle : ListeningStatus.failed,
      error,
    );
  }

  void _failAfterStopError() {
    _clearDocument();
    _setState(ListeningStatus.failed, _stopErrorMessage);
  }

  /// Engine stops run one after another; a failure goes to the caller only.
  Future<void> _engineStop() {
    final next = _stopTail.then((_) => speechService.stop());
    _stopTail = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _play(int run) async {
    // A speak never starts while an earlier stop is still running.
    await _stopTail;
    if (_disposed || run != _run) return;
    // The speed is read here, after the stop, so a speed chosen while a jump
    // was waiting for its stop is used. Every speed change opens a new run,
    // so the rate stays the same for the whole run.
    try {
      await speechService.setSpeechRate(_speed.multiplier);
    } catch (_) {
      if (_disposed || run != _run) return;
      _clearDocument();
      _setState(
        ListeningStatus.failed,
        'Okuma hızı ayarlanamadı. Tekrar deneyebilirsin.',
      );
      return;
    }
    while (!_disposed && run == _run && _index < _sentences.length) {
      final span = _sentences[_index];
      var sentenceStarted = false;
      for (final audiblePart in _audibleParts(span)) {
        final partText = _text.substring(audiblePart.start, audiblePart.end);
        var chunkOffset = 0;
        for (final chunk in splitSpeechText(
          partText,
          maxLength: _chunkLength,
        )) {
          final sourceStart = audiblePart.start + chunkOffset;
          chunkOffset += chunk.length;
          if (chunk.trim().isEmpty) continue;
          if (_disposed || run != _run) return;
          if (!sentenceStarted) {
            sentenceStarted = true;
            onSentenceStarted?.call(_index);
          }
          final revision = ++_chunkRevision;
          wordProgress.value = null;
          var outcome = SpeechOutcome.failed;
          try {
            outcome = await speechService.speak(
              chunk,
              onProgress: (start, end) {
                if (_disposed ||
                    run != _run ||
                    revision != _chunkRevision ||
                    _status != ListeningStatus.speaking) {
                  return;
                }
                if (start < 0 ||
                    end <= start ||
                    end > chunk.length ||
                    _splitsSurrogate(chunk, start) ||
                    _splitsSurrogate(chunk, end)) {
                  wordProgress.value = null;
                  return;
                }
                wordProgress.value = SentenceSpan(
                  sourceStart + start,
                  sourceStart + end,
                );
              },
            );
          } catch (_) {
            outcome = SpeechOutcome.failed;
          }
          if (_disposed || run != _run) return;
          _chunkRevision++;
          wordProgress.value = null;
          if (outcome == SpeechOutcome.failed) {
            await _stopQuietly();
            if (_disposed || run != _run) return;
            _clearDocument();
            _setState(
              ListeningStatus.failed,
              'Sesli okuma sırasında bir hata oluştu. Tekrar deneyebilirsin.',
            );
            return;
          }
          if (outcome == SpeechOutcome.stopped) {
            _clearDocument();
            _setState(ListeningStatus.failed, 'Sesli okuma kesildi.');
            return;
          }
        }
      }
      if (_index >= _sentences.length - 1) break;
      _index++;
      notifyListeners();
    }

    if (_disposed || run != _run) return;
    _clearDocument();
    _setState(ListeningStatus.completed, 'Okuma tamamlandı.');
  }

  List<SentenceSpan> _audibleParts(SentenceSpan sentence) {
    final parts = <SentenceSpan>[];
    var cursor = sentence.start;
    for (final excluded in _excludedRanges) {
      if (excluded.end <= cursor || excluded.start >= sentence.end) continue;
      final start = excluded.start < sentence.start
          ? sentence.start
          : excluded.start;
      final end = excluded.end > sentence.end ? sentence.end : excluded.end;
      if (start > cursor) parts.add(SentenceSpan(cursor, start));
      if (end > cursor) cursor = end;
      if (cursor >= sentence.end) break;
    }
    if (cursor < sentence.end) parts.add(SentenceSpan(cursor, sentence.end));
    return parts;
  }

  Future<void> _stopQuietly() async {
    try {
      await _engineStop();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    final wasActive = isActive;
    if (_previewing || _previewStop != null) {
      unawaited(
        cancelPreview().catchError((Object error) {
          debugPrint('Ses önizlemesi durdurulamadı: $error');
        }),
      );
    }
    _disposed = true;
    _run++;
    wordProgress.dispose();
    if (wasActive) unawaited(_stopQuietly());
    super.dispose();
  }

  bool _splitsSurrogate(String text, int offset) =>
      offset > 0 &&
      offset < text.length &&
      text.codeUnitAt(offset - 1) >= 0xD800 &&
      text.codeUnitAt(offset - 1) <= 0xDBFF &&
      text.codeUnitAt(offset) >= 0xDC00 &&
      text.codeUnitAt(offset) <= 0xDFFF;
}
