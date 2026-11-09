import '../../widgets/app_loading_indicator.dart';
import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';

class ProfilePhotoEditor extends StatefulWidget {
  const ProfilePhotoEditor({super.key, required this.imageBytes});

  final Uint8List imageBytes;

  @override
  State<ProfilePhotoEditor> createState() => _ProfilePhotoEditorState();
}

class _ProfilePhotoEditorState extends State<ProfilePhotoEditor> {
  final CropController _controller = CropController();
  bool _ready = false;
  bool _cropping = false;
  String? _error;

  void _onCropped(CropResult result) {
    if (!mounted) return;
    switch (result) {
      case CropSuccess(:final croppedImage):
        final decoded = img.decodeImage(croppedImage);
        if (decoded == null) {
          setState(() {
            _cropping = false;
            _error = 'Unable to process this photo. Choose another image.';
          });
          return;
        }
        final resized = img.copyResize(decoded, width: 512, height: 512);
        final bytes = Uint8List.fromList(img.encodePng(resized));
        if (bytes.lengthInBytes > 2097152) {
          setState(() {
            _cropping = false;
            _error = 'Photo is too large. Choose another image.';
          });
          return;
        }
        Navigator.of(context).pop(bytes);
      case CropFailure():
        setState(() {
          _cropping = false;
          _error = 'Unable to crop this photo. Choose another image.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit profile photo')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        child: Crop(
                          image: widget.imageBytes,
                          controller: _controller,
                          onCropped: _onCropped,
                          onStatusChanged: (status) {
                            if (mounted) {
                              setState(
                                () => _ready = status == CropStatus.ready,
                              );
                            }
                          },
                          withCircleUi: true,
                          interactive: true,
                          fixCropRect: true,
                          baseColor: context.colors.ink,
                          maskColor: Colors.black54,
                          progressIndicator: const Center(
                            child: AppLoadingIndicator(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: context.colors.red)),
                ],
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: !_ready || _cropping
                      ? null
                      : () {
                          setState(() {
                            _cropping = true;
                            _error = null;
                          });
                          _controller.cropCircle();
                        },
                  icon: const Icon(AppIcons.check),
                  label: Text(_cropping ? 'Preparing photo...' : 'Use photo'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
