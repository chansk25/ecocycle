import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

String previewDirectory(String group) {
  final root =
      Platform.environment['ECOCYCLE_QA_ARTIFACT_ROOT'] ??
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts';
  return '$root/$group';
}

/// Read the SDK this checkout actually resolved, including FVM and custom SDKs.
Future<void> loadPreviewFonts() async {
  final config = File('.dart_tool/package_config.json').absolute;
  final packages =
      (jsonDecode(await config.readAsString()) as Map)['packages'] as List;
  final flutter = packages.firstWhere((p) => p['name'] == 'flutter');
  final package = config.uri.resolve(flutter['rootUri'] as String);
  final sdkPackage = Directory.fromUri(package);
  final fonts = Directory(
    '${sdkPackage.parent.parent.path}/bin/cache/artifacts/material_fonts',
  );
  for (final family in ['Roboto', 'Ahem']) {
    final loader = FontLoader(family);
    for (final face in ['regular', 'medium', 'bold', 'black']) {
      loader.addFont(
        File(
          '${fonts.path}/roboto-$face.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
  await (FontLoader('MaterialIcons')..addFont(
        File(
          '${fonts.path}/materialicons-regular.otf',
        ).readAsBytes().then(ByteData.sublistView),
      ))
      .load();
  await (FontLoader(
    'PlusJakartaSans',
  )..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
  await (FontLoader('packages/flutter_boxicons/Boxicons')..addFont(
        rootBundle.load('packages/flutter_boxicons/fonts/Boxicons.ttf'),
      ))
      .load();
}
