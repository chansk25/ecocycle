import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/home_collection_data.dart';
import '../screens/customer/profile_photo_editor.dart';
import '../services/collector_work_photo_store.dart';
import '../services/error_messages.dart';
import 'account_avatar.dart';
import 'app_notice.dart';

CollectorWorkPhotoStore get _store =>
    CollectorWorkPhotoStore(Supabase.instance.client);

class CollectorWorkAvatar extends StatefulWidget {
  const CollectorWorkAvatar({
    super.key,
    required this.name,
    this.path,
    this.size = 44,
    this.light = false,
    this.onEdit,
    this.load,
  });
  final String name;
  final String? path;
  final double size;
  final bool light;
  final VoidCallback? onEdit;
  final Future<Uint8List> Function(String)? load;

  @override
  State<CollectorWorkAvatar> createState() => _CollectorWorkAvatarState();
}

class _CollectorWorkAvatarState extends State<CollectorWorkAvatar> {
  Future<Uint8List>? _bytes;
  DialogRoute<void>? _preview;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(CollectorWorkAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.name != widget.name) {
      _closePreview();
      _read();
    }
  }

  void _read() {
    final path = widget.path;
    _bytes = path == null ? null : (widget.load ?? _store.download)(path);
  }

  void _closePreview() {
    final route = _preview;
    _preview = null;
    // A reassignment can arrive while the photo is open or the list is rebuilding.
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  @override
  void dispose() {
    _closePreview();
    super.dispose();
  }

  Future<void> _zoom(Uint8List bytes) async {
    final name = widget.name;
    final route = DialogRoute<void>(
      context: context,
      builder: (_) => EcoDialog(
        title: Text(name),
        content: InteractiveViewer(
          maxScale: 4,
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            semanticLabel: 'Work photo of $name',
          ),
        ),
      ),
    );
    _preview = route;
    await Navigator.of(context, rootNavigator: true).push(route);
    if (identical(_preview, route)) _preview = null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    key: ValueKey(widget.path),
    future: _bytes,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final edit = widget.onEdit;
      final label = edit != null
          ? 'Edit work photo'
          : 'Work photo of ${widget.name}';
      final avatar = AccountAvatar(
        name: widget.name,
        size: widget.size,
        light: widget.light,
        semanticLabel: label,
        image: data == null ? null : MemoryImage(data),
        onTap:
            edit ??
            (data != null
                ? () => _zoom(data)
                : snapshot.hasError
                ? () => setState(_read)
                : null),
      );
      if (edit == null) return avatar;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            right: -2,
            bottom: -2,
            child: IgnorePointer(
              child: CircleAvatar(
                radius: 10,
                backgroundColor: Theme.of(context).colorScheme.surface,
                child: Icon(
                  Icons.camera_alt,
                  size: 13,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class PickupCollectorIdentity extends StatelessWidget {
  const PickupCollectorIdentity({
    super.key,
    required this.name,
    this.vehicle,
    this.photo,
    this.handover = false,
  });
  final String name;
  final String? vehicle;
  final String? photo;
  final bool handover;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CollectorWorkAvatar(name: name, path: photo, size: 50),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assigned collector',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (vehicle?.trim().isNotEmpty == true)
                    Wrap(
                      spacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(
                          Icons.directions_car_outlined,
                          size: 16,
                          semanticLabel: 'Vehicle',
                        ),
                        Text(vehicle!),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
        if (handover) ...[
          const SizedBox(height: 8),
          Text(
            photo == null
                ? 'Check the collector’s name and vehicle number before showing your handover code.'
                : 'Check the collector’s photo and vehicle number before showing your handover code.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class CollectorPhotoEditorButton extends StatefulWidget {
  const CollectorPhotoEditorButton({
    super.key,
    required this.profile,
    required this.onChanged,
    this.store,
  });
  final CollectorAccount profile;
  final CollectorWorkPhotoStore? store;
  final VoidCallback onChanged;
  @override
  State<CollectorPhotoEditorButton> createState() =>
      _CollectorPhotoEditorButtonState();
}

class _CollectorPhotoEditorButtonState
    extends State<CollectorPhotoEditorButton> {
  bool _busy = false;

  Future<void> _edit() async {
    if (_busy || widget.profile.pendingPhoto != null) return;
    setState(() => _busy = true);
    try {
      final source = await showEcoSheet<ImageSource>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EcoSheetHeader('Collector work photo'),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'Choose a clear front-facing photo. An administrator reviews it before customers with an assigned pickup can see it.',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take photo'),
                onTap: () => Navigator.pop(sheet, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                subtitle: const Text(
                  'Select a photo, then tap Done if prompted.',
                ),
                onTap: () => Navigator.pop(sheet, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
      if (source == null || !mounted) return;
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 12 * 1024 * 1024) {
        throw const FormatException('Choose a photo smaller than 12 MB.');
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final png = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(
          builder: (_) => ProfilePhotoEditor(imageBytes: bytes),
        ),
      );
      if (png == null || !mounted) return;
      await (widget.store ?? _store).submit(png);
      if (mounted) {
        AppNotice.show(context, 'Work photo submitted for admin review.');
        widget.onChanged();
      }
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          friendlyErrorMessage(error),
          kind: NoticeKind.error,
        );
        widget.onChanged();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CollectorWorkAvatar(
    name: widget.profile.name,
    path: widget.profile.pendingPhoto ?? widget.profile.approvedPhoto,
    load: widget.store?.download,
    size: 52,
    light: true,
    onEdit: widget.profile.pendingPhoto == null && !_busy ? _edit : null,
  );
}

Future<Uint8List> _loadReviewImage(
  CollectorWorkPhotoStore store,
  String path,
) async {
  final bytes = await store.download(path);
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    frame.image.dispose();
  } finally {
    codec.dispose();
  }
  return bytes;
}

Future<void> reviewCollectorPhoto(
  BuildContext context,
  CollectorAccount collector, {
  required VoidCallback onChanged,
  CollectorWorkPhotoStore? store,
}) async {
  final path = collector.pendingPhoto;
  if (path == null) return;
  final photos = store ?? _store;
  var preview = _loadReviewImage(photos, path);
  // The dialog subscribes on its first frame, even if Storage responds immediately.
  preview.ignore();
  final approve = await showEcoDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, update) => FutureBuilder<Uint8List>(
        future: preview,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          return EcoDialog(
            title: Text('Review work photo · ${collector.name}'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (snapshot.hasError) ...[
                  const Text(
                    'The photo could not be displayed. Retry or request a new photo.',
                  ),
                  TextButton(
                    onPressed: () => update(() {
                      preview = _loadReviewImage(photos, path);
                      preview.ignore();
                    }),
                    child: const Text('Retry'),
                  ),
                ] else if (bytes == null)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  SizedBox(
                    height: 240,
                    child: InteractiveViewer(
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Verify that the photo clearly shows this collector before sharing it with assigned customers.',
                  ),
                ],
              ],
            ),
            actions: [
              OutlinedButton(
                onPressed: snapshot.connectionState == ConnectionState.done
                    ? () => Navigator.pop(dialog, false)
                    : null,
                child: const Text('Request new photo'),
              ),
              FilledButton(
                onPressed: bytes == null
                    ? null
                    : () => Navigator.pop(dialog, true),
                child: const Text('Approve photo'),
              ),
            ],
          );
        },
      ),
    ),
  );
  if (approve == null || !context.mounted) return;
  try {
    await photos.review(collector.collectorId, path, approve: approve);
    if (context.mounted) {
      AppNotice.show(
        context,
        approve ? 'Work photo approved.' : 'New work photo requested.',
      );
    }
  } catch (error) {
    if (context.mounted) {
      AppNotice.show(
        context,
        friendlyErrorMessage(error),
        kind: NoticeKind.error,
      );
    }
  } finally {
    if (context.mounted) onChanged();
  }
}
