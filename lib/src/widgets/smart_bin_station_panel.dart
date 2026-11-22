import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/smart_bin_disposal_data.dart';
import '../services/smart_bin_disposal_store.dart';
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
    this.onViewRewards,
  });

  final SmartBinDisposalStore store;
  final String sessionId;
  final DisposalItemCategory? declaredCategory;
  final bool active, windowOpen;
  final String? recordId;
  final VoidCallback? onReceipt, onViewRewards;

  @override
  State<SmartBinStationPanel> createState() => _SmartBinStationPanelState();
}

class _SmartBinStationPanelState extends State<SmartBinStationPanel> {
  Timer? _poll;
  int _revision = 0;
  StationStage? _stage, _requestStage;
  Uint8List? _photo;
  String? _captureId;
  DisposalItemCategory? _detected;
  DisposalStationState? _receipt;
  String? _error, _retryId, _retryKind;
  bool _sending = false, _fresh = false;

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
        (_stage?.terminal != true || _stage == StationStage.mousePending)) {
      if (_stage == StationStage.mousePending &&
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
    if (result.stage.isMouseReceipt &&
        (widget.declaredCategory != DisposalItemCategory.mouse ||
            (widget.recordId != null &&
                widget.recordId != result.disposalId))) {
      throw const FormatException('Receipt does not match this mouse disposal');
    }
    if (result.stage != _requestStage) {
      _requestStage = null;
      _retryKind = _retryId = null;
    }
    if (_captureId != result.captureId) _photo = null;
    _captureId = result.captureId;
    _detected = result.detectedItem;
    final firstReceipt = _receipt == null && result.stage.isMouseReceipt;
    _receipt = result.stage.isMouseReceipt ? result : null;
    _stage =
        result.stage == StationStage.itemMatched &&
            (_captureId == null ||
                _detected == null ||
                _detected != widget.declaredCategory)
        ? StationStage.itemUncertain
        : result.stage;
    _photo = _receipt != null ? null : result.photo ?? _photo;
    _fresh = true;
    _sending = false;
    _error = _requestStage == null
        ? null
        : 'The bin has not confirmed your request. You can try again.';
    if (firstReceipt && widget.recordId == null) {
      widget.onReceipt?.call();
    }
  }

  Future<void> _read() async {
    if (!widget.active || _sending) return;
    _poll?.cancel();
    final revision = ++_revision;
    final owner = widget.store.userId;
    try {
      final result = await widget.store
          .stationState(
            widget.sessionId,
            includePhoto: widget.recordId == null && _photo == null,
          )
          .timeout(const Duration(seconds: 12));
      if (!_current(revision, owner)) return;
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

  bool get _canAct => widget.active && widget.windowOpen && _fresh && !_sending;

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
          .requestStationAction(widget.sessionId, kind, _retryId!)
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

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    if (_receipt case final receipt?
        when widget.recordId == null || widget.recordId == receipt.disposalId) {
      return MouseDisposalReceipt(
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
      StationStage.captureRequested => 'Waiting for the bin camera…',
      StationStage.capturing => 'Photographing and checking your item…',
      StationStage.captureFailed =>
        'The camera could not take the photo. You can try again.',
      StationStage.itemMatched =>
        'The photo matches your selection. You can open the tray.',
      StationStage.itemMismatch =>
        'The camera identified ${_detected?.label.toLowerCase() ?? "a different item"}. Place the item selected for this QR on the tray and retake the photo.',
      StationStage.itemUncertain =>
        'The item could not be confirmed. Place one item in the centre of the tray and retake the photo.',
      StationStage.categoryMissing =>
        'This QR has no selected item. When this session ends, choose a category and generate a new QR.',
      StationStage.trayRequested => 'Tray request sent. Waiting for the bin…',
      StationStage.trayOpening =>
        widget.declaredCategory == DisposalItemCategory.mouse
            ? 'The bin is tipping the tray. Please wait until it returns and the bin reports your disposal.'
            : 'The bin is operating the tray…',
      StationStage.trayOpened => 'The station completed the tray command.',
      StationStage.mouseRewarded ||
      StationStage.mousePending ||
      StationStage.mouseRejected => 'Checking your disposal record…',
      StationStage.trayFailed =>
        'The station could not confirm the tray movement. Check the tray at the bin.',
      StationStage.expired => 'This session has ended.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Tray photo', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Semantics(liveRegion: true, child: Text(_error ?? stageText)),
        if (_error != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: widget.active ? _read : null,
              child: const Text('Refresh bin status'),
            ),
          ),
        if (stage == StationStage.ready ||
            stage == StationStage.captureFailed) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _canAct ? () => _request('capture') : null,
            icon: const Icon(Icons.camera_alt_outlined),
            label: Text(
              stage == StationStage.captureFailed
                  ? 'Retry photo'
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
                    label: const Text('Open tray'),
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
      ],
    );
  }
}
