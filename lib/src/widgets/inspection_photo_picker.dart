import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'app_notice.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import '../services/home_collection_store.dart';

Future<List<Uint8List>> pickInspectionPhotos(
  BuildContext context,
  int remaining,
) async {
  if (remaining < 1) return [];
  final source = await showEcoSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(
              remaining == 1
                  ? 'Choose photo'
                  : 'Choose up to $remaining photos',
            ),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return [];
  final picker = ImagePicker();
  final List<XFile> files;
  if (source == ImageSource.gallery && remaining > 1) {
    files = await picker.pickMultiImage(
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
      limit: remaining,
    );
  } else {
    final file = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    files = [?file];
  }
  if (files.length > remaining) {
    throw CollectionException('Choose up to $remaining photos.');
  }
  final photos = <Uint8List>[];
  for (final file in files) {
    if (await file.length() > 12 * 1024 * 1024) {
      throw const CollectionException('Choose a photo smaller than 12 MB.');
    }
    final decoded = img.decodeImage(await file.readAsBytes());
    if (decoded == null) {
      throw const CollectionException('This photo could not be opened.');
    }
    final resized = decoded.width > 1280
        ? img.copyResize(decoded, width: 1280)
        : decoded;
    final jpeg = Uint8List.fromList(img.encodeJpg(resized, quality: 78));
    if (jpeg.length > 4194304) {
      throw const CollectionException('Choose a smaller photo.');
    }
    photos.add(jpeg);
  }
  return photos;
}
