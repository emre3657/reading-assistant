import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:reading_assistant/features/listening/presentation/listening_controller.dart';
import 'package:reading_assistant/features/listening/services/speech_service.dart';

import 'fake_speech_service.dart';

class _Tts extends FlutterTts {
  dynamic voices = <Map<String, String>>[];
  String engine = 'engine';
  final List<Map<String, String>> selected = [];
  bool failListing = false;
  bool rejectSelected = false;

  @override
  Future<dynamic> get getVoices async {
    if (failListing) throw StateError('voices');
    return voices;
  }

  @override
  Future<dynamic> get getDefaultEngine async => engine;
  @override
  Future<int?> get getMaxSpeechInputLength async => 4000;
  @override
  Future<dynamic> awaitSpeakCompletion(bool value) async => 1;
  @override
  Future<dynamic> isLanguageAvailable(String language) async => true;
  @override
  Future<dynamic> setLanguage(String language) async => 1;
  @override
  Future<dynamic> setVoice(Map<String, String> voice) async {
    selected.add(voice);
    if (rejectSelected && voice['name'] == 'second') return 0;
    return 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'Android lists only installed offline Turkish voices and applies choice',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final tts = _Tts()
        ..voices = [
          {'name': 'first', 'locale': 'tr-TR', 'network_required': '0'},
          {'name': 'second', 'locale': 'tr-TR', 'network_required': '0'},
          {'name': 'network', 'locale': 'tr-TR', 'network_required': '1'},
          {'name': 'unknown', 'locale': 'tr-TR'},
          {
            'name': 'missing',
            'locale': 'tr-TR',
            'network_required': '0',
            'features': 'notInstalled',
          },
          {'name': 'english', 'locale': 'en-US', 'network_required': '0'},
          {'name': 'first', 'locale': 'tr-TR', 'network_required': '0'},
        ];
      final service = SpeechService(tts: tts);
      final voices = await service.listTurkishVoices();
      expect(voices.map((v) => v.name), ['first', 'second']);
      final result = await service.prepare(voiceKey: voices.last.key);
      expect(result.availability, SpeechAvailability.ready);
      expect(tts.selected.last['name'], 'second');

      tts.rejectSelected = true;
      final rejected = await service.prepare(voiceKey: voices.last.key);
      expect(rejected.voiceUnavailable, isTrue);
      expect(tts.selected.last['name'], 'first');
      tts.engine = 'another engine';
      final missing = await service.prepare(voiceKey: voices.last.key);
      expect(missing.voiceUnavailable, isTrue);
      expect(tts.selected.last['name'], 'first');
    },
  );

  test(
    'iOS preserves distinct platform identifiers and reports listing errors',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final tts = _Tts()
        ..voices = [
          {'name': 'Ses', 'locale': 'tr-TR', 'identifier': 'id1'},
          {'name': 'Ses', 'locale': 'tr-TR', 'identifier': 'id2'},
          {'name': 'Ses', 'locale': 'tr-TR'},
        ];
      final service = SpeechService(tts: tts);
      final voices = await service.listTurkishVoices();
      expect(voices.length, 2);
      expect(voices.first.key, isNot(voices.last.key));
      await service.prepare(voiceKey: voices.last.key);
      expect(tts.selected.last['identifier'], voices.last.identifier);
      tts.failListing = true;
      final result = await service.prepare(voiceKey: voices.last.key);
      expect(result.voiceCheckFailed, isTrue);
      expect(result.voiceUnavailable, isFalse);
      await expectLater(service.listTurkishVoices(), throwsStateError);
    },
  );

  test('active and paused reading cannot be interrupted by preview; voice changes next start', () async {
    final speech = FakeSpeechService();
    var voice = 'first';
    final controller = ListeningController(
      speechService: speech,
      selectedVoice: () => voice,
    );
    final reading = controller.start('Bir. İki.');
    await Future<void>.delayed(Duration.zero);
    expect(controller.currentSentence, 1);
    voice = 'second';
    await expectLater(controller.previewVoice('second'), throwsStateError);
    expect(speech.stopCalls, 0);
    await controller.pause();
    final stops = speech.stopCalls;
    await expectLater(controller.previewVoice('second'), throwsStateError);
    expect(speech.stopCalls, stops);
    expect(controller.currentSentence, 1);
    await controller.resume();
    await Future<void>.delayed(Duration.zero);
    expect(speech.preparedVoices, ['first']);
    await controller.stop();
    await reading;
    final next = controller.start('Yeni.');
    await Future<void>.delayed(Duration.zero);
    expect(speech.preparedVoices, ['first', 'second']);
    await controller.stop();
    await next;
    controller.dispose();
  });

  test(
    'starting reading cancels preview even during pending preparation',
    () async {
      final speech = FakeSpeechService()..prepareGate = Completer<void>();
      final controller = ListeningController(speechService: speech);
      final preview = controller.previewVoice('voice');
      final reading = controller.start('Metin.');
      speech.prepareGate!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(await preview, SpeechOutcome.stopped);
      expect(speech.spoken, ['Metin.']);
      expect(controller.currentSentence, 1);
      await controller.stop();
      await reading;
      controller.dispose();
    },
  );
}
