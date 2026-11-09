import 'dart:typed_data';

import '../models/screen_photo_check.dart';
import 'screen_photo_analyzer_stub.dart'
    if (dart.library.io) 'screen_photo_analyzer_native.dart'
    as platform;

abstract class ScreenPhotoAnalyzer {
  Future<ScreenPhotoResult> analyze(Uint8List jpeg, {required String category});
}

ScreenPhotoAnalyzer createScreenPhotoAnalyzer() => platform.createAnalyzer();
