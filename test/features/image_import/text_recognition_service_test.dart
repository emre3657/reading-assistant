import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_text_formatter.dart';
import 'package:reading_assistant/features/image_import/services/text_recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const android = MethodChannel(
    'com.emreekincidev.reading_assistant/paddle_ocr',
  );
  const mlKit = MethodChannel('google_mlkit_text_recognizer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(android, null);
    messenger.setMockMethodCallHandler(mlKit, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Android preserves ordered Turkish lines and source geometry', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(android, (call) async {
      expect(call.method, 'recognize');
      expect(call.arguments, {'path': 'page.png'});
      return [
        {'text': 'İçi güzel', 'left': 12, 'top': 34, 'right': 90, 'bottom': 50},
        {'text': 'Şğü çöl', 'left': 14.5, 'top': 52, 'right': 95, 'bottom': 69},
      ];
    });

    final result = await const TextRecognitionService().recognizeText(
      'page.png',
    );
    expect(result.text, 'İçi güzel\nŞğü çöl');
    expect(result.lines.map((line) => line.blockIndex), [0, 0]);
    expect(result.lines.last.left, 14.5);
    expect(result.lines.last.bottom, 69);
  });

  test(
    'Android accepts an empty result and rejects invalid geometry',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(android, (_) async => <Object>[]);
      expect(
        (await const TextRecognitionService().recognizeText('blank.png')).text,
        '',
      );

      messenger.setMockMethodCallHandler(
        android,
        (_) async => [
          {'text': 'Satır', 'left': 5, 'top': 1, 'right': 5, 'bottom': 9},
        ],
      );
      await expectLater(
        const TextRecognitionService().recognizeText('bad.png'),
        throwsFormatException,
      );
    },
  );

  test('Android native errors are propagated', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(android, (_) async {
      throw PlatformException(code: 'ocr_failed', message: 'Hata');
    });
    await expectLater(
      const TextRecognitionService().recognizeText('bad.png'),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'Android synthetic block keeps paragraph geometry without fake headings',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(
        android,
        (_) async => [
          for (var i = 0; i < 7; i++)
            {
              'text': [
                'Bir satır',
                'İkinci satır',
                'Ortada başlık',
                'Dördüncü satır.',
                'Yeni paragraf',
                'Altıncı satır',
                'Son satır',
              ][i],
              'left': i == 2 ? 30 : (i == 4 ? 10 : 0),
              'top': i * 20,
              'right': i == 2 ? 70 : 100,
              'bottom': i * 20 + 10,
            },
        ],
      );

      final result = await const TextRecognitionService().recognizeText(
        'page.png',
      );
      final formatted = joinOcrResult(result);
      expect(formatted, contains('İkinci satır Ortada başlık Dördüncü satır.'));
      expect(formatted, contains('Dördüncü satır.\n\nYeni paragraf'));
    },
  );

  test('iOS still calls and closes the Latin ML Kit recognizer', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(mlKit, (call) async {
      calls.add(call.method);
      if (call.method == 'vision#startTextRecognizer') {
        expect((call.arguments as Map)['script'], 0);
        return {'text': '', 'blocks': <Object>[]};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(android, (_) async {
      fail('iOS must not use the Android channel');
    });

    final result = await const TextRecognitionService().recognizeText(
      'page.png',
    );
    expect(result.text, '');
    expect(calls, ['vision#startTextRecognizer', 'vision#closeTextRecognizer']);
  });
}
