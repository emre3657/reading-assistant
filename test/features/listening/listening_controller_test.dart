import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/listening/presentation/listening_controller.dart';
import 'package:reading_assistant/features/listening/services/speech_service.dart';
import 'package:reading_assistant/features/listening/services/sentence_splitter.dart';

import 'fake_speech_service.dart';

// These tests use a fake engine: they check our sequencing and state
// handling, not how a real device engine behaves.
void main() {
  late FakeSpeechService speech;
  late ListeningController controller;

  setUp(() {
    speech = FakeSpeechService();
    controller = ListeningController(speechService: speech);
  });

  tearDown(() => controller.dispose());

  test(
    'sentence-start callback follows speech, not paused navigation or chunks',
    () async {
      final events = <int>[];
      final engine = FakeSpeechService(
        setup: const SpeechSetup(SpeechAvailability.ready, maxInputLength: 10),
      );
      final listening = ListeningController(
        speechService: engine,
        onSentenceStarted: events.add,
      );
      addTearDown(listening.dispose);
      final run = listening.start(
        'Bir. İkinci uzun cümle.',
        initialSentence: 1,
      );
      await pumpEventQueue();
      expect(events, [1]);
      expect(engine.spoken.first, contains('İkinci'));
      engine.finishCurrent();
      await pumpEventQueue();
      expect(events, [1], reason: 'another chunk of the same sentence');
      await listening.pause();
      await listening.previousSentence();
      expect(events, [1], reason: 'paused navigation does not speak');
      await listening.resume();
      await pumpEventQueue();
      expect(events, [1, 0]);
      await listening.stop();
      await run;
    },
  );

  test('reads the given text and completes', () async {
    final run = controller.start('Merhaba dünya.');
    await pumpEventQueue();
    expect(controller.status, ListeningStatus.speaking);
    expect(speech.spoken, ['Merhaba dünya.']);

    speech.finishCurrent();
    await run;
    expect(controller.status, ListeningStatus.completed);
    expect(controller.isActive, isFalse);
    expect(controller.message, 'Okuma tamamlandı.');
  });

  test(
    'excludes approved source ranges without shifting sentence or word offsets',
    () async {
      final text = 'Üst bilgi.\nGövde cümlesi.';
      final headerEnd = text.indexOf('\n');
      final bodyStart = headerEnd + 1;
      final started = <int>[];
      final listening = ListeningController(
        speechService: speech,
        onSentenceStarted: started.add,
      );
      addTearDown(listening.dispose);

      final run = listening.start(
        text,
        excludedRanges: [SentenceSpan(0, headerEnd)],
      );
      await pumpEventQueue();

      expect(speech.spoken, ['Gövde cümlesi.']);
      expect(started, [1]);
      expect(listening.sentenceForText(text), splitSentences(text).last);
      expect(listening.excludedRangesForText(text), [
        SentenceSpan(0, headerEnd),
      ]);
      speech.progress(0, 5);
      expect(
        listening.wordProgress.value,
        SentenceSpan(bodyStart, bodyStart + 5),
      );

      speech.finishCurrent();
      await run;
      expect(listening.status, ListeningStatus.completed);
    },
  );

  test(
    'excludes a range inside a sentence and keeps progress at source offsets',
    () async {
      const text = 'Kısa üst bilgi ile ana cümle.';
      final excludedStart = text.indexOf('üst');
      final excludedEnd = excludedStart + 'üst bilgi'.length;
      final run = controller.start(
        text,
        excludedRanges: [SentenceSpan(excludedStart, excludedEnd)],
      );
      await pumpEventQueue();

      expect(speech.spoken, [text.substring(0, excludedStart)]);
      speech.finishCurrent();
      await pumpEventQueue();
      expect(speech.spoken, [
        text.substring(0, excludedStart),
        text.substring(excludedEnd),
      ]);
      speech.progress(1, 4);
      expect(
        controller.wordForText(text),
        SentenceSpan(excludedEnd + 1, excludedEnd + 4),
      );
      expect(controller.excludedRangesForText(text), [
        SentenceSpan(excludedStart, excludedEnd),
      ]);

      speech.finishCurrent();
      await run;
      expect(controller.status, ListeningStatus.completed);
    },
  );

  test('exclusion across a speech chunk boundary is never spoken', () async {
    speech.setup = const SpeechSetup(
      SpeechAvailability.ready,
      maxInputLength: 10,
    );
    const text = '0123456789ABCDEFGHIJKLMN.';
    const excluded = SentenceSpan(8, 14);
    final run = controller.start(text, excludedRanges: [excluded]);
    await pumpEventQueue();
    expect(controller.excludedRangesForText(text), [excluded]);

    while (controller.isActive) {
      if (speech.isSpeaking) speech.finishCurrent();
      await pumpEventQueue();
    }
    await run;

    expect(
      speech.spoken.join(),
      '${text.substring(0, 8)}${text.substring(14)}',
    );
    expect(speech.spoken.every((chunk) => chunk.length <= 10), isTrue);
    expect(controller.status, ListeningStatus.completed);
  });

  test('pause and resume reread only the current sentence', () async {
    const text = 'Birinci. İkinci.';
    final run = controller.start(text);
    await pumpEventQueue();
    expect(speech.spoken, ['Birinci. ']);

    await controller.pause();
    expect(controller.status, ListeningStatus.paused);
    await controller.resume();
    await pumpEventQueue();
    expect(speech.spoken, ['Birinci. ', 'Birinci. ']);

    speech.finishCurrent();
    await pumpEventQueue();
    expect(speech.spoken.last, 'İkinci.');
    speech.finishCurrent();
    await run;
    expect(controller.status, ListeningStatus.completed);
  });

  test(
    'next and previous sentence controls retain the original index',
    () async {
      const text = 'Birinci. İkinci. Üçüncü.';
      final run = controller.start(text);
      await pumpEventQueue();
      expect(controller.currentSentence, 1);

      await controller.nextSentence();
      await pumpEventQueue();
      expect(controller.currentSentence, 2);
      expect(speech.spoken.last, 'İkinci. ');
      await controller.nextSentence();
      await pumpEventQueue();
      expect(controller.currentSentence, 3);
      expect(speech.spoken.last, 'Üçüncü.');
      await controller.previousSentence();
      await pumpEventQueue();
      expect(controller.currentSentence, 2);
      expect(speech.spoken.last, 'İkinci. ');

      speech.finishCurrent();
      await pumpEventQueue();
      speech.finishCurrent();
      await run;
      expect(controller.status, ListeningStatus.completed);
    },
  );

  test('does not read empty or whitespace-only text', () async {
    await controller.start('');
    await controller.start(' \n\t ');
    expect(speech.prepareCalls, 0);
    expect(speech.spoken, isEmpty);
    expect(controller.status, ListeningStatus.idle);
    expect(controller.message, 'Okunacak metin yok.');
  });

  test('shows how to install a voice when no offline Turkish voice', () async {
    speech.setup = const SpeechSetup(SpeechAvailability.noOfflineTurkishVoice);
    await controller.start('Merhaba');
    expect(controller.status, ListeningStatus.failed);
    expect(controller.message, contains('internet gerektirmeyen Türkçe ses'));
    expect(controller.message, contains('Türkçe sesi yükleyin'));
    expect(speech.spoken, isEmpty);
  });

  test('a failing preparation shows a Turkish error', () async {
    speech.prepareError = Exception('no engine');
    await controller.start('Merhaba');
    expect(controller.status, ListeningStatus.failed);
    expect(controller.message, contains('Sesli okuma başlatılamadı'));
  });

  test('ignores a second start while active', () async {
    final first = controller.start('Bir');
    await pumpEventQueue();
    await controller.start('İki');
    expect(speech.prepareCalls, 1);
    expect(speech.spoken, ['Bir']);

    speech.finishCurrent();
    await first;
  });

  test('starts are ignored during the starting phase too', () async {
    speech.prepareGate = Completer<void>();
    final first = controller.start('Bir');
    expect(controller.status, ListeningStatus.starting);
    await controller.start('İki');
    expect(speech.prepareCalls, 1);

    speech.prepareGate!.complete();
    await pumpEventQueue();
    speech.finishCurrent();
    await first;
    expect(speech.spoken, ['Bir']);
  });

  test('an engine error ends in failed and stops the engine', () async {
    final run = controller.start('Merhaba');
    await pumpEventQueue();
    speech.failCurrent();
    await run;
    expect(controller.status, ListeningStatus.failed);
    expect(controller.message, contains('hata oluştu'));
    expect(speech.stopCalls, 1);
  });

  test(
    'a platform interruption we did not ask for is shown as failed',
    () async {
      final run = controller.start('Merhaba');
      await pumpEventQueue();
      speech.interruptCurrent();
      await run;
      expect(controller.status, ListeningStatus.failed);
      expect(controller.message, 'Sesli okuma kesildi.');
    },
  );

  test('long text is read in order, piece by piece', () async {
    final text = List.generate(
      400,
      (i) => 'Cümle numarası $i burada.',
    ).join(' ');
    final run = controller.start(text);
    await pumpEventQueue();

    var pieces = 0;
    while (speech.isSpeaking) {
      pieces++;
      speech.finishCurrent();
      await pumpEventQueue();
    }
    await run;
    expect(pieces, greaterThan(1));
    expect(speech.spoken.join(), text);
    expect(
      speech.spoken.every(
        (c) => c.length <= ListeningController.preferredChunkLength,
      ),
      isTrue,
    );
    expect(controller.status, ListeningStatus.completed);
  });

  test('the platform input limit lowers the piece size', () async {
    speech.setup = const SpeechSetup(
      SpeechAvailability.ready,
      maxInputLength: 50,
    );
    final text = 'Kısa cümle bir. ' * 10;
    final run = controller.start(text);
    await pumpEventQueue();
    while (speech.isSpeaking) {
      speech.finishCurrent();
      await pumpEventQueue();
    }
    await run;
    expect(speech.spoken.every((c) => c.length <= 50), isTrue);
    expect(speech.spoken.join(), text);
  });

  test('stop ends the session and the next piece never starts', () async {
    final text = '${'a' * 900} ${'b' * 900}';
    final run = controller.start(text);
    await pumpEventQueue();
    expect(speech.spoken, hasLength(1));

    await controller.stop();
    await run;
    await pumpEventQueue();
    expect(speech.spoken, hasLength(1));
    expect(speech.stopCalls, 1);
    expect(controller.status, ListeningStatus.idle);
    expect(controller.isActive, isFalse);
  });

  test('stop during preparation prevents speaking', () async {
    speech.prepareGate = Completer<void>();
    final run = controller.start('Merhaba');
    expect(controller.canStop, isTrue);
    final stopping = controller.stop();
    expect(controller.status, ListeningStatus.stopping);
    speech.prepareGate!.complete();
    await stopping;
    await run;
    expect(speech.spoken, isEmpty);
    expect(controller.status, ListeningStatus.idle);
  });

  test('a second stop while stopping is ignored', () async {
    final run = controller.start('Merhaba');
    await pumpEventQueue();
    final first = controller.stop();
    await controller.stop();
    await first;
    await run;
    expect(speech.stopCalls, 1);
  });

  test('restart after stop reads from the beginning', () async {
    var run = controller.start('Birinci cümle. İkinci cümle.');
    await pumpEventQueue();
    await controller.stop();
    await run;

    run = controller.start('Birinci cümle. İkinci cümle.');
    await pumpEventQueue();
    expect(speech.spoken, ['Birinci cümle. ', 'Birinci cümle. ']);
    speech.finishCurrent();
    await pumpEventQueue();
    speech.finishCurrent();
    await run;
  });

  test('a late result of a stopped session does not touch a new one', () async {
    final first = controller.start('Eski');
    await pumpEventQueue();
    await controller.stop();

    final second = controller.start('Yeni');
    await pumpEventQueue();
    await first;
    expect(controller.status, ListeningStatus.speaking);
    expect(speech.spoken, ['Eski', 'Yeni']);

    speech.finishCurrent();
    await second;
    expect(controller.status, ListeningStatus.completed);
  });

  test('a failing stop is reported', () async {
    speech.stopError = Exception('stop failed');
    final run = controller.start('Merhaba');
    await pumpEventQueue();
    await controller.stop();
    await run;
    expect(controller.status, ListeningStatus.failed);
    expect(controller.message, contains('durdurulamadı'));
    expect(controller.isActive, isFalse);
  });

  test('dispose stops the engine and later results change nothing', () async {
    final run = controller.start('Merhaba');
    await pumpEventQueue();
    var notified = 0;
    controller.addListener(() => notified++);

    controller.dispose();
    speech.finishCurrent();
    await run;
    await pumpEventQueue();

    expect(notified, 0);
    expect(speech.stopCalls, 1);
    expect(controller.status, ListeningStatus.speaking);
  });

  test('dispose during preparation never speaks', () async {
    speech.prepareGate = Completer<void>();
    final run = controller.start('Merhaba');
    controller.dispose();
    speech.prepareGate!.complete();
    await run;
    expect(speech.spoken, isEmpty);
  });

  test('a failing stop during dispose is swallowed', () async {
    speech.stopError = Exception('stop failed');
    final run = controller.start('Merhaba');
    await pumpEventQueue();
    controller.dispose();
    await pumpEventQueue();
    await run;
  });
}
