import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

enum SpeechAvailability {
  ready,

  /// No installed Turkish voice that works without a network connection could
  /// be confirmed.
  noOfflineTurkishVoice,
}

class SpeechSetup {
  const SpeechSetup(
    this.availability, {
    this.maxInputLength,
    this.voiceUnavailable = false,
    this.voiceCheckFailed = false,
  });

  final SpeechAvailability availability;

  /// Longest text the platform accepts in one call, when it reports one.
  final int? maxInputLength;
  final bool voiceUnavailable;
  final bool voiceCheckFailed;
}

class SpeechVoice {
  const SpeechVoice({
    required this.name,
    required this.locale,
    required this.platform,
    required this.engine,
    this.identifier,
    this.quality,
  });

  final String name;
  final String locale;
  final String platform;
  final String engine;
  final String? identifier;
  final String? quality;

  String get key => jsonEncode([platform, engine, identifier ?? name, locale]);

  Map<String, String> get platformVoice => {
    'name': name,
    'locale': locale,
    'identifier': ?identifier,
  };
}

enum SpeechOutcome {
  completed,

  /// The platform stopped or refused the utterance.
  stopped,
  failed,
}

typedef SpeechProgress = void Function(int start, int end);

/// `flutter_tts` rate value that stands for the app's base speed (1×).
///
/// In `flutter_tts 4.2.5` the Dart value is not the engine value: Android
/// multiplies it by 2 (so 0.5 becomes the engine's normal rate 1.0) and iOS
/// passes it as `AVSpeechUtterance.rate`, whose default is 0.5. The app never
/// set a rate before, so 0.5 matches the previous default on both platforms.
const baseSpeechRate = 0.5;

/// Maps a speed multiplier (0.75, 1, 1.25, 1.5 …) to a `flutter_tts` rate by
/// scaling the base value, never by passing the multiplier itself.
///
/// The result is only a relative setting: engines and voices (and iOS's
/// non-linear rate scale) do not guarantee an exact duration ratio.
double speechRateFor(double multiplier) =>
    (baseSpeechRate * multiplier).clamp(0.0, 1.0);

/// Thin wrapper over `flutter_tts` (the device speech engine). Tests replace
/// it with a fake that `implements` this class.
///
/// `flutter_tts` callbacks carry no utterance id, and its `speak` future only
/// completes on success or on stop (never on engine errors). So each [speak]
/// races the awaited platform result, the error callback and [stop], and
/// ignores the start/complete/cancel callbacks. A late error callback of an
/// earlier utterance can still fail the next one; this cannot be ruled out.
class SpeechService {
  SpeechService({FlutterTts? tts}) : _tts = tts ?? FlutterTts() {
    _tts.setErrorHandler(_onError);
    _tts.setProgressHandler(_onProgress);
  }

  static const turkishLocale = 'tr-TR';

  final FlutterTts _tts;
  Completer<SpeechOutcome>? _pending;
  String? _progressText;
  SpeechProgress? _progress;

  /// Selects a Turkish voice and checks what the platform can tell about its
  /// offline availability. Throws when the platform call itself fails.
  Future<SpeechSetup> prepare({String? voiceKey}) async {
    final setup = await _prepareDefault();
    if (setup.availability != SpeechAvailability.ready || voiceKey == null) {
      return setup;
    }
    final List<SpeechVoice> voices;
    try {
      voices = await listTurkishVoices();
    } catch (error) {
      debugPrint('Türkçe sesler doğrulanamadı: $error');
      return SpeechSetup(
        setup.availability,
        maxInputLength: setup.maxInputLength,
        voiceCheckFailed: true,
      );
    }
    final voice = voices.where((item) => item.key == voiceKey).firstOrNull;
    if (voice == null) {
      return SpeechSetup(
        setup.availability,
        maxInputLength: setup.maxInputLength,
        voiceUnavailable: true,
      );
    }
    final bool selected;
    try {
      selected = await _tts.setVoice(voice.platformVoice) == 1;
    } catch (error) {
      debugPrint('Seçilen ses uygulanamadı: $error');
      final fallback = await _prepareDefault();
      return SpeechSetup(
        fallback.availability,
        maxInputLength: fallback.maxInputLength,
        voiceCheckFailed: true,
      );
    }
    if (selected) return setup;
    final fallback = await _prepareDefault();
    return SpeechSetup(
      fallback.availability,
      maxInputLength: fallback.maxInputLength,
      voiceUnavailable: true,
    );
  }

  Future<SpeechSetup> _prepareDefault() async {
    await _tts.awaitSpeakCompletion(true);
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        final voice = selectOfflineTurkishVoice(await _tts.getVoices);
        if (voice == null) {
          return const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice);
        }
        final selected = await _tts.setVoice(voice);
        if (selected != 1) {
          return const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice);
        }
        return SpeechSetup(
          SpeechAvailability.ready,
          maxInputLength: await _tts.getMaxSpeechInputLength,
        );
      case TargetPlatform.iOS:
        // iOS reports no per-voice network flag; only the language is checked.
        final available = await _tts.isLanguageAvailable(turkishLocale);
        if (available != true || await _tts.setLanguage(turkishLocale) != 1) {
          return const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice);
        }
        return const SpeechSetup(SpeechAvailability.ready);
      default:
        return const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice);
    }
  }

  Future<List<SpeechVoice>> listTurkishVoices() async {
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.android && platform != TargetPlatform.iOS) {
      return const [];
    }
    final String engine;
    if (platform == TargetPlatform.android) {
      final value = await _tts.getDefaultEngine;
      if (value is! String || value.isEmpty) {
        throw StateError('TTS engine unavailable');
      }
      engine = value;
    } else {
      engine = 'ios';
    }
    final raw = await _tts.getVoices;
    if (raw is! List) throw StateError('Voice list unavailable');
    final result = <SpeechVoice>[];
    final keys = <String>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final locale = entry['locale'];
      if (name is! String || name.isEmpty || locale is! String) continue;
      final normalized = locale.replaceAll('_', '-').toLowerCase();
      if (normalized != 'tr' && !normalized.startsWith('tr-')) continue;
      if (platform == TargetPlatform.android &&
          (entry['network_required']?.toString() != '0' ||
              (entry['features']?.toString() ?? '')
                  .split('\t')
                  .contains('notInstalled'))) {
        continue;
      }
      final identifier = entry['identifier'];
      if (platform == TargetPlatform.iOS &&
          (identifier is! String || identifier.isEmpty)) {
        continue;
      }
      final voice = SpeechVoice(
        name: name,
        locale: locale,
        platform: platform.name,
        engine: engine,
        identifier: identifier is String ? identifier : null,
        quality: entry['quality'] is String ? entry['quality'] as String : null,
      );
      if (keys.add(voice.key)) result.add(voice);
    }
    result.sort((a, b) => a.key.compareTo(b.key));
    return result;
  }

  /// Sets the speech rate for the following [speak] calls. [multiplier] is
  /// relative to the app's base rate (1 = base); see [speechRateFor].
  Future<void> setSpeechRate(double multiplier) async {
    await _tts.setSpeechRate(speechRateFor(multiplier));
  }

  /// Speaks one piece of text. The returned future completes when the
  /// platform reports the end, an error, or [stop] is called.
  Future<SpeechOutcome> speak(String text, {SpeechProgress? onProgress}) {
    final signal = Completer<SpeechOutcome>();
    _pending = signal;
    _progressText = text;
    _progress = onProgress;
    _tts
        .speak(text)
        .then(
          (result) => _complete(
            signal,
            result == 1 ? SpeechOutcome.completed : SpeechOutcome.stopped,
          ),
          onError: (Object _) => _complete(signal, SpeechOutcome.failed),
        );
    return signal.future.whenComplete(() {
      if (identical(_pending, signal)) {
        _pending = null;
        _progressText = null;
        _progress = null;
      }
    });
  }

  /// Stops speaking and completes a waiting [speak] as stopped.
  Future<void> stop() async {
    final pending = _pending;
    if (pending != null) _complete(pending, SpeechOutcome.stopped);
    _progressText = null;
    _progress = null;
    await _tts.stop();
  }

  /// Releases the callbacks. Never throws; errors of the final stop are
  /// dropped because nothing is left to report them to.
  Future<void> dispose() async {
    final pending = _pending;
    if (pending != null) _complete(pending, SpeechOutcome.stopped);
    _tts.setErrorHandler((_) {});
    _progressText = null;
    _progress = null;
    _tts.setProgressHandler((_, _, _, _) {});
    try {
      await _tts.stop();
    } catch (_) {}
  }

  void _onProgress(String text, int start, int end, String word) {
    // The plugin omits utterance IDs, so late events for identical text
    // cannot be distinguished from the current utterance.
    if (_progressText != text || _pending == null || _pending!.isCompleted) {
      return;
    }
    if (start < 0 ||
        end <= start ||
        end > text.length ||
        text.substring(start, end) != word ||
        word.trim().isEmpty ||
        word.contains(RegExp(r'\s'))) {
      _progress?.call(-1, -1);
      return;
    }
    _progress?.call(start, end);
  }

  void _onError(dynamic message) {
    final pending = _pending;
    if (pending == null) return;
    _complete(pending, SpeechOutcome.failed);
    // Lets the platform release the pending `speak` call of the failed run.
    _tts.stop().then((_) {}, onError: (Object _) {});
  }

  void _complete(Completer<SpeechOutcome> signal, SpeechOutcome outcome) {
    if (!signal.isCompleted) signal.complete(outcome);
  }
}

/// Picks an installed Turkish voice that does not need a network connection
/// from the `getVoices` result of `flutter_tts` on Android. Returns the map
/// to pass to `setVoice`, or null when none qualifies.
///
/// A voice qualifies when its locale is Turkish, `network_required` is "0" and
/// its features do not contain `notInstalled`. These flags are what the
/// engine reports; Android gives no stronger proof that synthesis will work
/// offline. Voices with `embeddedTts` and higher quality are preferred.
Map<String, String>? selectOfflineTurkishVoice(Object? voices) {
  if (voices is! List) return null;
  Map<String, String>? best;
  var bestScore = -1;
  for (final entry in voices) {
    if (entry is! Map) continue;
    final name = entry['name']?.toString();
    final locale = entry['locale']?.toString();
    if (name == null || locale == null) continue;
    if (locale.replaceAll('_', '-').toLowerCase() !=
        SpeechService.turkishLocale.toLowerCase()) {
      continue;
    }
    if (entry['network_required']?.toString() != '0') continue;
    final features = (entry['features']?.toString() ?? '').split('\t');
    if (features.contains('notInstalled')) continue;

    final score =
        _qualityScore(entry['quality']?.toString()) * 2 +
        (features.contains('embeddedTts') ? 1 : 0);
    if (score > bestScore) {
      bestScore = score;
      best = {'name': name, 'locale': locale};
    }
  }
  return best;
}

int _qualityScore(String? quality) => switch (quality) {
  'very high' => 4,
  'high' => 3,
  'normal' => 2,
  'low' => 1,
  _ => 0,
};
