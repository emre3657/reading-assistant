abstract interface class OwnedImage {
  String get path;
  OwnedImage retain();
  Future<void> release();
}
