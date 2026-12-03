import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reading_assistant/features/image_import/services/text_recognition_service.dart';

void main() {
  test('reads JPEG dimensions with EXIF rotation without pixel decoding', () {
    final image = img.Image(width: 40, height: 20)
      ..exif.imageIfd.orientation = 6;
    final bytes = Uint8List.fromList(img.encodeJpg(image));

    expect(imageDimensionsFromBytes(bytes), (20, 40));
  });

  test('unavailable image metadata does not throw', () {
    expect(imageDimensionsFromBytes(Uint8List(0)), isNull);
  });
}
