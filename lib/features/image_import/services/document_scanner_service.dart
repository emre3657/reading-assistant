import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'owned_image.dart';

class ScannedImage implements OwnedImage {
  ScannedImage._(this.path, this._directory);

  @override
  final String path;
  final Directory _directory;
  int _references = 1;

  @override
  ScannedImage retain() {
    if (_references <= 0) throw StateError('Scan has already been released');
    _references++;
    return this;
  }

  @override
  Future<void> release() async {
    if (_references <= 0) throw StateError('Scan has already been released');
    _references--;
    if (_references == 0) {
      try {
        await _directory.delete(recursive: true);
      } on FileSystemException catch (error, stack) {
        debugPrint('Tarama kopyası temizlenemedi: $error\n$stack');
      }
    }
  }
}

class ScannedImages {
  const ScannedImages(this.images, this.discardedPages);

  final List<ScannedImage> images;
  final int discardedPages;

  Future<void> release() async {
    for (final image in images) {
      await image.release();
    }
  }
}

class DocumentScannerService {
  const DocumentScannerService();

  static bool _active = false;

  Future<ScannedImages?> scan({required int limit}) async {
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    if (_active) throw StateError('Another scan is in progress');
    _active = true;
    final copies = <ScannedImage>[];
    ScanResult? result;
    Object? failure;
    StackTrace? failureStack;
    try {
      try {
        result = await CunningDocumentScanner.scanDocuments(
          noOfPages: limit,
          scannerSource: ScannerSource.camera,
          output: ScanOutput.images,
          androidScannerMode: AndroidScannerMode.full,
        );
        if (result != null) {
          if (result.images.isEmpty || result.images.length > limit) {
            throw const FormatException('Invalid scanner result');
          }
          final root = await getTemporaryDirectory();
          for (final path in result.images) {
            final directory = await root.createTemp('reading_assistant_scan_');
            final extension = path.toLowerCase().endsWith('.png')
                ? 'png'
                : 'jpg';
            final target = File(
              '${directory.path}${Platform.pathSeparator}scan.$extension',
            );
            final copy = ScannedImage._(target.path, directory);
            copies.add(copy);
            await File(path).copy(target.path);
            if (await target.length() == 0) {
              throw const FormatException('Empty scanner image');
            }
          }
        }
      } on Object catch (error, stack) {
        failure = error;
        failureStack = stack;
      }
      try {
        await CunningDocumentScanner.cleanCache();
        for (final path in result?.images ?? <String>[]) {
          if (await File(path).exists()) {
            throw FileSystemException('Scanner output was not removed', path);
          }
        }
      } on Object catch (error, stack) {
        debugPrint('Tarayıcı dosyaları temizlenemedi: $error\n$stack');
        failure ??= error;
        failureStack ??= stack;
      }
      if (failure != null) {
        for (final copy in copies) {
          await copy.release();
        }
        Error.throwWithStackTrace(failure, failureStack!);
      }
      return result == null
          ? null
          : ScannedImages(List.unmodifiable(copies), result.discardedPages);
    } finally {
      _active = false;
    }
  }
}
