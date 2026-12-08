import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reading_assistant/features/listening/presentation/listening_controller.dart';
import 'package:reading_assistant/features/listening/presentation/reading_preferences.dart';
import 'package:reading_assistant/features/listening/presentation/reading_settings_dialog.dart';
import 'package:reading_assistant/features/listening/services/speech_service.dart';

import 'fake_preferences_store.dart';
import 'fake_speech_service.dart';

const voice = SpeechVoice(
  name: 'tr-tr-local',
  locale: 'tr-TR',
  platform: 'android',
  engine: 'engine',
);

Future<void> showSettings(
  WidgetTester tester,
  ReadingPreferences preferences,
  ListeningController listening,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showReadingSettings(
              context,
              preferences: preferences,
              listening: listening,
            ),
            child: const Text('Ayarlar'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Ayarlar'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('closing waits for an in-flight preview before returning', (
    tester,
  ) async {
    final prefs = ReadingPreferences(store: FakePreferencesStore());
    await prefs.load();
    final speech = FakeSpeechService()
      ..voices = [voice]
      ..prepareGate = Completer<void>();
    final controller = ListeningController(speechService: speech);
    await showSettings(tester, prefs, controller);
    final sample = find.text('Örneği dinle').last;
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pump();
    await tester.tap(find.text('Kapat'));
    await tester.tap(find.text('Kapat'));
    await tester.pump();
    expect(find.text('Görünüm ve sesli okuma'), findsOneWidget);
    speech.prepareGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Görünüm ve sesli okuma'), findsNothing);
    expect(speech.spoken, isEmpty);
    expect(speech.stopCalls, 1);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('voice choices remain usable with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final prefs = ReadingPreferences(store: FakePreferencesStore());
    await prefs.load();
    final speech = FakeSpeechService()..voices = [voice];
    final controller = ListeningController(speechService: speech);
    await showSettings(tester, prefs, controller);
    await tester.ensureVisible(find.text('Türkçe ses 1'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('same-name iOS voices have distinguishable labels', (
    tester,
  ) async {
    final prefs = ReadingPreferences(store: FakePreferencesStore());
    await prefs.load();
    final speech = FakeSpeechService()
      ..voices = [
        const SpeechVoice(
          name: 'Aylin',
          locale: 'tr-TR',
          platform: 'iOS',
          engine: 'ios',
          identifier: 'one',
        ),
        const SpeechVoice(
          name: 'Aylin',
          locale: 'tr-TR',
          platform: 'iOS',
          engine: 'ios',
          identifier: 'two',
        ),
      ];
    final controller = ListeningController(speechService: speech);
    await showSettings(tester, prefs, controller);
    expect(find.text('Aylin (1)'), findsOneWidget);
    expect(find.text('Aylin (2)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('preview failure is shown without changing the choice', (
    tester,
  ) async {
    final prefs = ReadingPreferences(store: FakePreferencesStore());
    await prefs.load();
    final speech = FakeSpeechService()
      ..voices = [voice]
      ..prepareError = StateError('engine');
    final controller = ListeningController(speechService: speech);
    await showSettings(tester, prefs, controller);
    await tester.ensureVisible(find.text('Türkçe ses 1'));
    await tester.tap(find.text('Türkçe ses 1'));
    await tester.pumpAndSettle();
    final sample = find.text('Örneği dinle').last;
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pumpAndSettle();
    expect(
      find.text('Ses örneği dinletilemedi. Tekrar deneyebilirsin.'),
      findsOneWidget,
    );
    expect(prefs.deviceVoice, voice.key);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('choose and sample an available voice without changing reading', (
    tester,
  ) async {
    final store = FakePreferencesStore();
    final prefs = ReadingPreferences(store: store);
    await prefs.load();
    final speech = FakeSpeechService()..voices = [voice];
    final controller = ListeningController(
      speechService: speech,
      selectedVoice: () => prefs.deviceVoice,
    );
    await showSettings(tester, prefs, controller);
    await tester.ensureVisible(find.text('Türkçe ses 1'));
    await tester.tap(find.text('Türkçe ses 1'));
    await tester.pumpAndSettle();
    await prefs.pendingWrites;
    expect(store.deviceVoice, voice.key);
    final sample = find.text('Örneği dinle').last;
    await tester.ensureVisible(sample);
    await tester.tap(sample);
    await tester.pump();
    expect(speech.preparedVoices, [voice.key]);
    expect(speech.spoken, [ListeningController.voiceSample]);
    expect(controller.currentSentence, 0);
    speech.finishCurrent();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kapat'));
    await tester.pumpAndSettle();
    final reading = controller.start('Bir.');
    await tester.pump();
    await showSettings(tester, prefs, controller);
    expect(
      find.text('Örnek dinlemek için önce okumayı durdur.'),
      findsOneWidget,
    );
    final buttons = tester.widgetList<TextButton>(
      find.widgetWithText(TextButton, 'Örneği dinle'),
    );
    expect(buttons.every((button) => button.onPressed == null), isTrue);
    expect(controller.currentSentence, 1);
    await controller.stop();
    await reading;
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'missing voice falls back while listing error preserves selection',
    (tester) async {
      final store = FakePreferencesStore()..deviceVoice = voice.key;
      final prefs = ReadingPreferences(store: store);
      await prefs.load();
      final speech = FakeSpeechService()..voicesError = StateError('offline');
      final controller = ListeningController(speechService: speech);
      await showSettings(tester, prefs, controller);
      expect(
        find.text('Sesler yüklenemedi. Tekrar deneyebilirsin.'),
        findsOneWidget,
      );
      expect(prefs.deviceVoice, voice.key);
      speech.voicesError = null;
      await tester.ensureVisible(find.text('Tekrar dene'));
      await tester.tap(find.text('Tekrar dene'));
      await tester.pumpAndSettle();
      expect(
        find.text('Seçilen ses bulunamadı. Sistem varsayılanı kullanılacak.'),
        findsOneWidget,
      );
      expect(prefs.deviceVoice, isNull);
      await prefs.pendingWrites;
      expect(store.deviceVoice, isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
