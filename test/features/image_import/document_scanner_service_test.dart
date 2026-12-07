import 'dart:async';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/document_scanner_service.dart';

class _Scanner extends CunningDocumentScannerPlatform {
  ScanResult? result;
  Completer<ScanResult?>? gate;
  int? limit;
  ScannerSource? source;
  ScanOutput? output;
  AndroidScannerMode? mode;
  bool removeFiles = true;

  @override
  Future<ScanResult?> scanDocuments({
    required int noOfPages,
    required ScannerSource scannerSource,
    required ScanOutput output,
    required AndroidScannerMode androidScannerMode,
    IosScannerOptions? iosScannerOptions,
  }) async {
    limit = noOfPages;
    source = scannerSource;
    this.output = output;
    mode = androidScannerMode;
    return gate == null ? result : gate!.future;
  }

  @override
  Future<void> cleanCache() async {
    if (!removeFiles) return;
    for (final path in result?.images ?? <String>[]) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late _Scanner scanner;
  late CunningDocumentScannerPlatform original;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('scanner_test_');
    scanner = _Scanner();
    original = CunningDocumentScannerPlatform.instance;
    CunningDocumentScannerPlatform.instance = scanner;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
  });

  tearDown(() async {
    CunningDocumentScannerPlatform.instance = original;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'copies bytes before plugin cleanup and retains until last owner',
    () async {
      final source = File('${root.path}${Platform.pathSeparator}page.png');
      await source.writeAsBytes([1, 2, 3, 4]);
      scanner.result = ScanResult(images: [source.path], discardedPages: 2);

      final result = (await const DocumentScannerService().scan(limit: 3))!;
      expect(scanner.limit, 3);
      expect(scanner.source, ScannerSource.camera);
      expect(scanner.output, ScanOutput.images);
      expect(scanner.mode, AndroidScannerMode.full);
      expect(result.discardedPages, 2);
      expect(await source.exists(), isFalse);
      final image = result.images.single;
      expect(await File(image.path).readAsBytes(), [1, 2, 3, 4]);
      image.retain();
      await result.release();
      expect(await File(image.path).exists(), isTrue);
      await image.release();
      expect(await File(image.path).exists(), isFalse);
    },
  );

  test(
    'cancel does not produce a result and simultaneous scan is blocked',
    () async {
      scanner.gate = Completer<ScanResult?>();
      final pending = const DocumentScannerService().scan(limit: 1);
      await expectLater(
        const DocumentScannerService().scan(limit: 1),
        throwsStateError,
      );
      scanner.gate!.complete(null);
      expect(await pending, isNull);
    },
  );

  test('copy failure removes partial owned copies', () async {
    final source = File('${root.path}${Platform.pathSeparator}page.jpg');
    await source.writeAsBytes([7]);
    scanner.result = ScanResult(
      images: [source.path, '${root.path}${Platform.pathSeparator}missing.jpg'],
    );
    await expectLater(
      const DocumentScannerService().scan(limit: 2),
      throwsA(isA<FileSystemException>()),
    );
    expect(root.listSync(), isEmpty);
  });

  test('failed plugin cleanup is not reported as a successful scan', () async {
    final source = File('${root.path}${Platform.pathSeparator}page.jpg');
    await source.writeAsBytes([7]);
    scanner.result = ScanResult(images: [source.path]);
    scanner.removeFiles = false;
    await expectLater(
      const DocumentScannerService().scan(limit: 1),
      throwsA(isA<FileSystemException>()),
    );
    expect(await source.exists(), isTrue);
    expect(root.listSync(), hasLength(1));
  });
}
