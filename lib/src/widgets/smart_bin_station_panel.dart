import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/smart_bin_disposal_data.dart';
import '../services/smart_bin_disposal_store.dart';
import '../theme/app_theme.dart';
import 'app_confirmation.dart';
import 'app_loading_indicator.dart';
import 'app_widgets.dart' show ecoActionOutline;
import 'disposal_record_card.dart';

class SmartBinStationPanel extends StatefulWidget {
  const SmartBinStationPanel({
    super.key,
    required this.store,
    required this.sessionId,
    required this.declaredCategory,
    required this.active,
    required this.windowOpen,
    this.allowCapture = true,
    this.recordId,
    this.recoveryBinCode,
    this.onReceipt,
    this.onStationState,
    this.onScanProgressChanged,
    this.onViewRewards,
  });

  final SmartBinDisposalStore store;
  final String sessionId;
  final DisposalItemCategory? declaredCategory;
  final bool active, windowOpen;
  final bool allowCapture;
  final String? recordId;
  final String? recoveryBinCode;
  final VoidCallback? onReceipt, onViewRewards;
  final ValueChanged<DisposalStationState>? onStationState;
  final ValueChanged<bool>? onScanProgressChanged;

  @override
  State<SmartBinStationPanel> createState() => _SmartBinStationPanelState();
}

class _SmartBinStationPanelState extends State<SmartBinStationPanel> {
  static const _timeoutOpenDoorMessage =
      'Remove any item left on the tray, then tap End this disposal to close the door.';

  Timer? _poll;
  int _revision = 0;
  StationStage? _stage, _requestStage;
  Uint8List? _photo;
  String? _captureId, _blockReason;
  DisposalItemCategory? _detected;
  DisposalStationState? _receipt;
  String? _error, _retryId, _retryKind, _pendingAction;
  bool get _sending => _pendingAction != null;
  bool _fresh = false, _intakeEnabled = false;
  bool _canRetrieve = false, _retrievalOnly = false;
  bool _trayEmpty = false, _itemVisible = false;
  bool _depositPromptOpen = false;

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
      if (oldWidget.allowCapture && !widget.allowCapture) unawaited(_read());
      return;
    }
    _poll?.cancel();
    _revision++;
    _pendingAction = null;
    _fresh = false;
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
      final awaitingDoor =
          _fresh &&
          (_stage == StationStage.intakeOpening ||
              _stage == StationStage.timeoutOpening);
      _poll = Timer(
        awaitingDoor
            ? const Duration(milliseconds: 500)
            : const Duration(seconds: 2),
        _read,
      );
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
    final emptyAttemptExpired =
        _trayEmpty && result.stage == StationStage.expired;
    _trayEmpty = result.trayEmpty && result.captureId != null;
    _itemVisible = result.itemVisible && result.captureId != null;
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
    final recoveryStarted =
        _stage?.needsTimeoutRecovery != true &&
        result.stage.needsTimeoutRecovery;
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
    _pendingAction = null;
    _error = _requestStage == null
        ? null
        : 'The bin has not confirmed your request. You can try again.';
    widget.onStationState?.call(result);
    widget.onScanProgressChanged?.call(
      result.stage == StationStage.captureRequested ||
          result.stage == StationStage.capturing,
    );
    if ((firstReceipt || endedNow || recoveryStarted || emptyAttemptExpired) &&
        widget.recordId == null) {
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
      (widget.windowOpen ||
          _canRetrieve ||
          _retrievalOnly ||
          _stage == StationStage.timeoutRetrieve ||
          _stage == StationStage.timeoutEnd) &&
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
    final endAttempt = stage == StationStage.trayNotReceived;
    setState(() {
      _pendingAction = endAttempt ? 'end_attempt' : 'submit_review';
      _error = null;
    });
    try {
      final result =
          await (endAttempt
                  ? widget.store.endTrayAttempt(widget.sessionId)
                  : widget.store.submitTrayReview(widget.sessionId))
              .timeout(const Duration(seconds: 12));
      if (!_current(revision, owner)) return;
      setState(() => _apply(result));
    } catch (_) {
      if (!_current(revision, owner)) return;
      setState(() {
        _pendingAction = null;
        _fresh = false;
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
      _pendingAction = kind;
      _requestStage = _stage;
    });
    if (kind == 'capture') widget.onScanProgressChanged?.call(true);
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
        _pendingAction = null;
        _fresh = false;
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
    final session = widget.sessionId;
    bool canEnd() =>
        mounted &&
        owner != null &&
        widget.store.userId == owner &&
        widget.sessionId == session &&
        _stage == stage &&
        _canAct;

    if (!canEnd()) return;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'End this disposal?',
      message:
          'If you left an item inside, take it out first. Then move your hands '
          'away from the door. When you confirm, the deposit door will close.',
      confirmLabel: 'Close door & end',
      canConfirm: canEnd,
    );
    if (confirmed == true && canEnd()) await _request('end_intake');
  }

  Future<void> _confirmCloseAndScan() async {
    final owner = widget.store.userId;
    final session = widget.sessionId;
    bool canClose() =>
        mounted &&
        owner != null &&
        widget.store.userId == owner &&
        widget.sessionId == session &&
        widget.allowCapture &&
        _stage == StationStage.intakeOpen &&
        !_retrievalOnly &&
        _canAct;

    if (!canClose()) return;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Close the door and scan?',
      message:
          'Take your hands out of the bin and make sure the doorway is clear. '
          'When you confirm, the door will close and the bin will scan your item.',
      confirmLabel: 'Confirm close & scan',
      canConfirm: canClose,
    );
    if (confirmed == true && canClose()) await _request('capture');
  }

  Future<void> _confirmDeposit() async {
    final owner = widget.store.userId;
    final session = widget.sessionId;
    final capture = _captureId;
    final item = _detected;
    bool canDeposit() =>
        mounted &&
        owner != null &&
        widget.store.userId == owner &&
        widget.sessionId == session &&
        _stage == StationStage.itemMatched &&
        capture != null &&
        _captureId == capture &&
        item != null &&
        _detected == item &&
        _canAct;

    if (_depositPromptOpen || !canDeposit()) return;
    _depositPromptOpen = true;
    try {
      final confirmed = await showEcoConfirmation(
        context: context,
        title: 'Deposit this item?',
        target: item?.label,
        subtitle: 'Recognized item',
        message:
            'The tray will tip your item into the bin. Move your hands away '
            'from the bin before confirming.',
        confirmLabel: 'Confirm deposit',
        canConfirm: canDeposit,
      );
      if (confirmed == true && canDeposit()) await _request('open_tray');
    } finally {
      _depositPromptOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final stage = _stage;
    if (widget.recoveryBinCode != null && stage == StationStage.intakeEnded) {
      return const SizedBox.shrink();
    }
    if (_receipt case final receipt?
        when widget.recordId == null || widget.recordId == receipt.disposalId) {
      return StationDisposalReceipt(
        result: receipt,
        onViewRewards: widget.onViewRewards,
        store: widget.active ? widget.store : null,
        onRefresh: _read,
      );
    }
    if (widget.recordId != null && (stage != null || _error != null)) {
      return Text(
        _error ?? 'Your deposit is recorded in Disposal history.',
      );
    }
    final endingEmptyAttempt =
        stage == StationStage.itemUncertain &&
        _trayEmpty &&
        _intakeEnabled &&
        !widget.allowCapture;
    final stageText = switch (stage) {
      null when widget.recordId != null => 'Checking your disposal record…',
      null => 'Checking bin status…',
      StationStage.ready => 'Place your item on the tray, then take a photo.',
      StationStage.intakeOpening =>
        'Wait until the door stops moving before reaching in.',
      StationStage.intakeOpen when !widget.allowCapture =>
        _timeoutOpenDoorMessage,
      StationStage.intakeOpen =>
        _retrievalOnly
            ? 'When the door is open, take your item out and move your hands clear. You can then end this disposal.'
            : 'Place your item on the tray or remove it. Keep your hands clear before closing the door.',
      StationStage.intakeOpenFailed =>
        'The bin could not confirm the open command. Check the deposit door and try again.',
      StationStage.intakeEnding || StationStage.timeoutClosing =>
        'Keep the opening clear until the door stops moving.',
      StationStage.intakeEndFailed =>
        'The bin could not confirm the close command. Check that the doorway is clear, then try again.',
      StationStage.intakeEnded =>
        'Attempt ended. You can start a new disposal.',
      StationStage.captureRequested =>
        _intakeEnabled
            ? 'Keep the doorway clear. The bin will close the door before taking the photo.'
            : 'The bin camera is getting ready to take a photo.',
      StationStage.capturing =>
        'Please wait while the bin identifies your item.',
      StationStage.itemUncertain when endingEmptyAttempt =>
        'The tray is empty. Please wait while the disposal ends.',
      StationStage.itemUncertain
          when _intakeEnabled && !widget.allowCapture && !_itemVisible =>
        'The scan couldn’t confirm the tray was empty. Open the door to check and remove anything left inside.',
      StationStage.itemUncertain when _itemVisible && widget.allowCapture =>
        _intakeEnabled
            ? 'Open the door to reposition your item or remove it if it isn’t supported.'
            : 'Remove the item, place a supported item on the tray, and tap Retake photo.',
      StationStage.captureFailed ||
      StationStage.itemMismatch ||
      StationStage.itemUncertain when _intakeEnabled && !widget.allowCapture =>
        'Open the deposit door and remove anything left on the tray.',
      StationStage.captureFailed =>
        _intakeEnabled
            ? 'The bin could not complete the scan. Check the door and keep your hands clear before retrying.'
            : 'The camera could not take the photo. You can try again.',
      StationStage.itemMatched =>
        widget.allowCapture
            ? 'Tap Deposit item to complete your disposal.'
            : 'Tap Deposit item to finish, or open the door to remove it.',
      StationStage.itemMismatch =>
        'The camera identified ${_detected?.label.toLowerCase() ?? "a different item"}. Place the item you selected in the centre of the tray, then scan again.',
      StationStage.itemUncertain =>
        widget.declaredCategory == null
            ? (_intakeEnabled
                  ? 'Open the door. Add one supported item if the tray is empty, or reposition the item inside. Close the door and scan again.'
                  : 'Check the tray, then add or reposition one supported item and tap Retake photo.')
            : _intakeEnabled
            ? 'Open the door and check the tray. If it’s empty, place the item you selected on it. If there’s a different item, replace it with the one you selected. If the correct item is already there, centre it. Then close the door and scan again.'
            : 'Check the tray. If it’s empty, place the item you selected on it. If there’s a different item, replace it with the one you selected. If the correct item is already there, centre it. Then tap Retake photo.',
      StationStage.categoryMissing =>
        'When this session ends, generate a new QR to use automatic recognition.',
      StationStage.trayRequested => 'Waiting for the bin to receive your request.',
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
      StationStage.timeoutRetrieve =>
        'Disposal timed out. Open the deposit door to take out any item left inside.',
      StationStage.timeoutEnd => _timeoutOpenDoorMessage,
      StationStage.timeoutOpening =>
        'Wait until the door stops moving, then remove your item.',
      StationStage.expired =>
        'Unsuccessful disposal attempt. The time to complete this deposit ran out.',
    };
    final requestProgress = switch (_pendingAction) {
      'open_intake' => (
        'Opening the deposit door…',
        'Wait until the door stops moving before reaching in.',
      ),
      'end_intake' => (
        'Closing the deposit door…',
        'Keep the opening clear while the door closes.',
      ),
      'capture' => (
        'Getting ready to scan…',
        'Waiting for the bin to start the scan.',
      ),
      'open_tray' => (
        'Starting your deposit…',
        'Waiting for the bin to receive your request.',
      ),
      'end_attempt' => (
        'Ending this disposal…',
        'Waiting for confirmation from the bin.',
      ),
      'submit_review' => (
        'Submitting for review…',
        'Please wait while the request is sent.',
      ),
      _ => null,
    };
    final progressTitle = !widget.active
        ? null
        : requestProgress?.$1 ?? switch (stage) {
            null => stageText,
            StationStage.intakeOpening || StationStage.timeoutOpening =>
              'Opening the deposit door…',
            StationStage.intakeEnding || StationStage.timeoutClosing =>
              'Closing the deposit door…',
            StationStage.captureRequested => 'Getting ready to scan…',
            StationStage.capturing => 'Scanning your item…',
            StationStage.itemUncertain when endingEmptyAttempt =>
              'Ending this disposal…',
            StationStage.trayRequested => 'Starting your deposit…',
            StationStage.trayOpening => 'Depositing your item…',
            _ => null,
          };
    final statusTitle = progressTitle ??
        switch (stage) {
          StationStage.itemMatched => 'Item recognized',
          StationStage.itemMismatch => 'Item doesn’t match your selection',
          StationStage.itemUncertain when _itemVisible =>
            'Unsupported item detected',
          StationStage.itemUncertain when _intakeEnabled && !widget.allowCapture =>
            'Check the tray',
          StationStage.itemUncertain => 'No item detected',
          StationStage.captureFailed => 'Scan couldn’t finish',
          _ => null,
        };
    final recognized = stage == StationStage.itemMatched;
    final showProgress = progressTitle != null;
    final statusMessage = requestProgress?.$2 ?? stageText;
    final statusColor = showProgress || recognized
        ? context.colors.green
        : stage == StationStage.itemUncertain
        ? context.colors.amber
        : Theme.of(context).colorScheme.error;
    final openDoorLabel = switch (stage) {
      StationStage.intakeOpenFailed => 'Retry opening door',
      StationStage.itemMatched => 'Open door & remove item',
      _ when !widget.allowCapture => 'Open door to retrieve item',
      StationStage.itemUncertain when !_itemVisible => 'Open door & add item',
      _ => 'Open door to adjust or remove item',
    };
    final VoidCallback? openDoor =
        _canAct ? () => _request('open_intake') : null;
    final outlineStyle = ecoActionOutline(context);
    final showScan =
        widget.allowCapture &&
        (stage == StationStage.ready ||
            (stage == StationStage.intakeOpen && !_retrievalOnly) ||
            stage == StationStage.captureFailed);
    final showRetake =
        widget.allowCapture &&
        (stage == StationStage.itemMismatch ||
            (stage == StationStage.itemUncertain && !_intakeEnabled));
    final showOpenDoor =
        _intakeEnabled &&
        !endingEmptyAttempt &&
        {
          StationStage.itemMismatch,
          StationStage.itemUncertain,
          StationStage.itemMatched,
          StationStage.captureFailed,
          StationStage.intakeOpenFailed,
          StationStage.intakeEndFailed,
        }.contains(stage);

    Widget action(
      String label,
      VoidCallback? onPressed, {
      IconData? icon,
      bool secondary = false,
    }) {
      final buttonIcon = icon == null ? null : Icon(icon);
      final text = Text(label);
      return secondary || _error != null
          ? OutlinedButton.icon(
              style: outlineStyle,
              onPressed: onPressed,
              icon: buttonIcon,
              label: text,
            )
          : FilledButton.icon(
              onPressed: onPressed,
              icon: buttonIcon,
              label: text,
            );
    }

    List<Widget> photoActions({bool showDeposit = false}) => [
      if (showDeposit) ...[
        const SizedBox(height: 10),
        action(
          'Deposit item',
          _canAct ? _confirmDeposit : null,
          icon: Icons.move_to_inbox_outlined,
        ),
      ],
      if (showRetake) ...[
        const SizedBox(height: 12),
        action(
          'Retake photo',
          _canAct ? () => _request('capture') : null,
          icon: Icons.camera_alt_outlined,
        ),
      ],
      if (showOpenDoor) ...[
        const SizedBox(height: 12),
        action(
          openDoorLabel,
          openDoor,
          icon: Icons.door_front_door_outlined,
          secondary: showScan || showDeposit || showRetake,
        ),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.recoveryBinCode case final binCode?) ...[
          const SizedBox(height: 12),
          Text(binCode),
          const SizedBox(height: 8),
        ] else if (!_intakeEnabled && stage != null) ...[
          Text('Tray photo', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
        ],
        Semantics(
          liveRegion: true,
          child: statusTitle != null && _error == null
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
                        if (showProgress)
                          AppLoadingIndicator(
                            color: statusColor,
                            size: 20,
                            semanticsLabel: null,
                          )
                        else
                          Icon(
                            switch (stage) {
                              StationStage.itemMatched =>
                                Icons.check_circle_outline,
                              StationStage.itemUncertain => Icons.info_outline,
                              _ => Icons.error_outline,
                            },
                            color: statusColor,
                            size: 20,
                          ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                statusTitle,
                                style: TextStyle(
                                  color: statusColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (_detected case final item?
                                  when recognized) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Item: ${item.label}',
                                  style: TextStyle(
                                    color: context.colors.greenDeep,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                              if (statusMessage != statusTitle) ...[
                                const SizedBox(height: 4),
                                Text(statusMessage),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Text(_error ?? stageText),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          FilledButton(
            onPressed: widget.active ? _read : null,
            child: const Text('Refresh bin status'),
          ),
        ],
        if (showScan) ...[
          const SizedBox(height: 10),
          action(
            stage == StationStage.captureFailed
                ? 'Retry photo'
                : stage == StationStage.intakeOpen
                ? 'Close door & scan'
                : 'Take item photo',
            !_canAct
                ? null
                : stage == StationStage.intakeOpen
                ? _confirmCloseAndScan
                : () => _request('capture'),
            icon: Icons.camera_alt_outlined,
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
                ...photoActions(showDeposit: frame != null && recognized),
              ],
            ),
            errorBuilder: (context, error, stackTrace) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'The tray photo could not be displayed. Check the bin camera.',
                ),
                ...photoActions(),
              ],
            ),
          ),
        ] else
          ...photoActions(),
        if (stage == StationStage.timeoutRetrieve) ...[
          const SizedBox(height: 12),
          action(
            'Open door to retrieve item',
            openDoor,
            icon: Icons.door_front_door_outlined,
          ),
        ],
        if (stage == StationStage.timeoutEnd ||
            stage == StationStage.intakeOpen ||
            stage == StationStage.intakeOpenFailed ||
            stage == StationStage.intakeEndFailed) ...[
          const SizedBox(height: 10),
          action(
            'End this disposal',
            _canAct ? _endAfterRemoval : null,
            secondary: showScan || showOpenDoor,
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
                  : 'The tray did not receive an open command. Take your item back and end this disposal.',
            ),
            const SizedBox(height: 10),
          ],
          if (stage == StationStage.trayNotReceived &&
              _intakeEnabled &&
              _canRetrieve)
            action(
              'Open door to retrieve item',
              openDoor,
              icon: Icons.door_front_door_outlined,
            )
          else
            action(
              stage == StationStage.trayNotReceived
                  ? 'End this disposal'
                  : 'Submit for admin review',
              widget.active && _fresh && !_sending ? _recover : null,
              icon: stage == StationStage.trayNotReceived
                  ? Icons.close
                  : Icons.rate_review_outlined,
            ),
        ],
      ],
    );
  }
}
