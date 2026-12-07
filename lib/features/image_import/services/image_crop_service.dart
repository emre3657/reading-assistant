import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'crop_geometry.dart';
import 'owned_image.dart';

class OwnedCrop implements OwnedImage {
  OwnedCrop._(this.path, this._directory);

  @override
  final String path;
  final Directory _directory;
  int _references = 1;

  @override
  OwnedCrop retain() {
    if (_references <= 0) throw StateError('Crop has already been released');
    _references++;
    return this;
  }

  @override
  Future<void> release() async {
    if (_references <= 0) throw StateError('Crop has already been released');
    _references--;
    if (_references == 0) {
      try {
        await _directory.delete(recursive: true);
      } on FileSystemException catch (error, stack) {
        debugPrint('Kırpılmış görsel temizlenemedi: $error\n$stack');
      }
    }
  }
}

class ImageCropService {
  const ImageCropService();

  Future<OwnedCrop> createCrop(
    String sourcePath,
    int quarterTurns,
    CropQuad bounds,
  ) async {
    if (!bounds.isValid) {
      throw ArgumentError.value(bounds, 'bounds');
    }
    final directory = await Directory.systemTemp.createTemp(
      'reading_assistant_crop_',
    );
    final path = '${directory.path}${Platform.pathSeparator}crop.png';
    try {
      await Isolate.run(
        () => _cropToFile(sourcePath, path, quarterTurns, bounds),
      );
      return OwnedCrop._(path, directory);
    } catch (error, stack) {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException catch (cleanupError, cleanupStack) {
        debugPrint(
          'Kırpma dosyası temizlenemedi: $cleanupError\n$cleanupStack',
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
  }
}

void _cropToFile(String sourcePath, String path, int turns, CropQuad bounds) {
  final decoded = img.decodeImage(File(sourcePath).readAsBytesSync());
  if (decoded == null) throw const FormatException('Unsupported image');
  final oriented = img.bakeOrientation(decoded);
  final rotated = turns % 4 == 0
      ? oriented
      : img.copyRotate(oriented, angle: (turns % 4) * 90);
  final size = cropOutputSize(bounds, rotated.width, rotated.height);
  final width = size.width.toInt();
  final height = size.height.toInt();
  final transform = CropHomography(bounds);
  final source = rotated.hasPalette ? rotated.convert(numChannels: 4) : rotated;
  final cropped = img.Image(
    width: width,
    height: height,
    format: source.format,
    numChannels: source.numChannels,
    iccp: source.iccProfile,
  );
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final point = transform.map((x + .5) / width, (y + .5) / height);
      final sx = (point.dx * source.width - .5).clamp(0.0, source.width - 1.0);
      final sy = (point.dy * source.height - .5).clamp(
        0.0,
        source.height - 1.0,
      );
      cropped.setPixel(
        x,
        y,
        source.getPixelInterpolate(
          sx,
          sy,
          interpolation: img.Interpolation.linear,
        ),
      );
    }
  }
  File(path).writeAsBytesSync(img.encodePng(cropped));
}
