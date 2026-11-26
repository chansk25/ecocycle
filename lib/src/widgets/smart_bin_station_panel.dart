import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/smart_bin_disposal_data.dart';
import '../services/smart_bin_disposal_store.dart';
import '../theme/app_theme.dart';
import 'disposal_record_card.dart';

class SmartBinStationPanel extends StatefulWidget {
  const SmartBinStationPanel({
    super.key,
    required this.store,
    required this.sessionId,
    required this.declaredCategory,
    required this.active,
    required this.windowOpen,
    this.recordId,
    this.onReceipt,
    this.onStationState,
    this.onViewRewards,
  });

  final SmartBinDisposalStore store;
  final String sessionId;
  final DisposalItemCategory? declaredCategory;
  final bool active, windowOpen;
  final String? recordId;
  final VoidCallback? onReceipt, onViewRewards;
  final ValueChanged<DisposalStationState>? onStationState;

  @override
  State<SmartBinStationPanel> createState() => _SmartBinStationPanelState();
}

class _SmartBinStationPanelState extends State<SmartBinStationPanel> {
  Timer? _poll;
  int _revision = 0;
  StationStage? _stage, _requestStage;
  Uint8List? _photo;
  String? _captureId, _blockReason;
  DisposalItemCategory? _detected;
  DisposalStationState? _receipt;
  String? _error, _retryId, _retryKind;
  bool _sending = false, _fresh = false, _intakeEnabled = false;
  bool _canRetrieve = false, _retrievalOnly = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_read());
  }

  @override
  void didUpdateWidget(SmartBinStationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active &&
        oldWidget.recordId == widget.recordId) {
      return;
    }
    _poll?.cancel();
    _revision++;
    _sending = _fresh = false;
    if (widget.active) unawaited(_read());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool _current(int revision, String? owner) =>
      mounted &&
      widget.active &&
      revision == _revision &&
      owner != null &&
      widget.store.userId == owner;

  void _scheduleRead() {
    _poll?.cancel();
    if (widget.active &&
        (_stage?.terminal != true || _stage?.isPending == true)) {
      if ((_stage?.isPending == true || _stage?.needsRecovery == true) &&
          _receipt?.canRecheck != true &&
          _receipt?.recheckStatus != 'requested' &&
          _receipt?.recheckStatus != 'capturing') {
        _poll = Timer(const Duration(seconds: 12), _read);
        return;
      }
      _poll = Timer(const Duration(seconds: 2), _read);
    }
  }

  void _apply(DisposalStationState result) {
    if (result.stage.isReceipt &&
        ((widget.declaredCategory != null &&
                widget.declaredCategory !=
                    (result.stage.isMouseReceipt
                        ? DisposalItemCategory.mouse
                        : DisposalItemCategory.charger)) ||
            (widget.recordId != null &&
                widget.recordId != result.disposalId))) {
      throw const FormatException('Receipt does not match this disposal');
    }
    if (result.stage != _requestStage || _captureId != result.captureId) {
      _requestStage = null;
      _retryKind = _retryId = null;
    }
    if (_captureId != result.captureId) _photo = null;
    _captureId = result.captureId;
    _detected = result.detectedItem;
    _blockReason = result.trayBlockReason;
    _intakeEnabled = result.intakeEnabled;
    _canRetrieve = result.canRetrieve;
    _retrievalOnly = result.retrievalOnly;
    final firstReceipt = _receipt == null && result.stage.isReceipt;
    _receipt = result.stage.isReceipt ? result : null;
    final endedNow =
        (_stage?.needsRecovery == true &&
            result.stage == StationStage.trayAttemptEnded) ||
        (_stage != StationStage.intakeEnded &&
            result.stage == StationStage.intakeEnded);
    _stage =
        result.stage == StationStage.itemMatched &&
            (_captureId == null ||
                _detected == null ||
                (widget.declaredCategory != null &&
                    _detected != widget.declaredCategory))
        ? StationStage.itemUncertain
        : result.stage;
    // A reopened compartment can contain a different item. Only a result
    // tied to a current capture is eligible to supply its preview.
    _photo = _receipt != null || _captureId == null
        ? null
        : result.photo ?? _photo;
    _fresh = true;
    _sending = false;
    _error = _requestStage == null
        ? null
        : 'The bin has not confirmed your request. You can try again.';
    widget.onStationState?.call(result);
    if ((firstReceipt || endedNow) && widget.recordId == null) {
      widget.onReceipt?.call();
    }
  }

  Future<void> _read() async {
    if (!widget.active || _sending) return;
    _poll?.cancel();
    final revision = ++_revision;
    final owner = widget.store.userId;
    try {
      var result = await widget.store
          .stationState(widget.sessionId, includePhoto: false)
          .timeout(const Duration(seconds: 12));
      if (!_current(revision, owner)) return;
      // A poll may be the first to learn that the tray finished. Only fetch
      // image bytes for a capture that the customer can still preview.
      if (widget.recordId == null &&
          _photo == null &&
          result.captureId != null &&
          !result.stage.terminal) {
        result = await widget.store
            .stationState(widget.sessionId, includePhoto: true)
            .timeout(const Duration(seconds: 12));
        if (!_current(revision, owner)) return;
      }
      setState(() => _apply(result));
    } catch (_) {
      if (!_current(revision, owner)) return;
      setState(() {
        _fresh = false;
        _error = 'Could not refresh the bin. Check your connection and retry.';
      });
    }
    _scheduleRead();
  }

  bool get _canAct =>
      widget.active &&
      (widget.windowOpen || _canRetrieve || _retrievalOnly) &&
      _fresh &&
      !_sending;

  Future<void> _recover() async {
    final stage = _stage;
    if (!(stage?.needsRecovery ?? false) ||
        !widget.active ||
        !_fresh ||
        _sending) {
      return;
    }
    _poll?.cancel();
    final revision = ++_revision;
    final owner = widget.store.userId;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result =
          await (stage == StationStage.trayNotReceived
                  ? widget.store.endTrayAttempt(widget.sessionId)
                  : widget.store.submitTrayReview(widget.sessionId))
              .timeout(const Duration(seconds: 12));
      if (!_current(revision, owner)) return;
      setState(() => _apply(result));
    } catch (_) {
      if (!_current(revision, owner)) return;
      setState(() {
        _sending = _fresh = false;
      });
      await _read();
      if (_current(_revision, owner) && _stage == stage && _fresh) {
        setState(
          () => _error =
              'Your request has not been confirmed. You can try again.',
        );
      }
      return;
    }
    _scheduleRead();
  }

  Future<void> _request(String kind) async {
    if (!_canAct) return;
    _poll?.cancel();
    final revision = ++_revision;
    final owner = widget.store.userId;
    // Reuse the same key if a response was lost after the server accepted it.
    if (_retryKind != kind || _retryId == null) _retryId = const Uuid().v4();
    _retryKind = kind;
    setState(() {
      _error = null;
      _sending = true;
      _requestStage = _stage;
    });
    try {
      final result = await widget.store
          .requestStationAction(
            widget.sessionId,
            kind,
            _retryId!,
            captureId: kind == 'open_tray' && _intakeEnabled
                ? _captureId
                : null,
          )
          .timeout(const Duration(seconds: 12));
      if (!_current(revision, owner)) return;
      _requestStage = null;
      _retryKind = _retryId = null;
      setState(() => _apply(result));
    } catch (_) {
      if (!_current(revision, owner)) return;
      setState(() {
        _sending = _fresh = false;
        _error = 'Checking whether the bin received your request…';
      });
      await _read();
      return;
    }
    _scheduleRead();
  }

  Future<void> _endAfterRemoval() async {
    final stage = _stage;
    final owner = widget.store.userId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End this attempt?'),
        content: const Text(
          'Take your item out and move your hands clear. The bin will close the deposit door.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Close door & end'),
          ),
        ],
      ),
    );
    if (confirmed == true &&
        mounted &&
        widget.store.userId == owner &&
        _stage == stage &&
        _canAct) {
      await _request('end_intake');
    }
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    if (_receipt case final receipt?
        when widget.recordId == null || widget.recordId == receipt.disposalId) {
      return StationDisposalReceipt(
        result: receipt,
        onViewRewards: widget.onViewRewards,
        store: widget.active ? widget.store : null,
        onRefresh: _read,
      );
    }
    if (widget.recordId != null) {
      return Text(
        _error ??
            (stage == null
                ? 'Checking your disposal record…'
                : 'Your deposit is recorded in Disposal history.'),
      );
    }
    final stageText = switch (stage) {
      null => 'Checking bin status…',
      StationStage.ready => 'Place your item on the tray, then take a photo.',
      StationStage.intakeOpening =>
        'The bin is opening the deposit door. Wait until it stops before reaching in.',
      StationStage.intakeOpen =>
        _retrievalOnly
            ? 'When the door is open, take your item out and move your hands clear. You can then end this attempt.'
            : 'When the door is open, place one item on the tray. Move your hands clear before closing the door.',
      StationStage.intakeOpenFailed =>
        'The bin could not confirm the open command. Check the deposit door and try again.',
      StationStage.intakeEnding =>
        'The bin is closing the deposit door to end this attempt.',
      StationStage.intakeEndFailed =>
        'The bin could not confirm the close command. Check that the doorway is clear, then try again.',
      StationStage.intakeEnded =>
        'Attempt ended. You can start a new disposal.',
      StationStage.captureRequested =>
        _intakeEnabled
            ? 'Waiting for the bin to close the deposit door and take the photo…'
            : 'Waiting for the bin camera…',
      StationStage.capturing =>
        _intakeEnabled
            ? 'Keep the doorway clear while the bin closes the door and checks your item.'
            : 'Photographing and checking your item…',
      StationStage.captureFailed =>
        _intakeEnabled
            ? 'The bin could not complete the scan. Check the door and keep your hands clear before retrying.'
            : 'The camera could not take the photo. You can try again.',
      StationStage.itemMatched =>
        _detected == null
            ? 'Tap Deposit item to complete your disposal.'
            : '${_detected!.label} recognized. Tap Deposit item to complete your disposal.',
      StationStage.itemMismatch =>
        'The camera identified ${_detected?.label.toLowerCase() ?? "a different item"}. Place the item you selected in the centre of the tray, then scan again.',
      StationStage.itemUncertain =>
        widget.declaredCategory == null
            ? (_intakeEnabled
                  ? 'Open the door and check the tray. Place one supported item in the centre, then close the door and scan again.'
                  : 'Place one supported item in the centre of the tray, then tap Retake photo.')
            : _intakeEnabled
            ? 'Open the door and check the tray. If it’s empty, place the item you selected on it. If there’s a different item, replace it with the one you selected. If the correct item is already there, centre it. Then close the door and scan again.'
            : 'Check the tray. If it’s empty, place the item you selected on it. If there’s a different item, replace it with the one you selected. If the correct item is already there, centre it. Then tap Retake photo.',
      StationStage.categoryMissing =>
        'When this session ends, generate a new QR to use automatic recognition.',
      StationStage.trayRequested => 'Deposit requested. Waiting for the bin…',
      StationStage.trayOpening =>
        (widget.declaredCategory ?? _detected) == DisposalItemCategory.mouse
            ? 'The bin is tipping the tray. Please wait until it returns and the bin reports your disposal.'
            : 'The bin is operating the tray…',
      StationStage.trayOpened => 'The station completed the tray command.',
      StationStage.mouseRewarded ||
      StationStage.mousePending ||
      StationStage.mouseRejected ||
      StationStage.reviewPending ||
      StationStage.reviewApproved ||
      StationStage.reviewRejected => 'Checking your disposal record…',
      StationStage.trayNotReceived => switch (_blockReason) {
        'bin_full' =>
          'The bin reported it was full before it could open the tray.',
        'bin_offline' => 'The bin was offline when the tray was requested.',
        'bin_unavailable' =>
          'The bin was unavailable when the tray was requested.',
        'account_inactive' =>
          'Your account was inactive when the bin checked the request.',
        _ => 'The request expired before the bin received it.',
      },
      StationStage.trayResultMissing =>
        'The bin received the command to open the tray, but its result is missing. Check whether your item dropped. You can send the saved item photo to an administrator for review.',
      StationStage.trayAttemptEnded =>
        'Attempt ended. You can generate a new QR when the bin is available.',
      StationStage.trayFailed =>
        'The station could not confirm the tray movement. Check the tray at the bin.',
      StationStage.expired =>
        'Unsuccessful disposal attempt. The time to complete this deposit ran out.',
    };
    final recognitionTitle = switch (stage) {
      StationStage.itemMatched => 'Item recognized',
      StationStage.itemMismatch => 'Item doesn’t match your selection',
      StationStage.itemUncertain => 'No supported item recognized',
      StationStage.captureFailed => 'Scan couldn’t finish',
      _ => null,
    };
    final recognized = stage == StationStage.itemMatched;
    final statusColor = recognized
        ? context.colors.green
        : Theme.of(context).colorScheme.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _intakeEnabled ? 'Deposit compartment' : 'Tray photo',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Semantics(
          liveRegion: true,
          child: recognitionTitle != null && _error == null
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          recognized
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          color: statusColor,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                recognitionTitle,
                                style: TextStyle(
                                  color: statusColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(stageText),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Text(_error ?? stageText),
        ),
        if (_error != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: widget.active ? _read : null,
              child: const Text('Refresh bin status'),
            ),
          ),
        if (stage == StationStage.ready ||
            (stage == StationStage.intakeOpen && !_retrievalOnly) ||
            stage == StationStage.captureFailed) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _canAct ? () => _request('capture') : null,
            icon: const Icon(Icons.camera_alt_outlined),
            label: Text(
              stage == StationStage.captureFailed
                  ? 'Retry photo'
                  : stage == StationStage.intakeOpen
                  ? 'Close door & scan'
                  : 'Take item photo',
            ),
          ),
        ],
        if (_photo case final bytes?) ...[
          const SizedBox(height: 10),
          Image.memory(
            bytes,
            fit: BoxFit.contain,
            semanticLabel: 'Item photographed on the bin tray',
            frameBuilder: (context, child, frame, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: child,
                ),
                if (frame != null && stage == StationStage.itemMatched) ...[
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _canAct ? () => _request('open_tray') : null,
                    icon: const Icon(Icons.move_to_inbox_outlined),
                    label: const Text('Deposit item'),
                  ),
                ],
              ],
            ),
            errorBuilder: (context, error, stackTrace) => const Text(
              'The tray photo could not be displayed. Check the bin camera.',
            ),
          ),
        ],
        if (stage == StationStage.itemMismatch ||
            stage == StationStage.itemUncertain) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _canAct ? () => _request('capture') : null,
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Retake photo'),
          ),
        ],
        if (_intakeEnabled &&
            {
              StationStage.itemMismatch,
              StationStage.itemUncertain,
              StationStage.itemMatched,
              StationStage.captureFailed,
              StationStage.intakeOpenFailed,
              StationStage.intakeEndFailed,
            }.contains(stage)) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _canAct ? () => _request('open_intake') : null,
            icon: const Icon(Icons.door_front_door_outlined),
            label: Text(
              stage == StationStage.intakeOpenFailed
                  ? 'Retry opening door'
                  : 'Open door to adjust or remove item',
            ),
          ),
        ],
        if (stage == StationStage.intakeOpen ||
            stage == StationStage.intakeOpenFailed ||
            stage == StationStage.intakeEndFailed) ...[
          const SizedBox(height: 10),
          TextButton(
            onPressed: _canAct ? _endAfterRemoval : null,
            child: const Text('End this attempt'),
          ),
        ],
        if (stage?.needsRecovery == true) ...[
          const SizedBox(height: 12),
          if (stage == StationStage.trayNotReceived) ...[
            Text(
              _intakeEnabled
                  ? (_canRetrieve
                        ? 'Open the deposit door to retrieve your item.'
                        : 'If your item is inside, ask staff at the bin to retrieve it. The door request window has ended.')
                  : 'The tray did not receive an open command. Take your item back and end this attempt.',
            ),
            const SizedBox(height: 10),
          ],
          if (stage == StationStage.trayNotReceived &&
              _intakeEnabled &&
              _canRetrieve)
            OutlinedButton.icon(
              onPressed: _canAct ? () => _request('open_intake') : null,
              icon: const Icon(Icons.door_front_door_outlined),
              label: const Text('Open door to retrieve item'),
            )
          else
            FilledButton.icon(
              onPressed: widget.active && _fresh && !_sending ? _recover : null,
              icon: Icon(
                stage == StationStage.trayNotReceived
                    ? Icons.close
                    : Icons.rate_review_outlined,
              ),
              label: Text(
                stage == StationStage.trayNotReceived
                    ? 'End this attempt'
                    : 'Submit for admin review',
              ),
            ),
        ],
      ],
    );
  }
}
