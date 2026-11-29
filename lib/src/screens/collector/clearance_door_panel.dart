import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../services/bin_clearance_store.dart';
import '../../services/error_messages.dart';
import '../../widgets/app_widgets.dart' show ecoActionOutline;

Uint8List _cameraJpeg(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException(
      'The camera photo could not be read. Please retake it as a JPEG.',
    );
  }
  return img.encodeJpg(img.bakeOrientation(decoded), quality: 82);
}

class ClearanceDoorPanel extends StatefulWidget {
  const ClearanceDoorPanel({
    super.key,
    required this.task,
    required this.store,
    required this.manualActions,
    required this.onClosed,
    required this.refreshVersion,
    this.pickPhoto,
  });
  final BinClearance task;
  final ClearanceStore store;
  final Widget manualActions;
  final Future<void> Function() onClosed;
  final int refreshVersion;
  final Future<XFile?> Function(ImageSource)? pickPhoto;
  @override
  State<ClearanceDoorPanel> createState() => _ClearanceDoorPanelState();
}

class _ClearanceDoorPanelState extends State<ClearanceDoorPanel>
    with WidgetsBindingObserver {
  Timer? _poll;
  ClearanceDoorState? _state;
  String? _readError,
      _actionError,
      _photoId,
      _uploadedPath,
      _closeId,
      _closeStage;
  Uint8List? _photo;
  bool _busy = false, _foreground = true;
  bool _observedOpen = false;
  int _readVersion = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  @override
  void didUpdateWidget(ClearanceDoorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion ||
        oldWidget.task.revision != widget.task.revision) {
      _read();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _poll?.cancel();
    _readVersion++;
    if (_foreground) _read();
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _apply(ClearanceDoorState value) {
    final previous = _state;
    final changed =
        previous?.stage != value.stage ||
        previous?.managed != value.managed ||
        previous?.proofPath != value.proofPath;
    if (!changed && _readError == null) return;
    final wasClosed = _state?.stage == 'door_closed';
    if (value.stage != 'open_unconfirmed') _observedOpen = false;
    if (value.stage != _closeStage) _closeId = _closeStage = null;
    if (value.proofPath != null) {
      _photo = null;
      _uploadedPath = _photoId = null;
    }
    setState(() {
      _state = value;
      _readError = null;
      if (changed) _actionError = null;
    });
    if (value.stage == 'door_closed' && !wasClosed) {
      unawaited(widget.onClosed());
    }
  }

  Future<void> _read() async {
    if (!_foreground || _busy) return;
    _poll?.cancel();
    final version = ++_readVersion;
    try {
      final state = await widget.store
          .doorState(widget.task.id)
          .timeout(const Duration(seconds: 12));
      if (!mounted || version != _readVersion) return;
      _apply(state);
    } catch (e) {
      if (!mounted || version != _readVersion) return;
      setState(() => _readError = friendlyErrorMessage(e));
    }
    if (mounted &&
        version == _readVersion &&
        (_state?.managed != false || _readError != null)) {
      _poll = Timer(const Duration(seconds: 3), _read);
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_foreground || _readError != null) return;
    _poll?.cancel();
    _readVersion++;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await operation();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(
          () => _actionError =
              e.code.contains('denied') || e.code.contains('restricted')
              ? 'Allow camera access in your phone settings and try again.'
              : 'The phone camera could not open. Try again.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _actionError = friendlyErrorMessage(e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _read();
      }
    }
  }

  Future<void> _takePhoto() => _run(() async {
    final file =
        await (widget.pickPhoto?.call(ImageSource.camera) ??
            ImagePicker().pickImage(
              source: ImageSource.camera,
              maxWidth: 1600,
              maxHeight: 1600,
              imageQuality: 82,
            ));
    if (file == null || !mounted) return;
    if (await file.length() > 8 * 1024 * 1024) {
      throw const FormatException('Retake a photo under 8 MB.');
    }
    final bytes = await file.readAsBytes();
    final jpeg =
        bytes.length > 3 &&
            bytes[0] == 255 &&
            bytes[1] == 216 &&
            bytes[2] == 255
        ? bytes
        : await compute(_cameraJpeg, bytes);
    if (!mounted) return;
    setState(() {
      _photo = jpeg;
      _photoId = const Uuid().v4();
      _uploadedPath = null;
    });
  });

  Future<void> _savePhoto() => _run(() async {
    final task = widget.task.id;
    final store = widget.store;
    final path = _uploadedPath ??= await store.upload(
      task,
      _photo!,
      'jpg',
      photoId: _photoId,
    );
    if (!mounted) return;
    final confirmed = await store.saveDoorPhoto(task, path);
    if (mounted) _apply(confirmed);
  });

  Future<void> _closeDoor() => _run(() async {
    final door = _state!;
    _closeId ??= const Uuid().v4();
    _closeStage = door.stage;
    final confirmed = await widget.store.closeDoor(
      widget.task.id,
      _closeId!,
      door.proofPath!,
    );
    if (mounted) {
      _closeId = null;
      _apply(confirmed);
    }
  });

  @override
  Widget build(BuildContext context) {
    final door = _state;
    if (door?.managed == false && _readError == null) {
      return widget.manualActions;
    }
    final enabled = !_busy && _readError == null && _foreground;
    final prompt = switch (door?.stage) {
      'awaiting_card' =>
        'Tap your linked RFID card on ${widget.task.code} to open the collection door.',
      'open_requested' =>
        'Card accepted. Waiting for the bin to open the collection door.',
      'opening' => 'The bin is operating the collection door.',
      'open_failed' =>
        'Opening was not confirmed. Check the door, then tap your card again.',
      'open_unconfirmed' =>
        door!.proofPath != null
            ? 'Collection photo saved. The bin did not confirm opening. Check the doorway before closing.'
            : _observedOpen
            ? 'You confirmed the door is open. Empty the bin and photograph the empty compartment.'
            : 'The open command was sent, but the bin did not confirm it. Check the door in person.',
      'door_open' =>
        door!.proofPath == null
            ? 'The bin acknowledged the open command. Check the door, empty the bin, then photograph the empty compartment.'
            : 'Collection photo saved. Check that the doorway is clear before closing.',
      'close_requested' || 'closing' =>
        'Close requested. Waiting for the bin to acknowledge the command.',
      'close_failed' =>
        'Closing was not confirmed. Check that the doorway is clear before retrying.',
      'door_closed' =>
        'The bin acknowledged the close command. Check the door at the bin.',
      _ => 'Checking the collection door…',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
              'Collection door',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Semantics(liveRegion: true, child: Text(_readError ?? prompt)),
          ],
        ),
        if (_readError != null)
          OutlinedButton(
            style: ecoActionOutline(context),
            onPressed: _busy ? null : _read,
            child: const Text('Refresh door status'),
          ),
        if (_actionError != null)
          Semantics(liveRegion: true, child: Text(_actionError!)),
        if (_busy) const LinearProgressIndicator(),
        if (door?.stage == 'open_unconfirmed' &&
            !_observedOpen &&
            door!.proofPath == null)
          OutlinedButton(
            style: ecoActionOutline(context),
            onPressed: enabled
                ? () => setState(() => _observedOpen = true)
                : null,
            child: const Text('I checked the door is open'),
          ),
        if (door?.managed == true &&
            (door!.stage == 'door_open' ||
                (door.stage == 'open_unconfirmed' && _observedOpen)) &&
            door.proofPath == null) ...[
          if (_photo != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Image.memory(
                _photo!,
                height: 130,
                fit: BoxFit.contain,
                semanticLabel: 'Collection photo preview',
                errorBuilder: (_, _, _) =>
                    const Text('Camera photo preview unavailable.'),
              ),
            ),
          OutlinedButton.icon(
            style: ecoActionOutline(context),
            onPressed: enabled ? _takePhoto : null,
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(
              _photo == null ? 'Take collection photo' : 'Retake photo',
            ),
          ),
          if (_photo != null)
            FilledButton(
              onPressed: enabled ? _savePhoto : null,
              child: const Text('Save collection photo'),
            ),
        ],
        if (door?.managed == true &&
            door!.proofPath != null &&
            [
              'door_open',
              'open_unconfirmed',
              'close_failed',
            ].contains(door.stage))
          FilledButton.icon(
            onPressed: enabled ? _closeDoor : null,
            icon: const Icon(Icons.meeting_room_outlined),
            label: Text(
              door.stage == 'close_failed' ? 'Retry close door' : 'Close door',
            ),
          ),
      ],
    );
  }
}
