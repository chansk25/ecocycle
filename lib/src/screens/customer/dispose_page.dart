import '../../widgets/history_preview.dart';
import '../../widgets/app_loading_indicator.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_disposal_controller.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/qr_code_view.dart';
import '../../widgets/smart_bin_status.dart';
import '../../widgets/smart_bin_accepted_items.dart';
import '../../widgets/smart_bin_station_panel.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_notice.dart';
import 'rewards_page.dart';
import '../../widgets/disposal_presentation.dart';
import '../../widgets/disposal_record_card.dart';

class DisposePage extends StatefulWidget {
  const DisposePage({
    super.key,
    this.active = true,
    this.store,
    this.historyRequestVersion = 0,
    this.requestedBinCode,
    this.binRequestVersion = 0,
    this.onViewRewards,
  });
  final bool active;
  final SmartBinDisposalStore? store;
  final int historyRequestVersion;
  final String? requestedBinCode;
  final int binRequestVersion;
  final VoidCallback? onViewRewards;

  @override
  State<DisposePage> createState() => _DisposePageState();
}

class _DisposePageState extends State<DisposePage>
    with WidgetsBindingObserver, RouteAware {
  SmartBinDisposalController? _controller;
  final _scroll = ScrollController(keepScrollOffset: false);
  final _binStep = GlobalKey();
  final _qrStep = GlobalKey();
  final _depositStep = GlobalKey();
  final _historyHeading = GlobalKey();
  RouteObserver<PageRoute<dynamic>>? _routeObserver;
  PageRoute<dynamic>? _route;
  bool _foreground = true;
  bool _away = false;
  bool _hadCompletion = false;
  String? _lastSessionId;
  bool _sessionPromptOpen = false;
  String? _cancellingQrOwner;
  bool _deadlinePromptOpen = false;
  bool _resultPromptOpen = false;
  (String, String)? _resultVisit, _announcedResult;
  String? _timedVisit, _warnedVisit, _notifiedVisit;
  String? _scanningSessionId, _emptyTraySessionId;
  VoidCallback? _closeEnlargedQr;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      _controller = SmartBinDisposalController(
        widget.store ?? SupabaseSmartBinDisposalStore(Supabase.instance.client),
      )..start(active: widget.active);
      _controller!.addListener(_onWorkflowChange);
      _controller!.depositCountdown.addListener(_checkDepositDeadline);
      if (widget.requestedBinCode case final binCode?) {
        _controller!.requestBinSelection(binCode);
      }
    } catch (_) {
      // Also supports an unconfigured local build without fake fixtures.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final observer = Navigator.of(context).widget.observers
        .whereType<RouteObserver<PageRoute<dynamic>>>()
        .firstOrNull;
    if (route is PageRoute<dynamic> &&
        (route != _route || observer != _routeObserver)) {
      _routeObserver?.unsubscribe(this);
      _route = route;
      _routeObserver = observer;
      observer?.subscribe(this, route);
    }
  }

  void _syncActivity() {
    final active = widget.active && _foreground && !_away;
    if (!active) _resultVisit = null;
    _controller?.setActive(active);
  }

  @override
  void didPushNext() {
    if (_closeEnlargedQr != null) return;
    _away = true;
    _syncActivity();
  }

  @override
  void didPopNext() {
    _away = false;
    _syncActivity();
  }

  void _onWorkflowChange() {
    _checkDepositDeadline();
    final completed = _controller!.completion != null;
    final sessionId = _controller!.currentSession?.qrSessionId;
    if (_hadCompletion != completed ||
        (_lastSessionId != null && sessionId == null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    _hadCompletion = completed;
    _lastSessionId = sessionId;
  }

  void _checkDepositDeadline() {
    final controller = _controller!;
    final session = controller.currentSession;
    if (!widget.active || !_foreground || _away) return;
    _checkDisposalResult(controller);
    if (session == null || _resultPromptOpen) return;
    final id = session.qrSessionId;
    final seconds = controller.depositCountdown.value;
    if (seconds != null && seconds > 0) _timedVisit = id;
    if (_timedVisit != id || _deadlinePromptOpen || _sessionPromptOpen) return;
    final expired =
        seconds == 0 || session.failureReason == 'no_disposal_event';
    if (expired
        ? _notifiedVisit == id ||
              _scanningSessionId == id ||
              _emptyTraySessionId == id
        : seconds == null || seconds > 30 || _warnedVisit == id) {
      return;
    }
    _deadlinePromptOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        if (!widget.active ||
            !_foreground ||
            _away ||
            controller.currentSession?.qrSessionId != id) {
          return;
        }
        final currentSeconds = controller.depositCountdown.value;
        if (controller.completion != null ||
            (expired &&
                (_scanningSessionId == id || _emptyTraySessionId == id)) ||
            (!expired && (currentSeconds == null || currentSeconds == 0))) {
          return;
        }
        if (expired) {
          _notifiedVisit = id;
        } else {
          _warnedVisit = id;
        }
        await AppNotice.show(
          context,
          expired
              ? null
              : 'You have $currentSeconds seconds left to scan your item or finish the deposit.',
          title: expired
              ? 'Disposal time is up'
              : 'Disposal time is running out',
          kind: expired ? NoticeKind.deadline : NoticeKind.warning,
          centerMessage: false,
          compact: true,
          detail: expired ? const _DisposalTimeoutGuidance() : null,
        );
      } finally {
        _deadlinePromptOpen = false;
        if (mounted) _checkDepositDeadline();
      }
    });
  }

  void _onScanProgressChanged(String sessionId, bool scanning) {
    if (scanning) {
      _scanningSessionId = sessionId;
    } else if (_scanningSessionId == sessionId) {
      _scanningSessionId = null;
      _checkDepositDeadline();
    }
  }

  void _checkDisposalResult(SmartBinDisposalController controller) {
    final owner = controller.store.userId;
    final session = controller.currentSession;
    bool hasRecovery(String sessionId) => controller.recoveries.any(
      (recovery) => recovery.sessionId == sessionId,
    );

    if (owner != null &&
        controller.stationActive &&
        session != null &&
        session.verifiedDeviceId != null &&
        !session.isDemo &&
        (controller.operationOpen || hasRecovery(session.qrSessionId))) {
      _resultVisit = (owner, session.qrSessionId);
    }
    final visit = _resultVisit;
    if (visit == null ||
        visit.$1 != owner ||
        visit == _announcedResult ||
        _deadlinePromptOpen ||
        _sessionPromptOpen ||
        _resultPromptOpen) {
      return;
    }

    final receipt = session?.qrSessionId == visit.$2
        ? controller.completion
        : null;
    final record = controller.records
        .where((r) => r.qrSessionId == visit.$2)
        .firstOrNull;
    final successful = receipt != null || record?.disposalStatus == 'accepted';
    // A timed-out attempt can already be in history while the door still
    // needs attention. Leave Step 3 available until the bin clears recovery.
    if (!successful &&
        (record?.disposalStatus != 'rejected' || hasRecovery(visit.$2))) {
      return;
    }
    final points =
        receipt?.points ??
        (record?.rewardPointsAwarded ?? 0) -
            (record?.rewardPointsReversed ?? 0);
    final itemType = record?.itemType;
    final receiptCategory =
        receipt?.detectedItem ??
        (receipt?.stage == StationStage.mouseRewarded
            ? DisposalItemCategory.mouse
            : null);
    final sessionCategory = session?.qrSessionId == visit.$2
        ? session?.declaredCategory
        : null;
    final item = itemType != null && itemType != 'unclassified'
        ? disposalItemTypeTitle(itemType)
        : (receiptCategory ?? sessionCategory)?.label;
    const tryAgain = 'You can start a new disposal if you’d like to try again.';
    final (failureReason, failureMessage) = switch (record) {
      final record? when record.timedOut => ('Session timed out', tryAgain),
      final record? when record.endedByCustomer => (
        'Cancelled by you',
        'This attempt is saved in Disposal history.',
      ),
      _ => ('Item rejected', tryAgain),
    };

    _resultPromptOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted ||
            !widget.active ||
            !_foreground ||
            _away ||
            controller.store.userId != visit.$1 ||
            _resultVisit != visit ||
            (!successful && hasRecovery(visit.$2))) {
          return;
        }
        _announcedResult = visit;
        if (record?.timedOut == true) _notifiedVisit = visit.$2;
        await AppNotice.show(
          context,
          successful ? 'Your item was accepted.' : null,
          title: successful ? 'Disposal successful' : 'Disposal unsuccessful',
          kind: successful ? NoticeKind.success : NoticeKind.error,
          compact: true,
          centerMessage: false,
          detail: !successful
              ? _DisposalFailureDetails(
                  reason: failureReason,
                  message: failureMessage,
                )
              : item != null || points > 0
              ? _DisposalSuccessDetails(item: item, points: points)
              : null,
          actionLabel: successful && points > 0 ? 'View rewards' : null,
          onAction: successful && points > 0 ? _viewRewards : null,
        );
        if (successful &&
            mounted &&
            controller.store.userId == visit.$1 &&
            controller.currentSession?.qrSessionId == visit.$2) {
          controller.disposeAnotherItem();
        }
      } finally {
        _resultPromptOpen = false;
        if (mounted) _checkDepositDeadline();
      }
    });
  }

  @override
  void didUpdateWidget(DisposePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncActivity();
    if (widget.requestedBinCode case final binCode?
        when oldWidget.binRequestVersion != widget.binRequestVersion) {
      _controller?.requestBinSelection(binCode);
      final request = widget.binRequestVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.active &&
            request == widget.binRequestVersion &&
            _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      });
    }
    if (oldWidget.historyRequestVersion != widget.historyRequestVersion) {
      final request = widget.historyRequestVersion;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showHistory(request),
      );
    }
  }

  void _showHistory(int request) {
    if (!mounted || !widget.active || request != widget.historyRequestVersion) {
      return;
    }
    if (_historyHeading.currentContext case final heading?) {
      Scrollable.ensureVisible(heading, alignment: .03);
    } else if (_controller != null &&
        _scroll.hasClients &&
        _scroll.offset > 0) {
      _scroll.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showHistory(request),
      );
    }
  }

  void _showStep(GlobalKey step) {
    if (step.currentContext case final section?) {
      unawaited(
        Scrollable.ensureVisible(
          section,
          alignment: .03,
          duration: AppMotion.of(section, AppMotion.medium),
          curve: AppMotion.curve,
        ),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  @override
  void dispose() {
    _closeEnlargedQr?.call();
    _routeObserver?.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onWorkflowChange);
    _controller?.depositCountdown.removeListener(_checkDepositDeadline);
    _controller?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _enlargeQr() async {
    final controller = _controller!;
    final session = controller.currentSession;
    final owner = controller.store.userId;
    if (_closeEnlargedQr != null ||
        session == null ||
        owner == null ||
        controller.qrPayload == null) {
      return;
    }

    late final PageRoute<void> route;
    var closing = false;
    String? currentPayload() =>
        !closing &&
            mounted &&
            widget.active &&
            _foreground &&
            controller.store.userId == owner &&
            controller.currentSession?.qrSessionId == session.qrSessionId
        ? controller.qrPayload
        : null;

    void close() {
      if (closing) return;
      closing = true;
      // Account or tab changes can arrive during a Navigator rebuild.
      // Dismiss this route outside that callback without waiting for a frame
      // (frames may be suspended while the phone is backgrounded).
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }

    void checkSession() {
      if (currentPayload() == null) close();
    }

    route = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) {
        final payload = currentPayload();
        return payload == null
            ? const ColoredBox(color: Colors.white)
            : _EnlargedDisposalQr(payload: payload);
      },
    );
    _closeEnlargedQr = close;
    controller.addListener(checkSession);
    try {
      await Navigator.of(context, rootNavigator: true).push(route);
    } finally {
      controller.removeListener(checkSession);
      _closeEnlargedQr = null;
    }
  }

  Future<void> _openDetail(SmartBinDisposal record) async {
    final controller = _controller!;
    await _openPage(
      DisposalDetailPage(
        store: controller.store,
        disposalId: record.disposalId,
      ),
    );
  }

  Future<void> _openPage(Widget page) async {
    _away = true;
    _syncActivity();
    try {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      if (mounted) {
        _away = false;
        _syncActivity();
      }
    }
  }

  void _viewRewards() {
    if (widget.onViewRewards case final open?) {
      open();
      return;
    }
    unawaited(
      _openPage(
        Scaffold(
          appBar: AppBar(title: const Text('Rewards')),
          body: const SafeArea(child: RewardsPage(historyOnly: true)),
        ),
      ),
    );
  }

  Future<void> _confirmQrAction({required bool replace}) async {
    final controller = _controller;
    if (controller == null || _sessionPromptOpen) return;
    final session = controller.currentSession;
    if (replace && session?.usableAt(controller.now) != true) {
      await controller.create();
      return;
    }
    if (session == null) return;
    final owner = controller.store.userId;
    final selected = controller.selectedBinId;
    bool available() =>
        mounted &&
        widget.active &&
        _foreground &&
        owner != null &&
        controller.store.userId == owner &&
        controller.currentSession?.qrSessionId == session.qrSessionId &&
        controller.selectedBinId == selected &&
        (replace
            ? controller.canCreate && session.usableAt(controller.now)
            : controller.canCancel);
    if (!available()) return;
    _sessionPromptOpen = true;
    try {
      final bin = controller.bins
          .where((b) => b.binCode == session.binCode)
          .firstOrNull;
      final yes = await showEcoConfirmation(
        context: context,
        title: replace ? 'Refresh QR code?' : 'Cancel QR code?',
        target: bin?.location.locationName ?? session.binCode,
        subtitle: session.binCode,
        message: replace
            ? 'The current QR code will stop working. Generate a new code?'
            : 'This QR code will stop working. You can generate another when needed.',
        confirmLabel: replace ? 'Confirm refresh' : 'Confirm cancellation',
        destructive: !replace,
        canConfirm: available,
        changes: controller,
      );
      if (yes == true && available()) {
        if (replace) {
          await controller.create();
        } else {
          setState(() => _cancellingQrOwner = owner);
          await controller.cancel();
        }
      }
    } finally {
      _sessionPromptOpen = false;
      if (mounted && _cancellingQrOwner != null) {
        setState(() => _cancellingQrOwner = null);
      }
    }
  }

  static final _guidanceButtonStyle = TextButton.styleFrom(
    alignment: AlignmentDirectional.centerEnd,
    padding: const EdgeInsetsDirectional.only(start: 12),
    minimumSize: const Size(48, 48),
  );

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const AppPage(
        children: [
          ScreenTitle(title: 'Smart Bin disposal', subtitle: ''),
          SizedBox(height: 18),
          Text('Smart Bin services are not configured in this build.'),
        ],
      );
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final session = controller.currentSession;
        final completion = controller.completion;
        final current = controller.currentDisposal;
        final payload = controller.qrPayload;
        final qrRefreshing = controller.refreshingQr;
        final qrCancelling =
            _cancellingQrOwner != null &&
            _cancellingQrOwner == controller.store.userId;
        final qrActionPending = qrRefreshing || qrCancelling || controller.busy;
        final rejectedQrScanned = controller.rejectedQrScanned;
        final activeQr = session?.usableAt(controller.now) == true;
        final expiredQr =
            session?.sessionStatus == 'expired' ||
            (session?.sessionStatus == 'active' && !activeQr);
        final sessionLabel = activeQr
            ? controller.error == null
                  ? 'QR already active'
                  : 'QR code unavailable'
            : session?.labelAt(controller.now);
        final scanVerified =
            session != null &&
            !session.isDemo &&
            session.sessionStatus == 'used' &&
            session.verifiedAt != null &&
            session.verifiedDeviceId != null;
        final showStation =
            scanVerified &&
            (current == null ||
                current.timedOut ||
                (current.hasStationItem &&
                    (session.declaredCategory == null ||
                        session.declaredCategory?.code == current.itemType))) &&
            (controller.selectedBinId == null ||
                controller.selectedBinId == session.binCode);
        final otherRecoveries = controller.recoveries.where(
          (recovery) =>
              !showStation || session.qrSessionId != recovery.sessionId,
        );
        final timeoutRecoveries = otherRecoveries
            .where((recovery) => recovery.stage.needsTimeoutRecovery)
            .toList();
        final generationFailed =
            session == null && controller.actionError != null;
        final showQrSetup =
            session == null && current == null && !generationFailed;
        final selectedBin = controller.bins
            .where((bin) => bin.binCode == controller.selectedBinId)
            .firstOrNull;
        const chooseBinForNewCode =
            'Choose a bin above to generate a new code.';
        final expiredQrAction = controller.renewingQr
            ? 'Tap Refresh QR to get a new code.'
            : chooseBinForNewCode;
        final cancelledQrScanAction = selectedBin == null
            ? chooseBinForNewCode
            : 'Generate a new QR code to continue.';
        final step = session?.sessionStatus == 'used'
            ? 2
            : selectedBin != null || session?.usableAt(controller.now) == true
            ? 1
            : 0;
        final showDepositStatus = completion == null && step == 2;
        final timeoutActions = <Widget>[
          for (final recovery in timeoutRecoveries)
            SmartBinStationPanel(
              key: ValueKey((controller.store.userId, recovery.sessionId)),
              store: controller.store,
              sessionId: recovery.sessionId,
              recoveryBinCode: recovery.binCode,
              declaredCategory: recovery.category,
              active: controller.stationActive,
              windowOpen: false,
              allowCapture: false,
              onReceipt: () => controller.refresh(background: true),
            ),
        ];
        final workflow = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (completion == null)
              DisposalPageHeader(
                loading: controller.loading || controller.busy,
                onRefresh: controller.refresh,
              )
            else
              DisposalPageHeader(
                title: 'Disposal complete',
                subtitle: [
                  if (session?.declaredCategory case final category?)
                    category.label,
                  if (session != null) session.binCode,
                ].join(' · '),
                loading: controller.loading || controller.busy,
                onRefresh: controller.refresh,
              ),
            const SizedBox(height: 18),
            DisposalProgress(
              current: completion == null ? step : 3,
              onChooseBin: completion == null
                  ? () => _showStep(_binStep)
                  : null,
              onShowQr: completion == null && (step != 2 || scanVerified)
                  ? () => _showStep(_qrStep)
                  : null,
              onDeposit: completion == null || timeoutRecoveries.isNotEmpty
                  ? () => _showStep(_depositStep)
                  : null,
            ),
            const SizedBox(height: 18),
            if (controller.loading &&
                controller.bins.isEmpty &&
                session == null &&
                controller.records.isEmpty)
              const Center(child: AppLoadingIndicator()),
            if (controller.readError != null) ...[
              SurfaceCard(
                child: Text(
                  controller.readError!,
                  key: const Key('disposal-error'),
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (completion != null)
              _CompletedDisposal(
                result: completion,
                onAnother: controller.disposeAnotherItem,
                onViewRewards: _viewRewards,
              )
            else
              SurfaceCard(
                key: _binStep,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DisposalStepHeading(
                      number: 1,
                      title: 'Choose your Smart Bin',
                      current: step == 0,
                      completed: selectedBin != null,
                    ),
                    const SizedBox(height: 8),
                    ecoSelectField<String>(
                      context,
                      key: ValueKey('bin-${controller.selectedBinId}'),
                      initialValue: controller.selectedBinId,
                      hint: const Text('Select Smart Bin'),
                      decoration: const InputDecoration(),
                      itemHeight: null,
                      selectedItemBuilder: (_) => [
                        for (final bin in controller.bins)
                          Text(
                            '${bin.binCode} · ${bin.location.locationName}',
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                      items: [
                        for (final bin in controller.bins)
                          DropdownMenuItem(
                            value: bin.binCode,
                            child: _DisposalBinOption(bin: bin),
                          ),
                      ],
                      onChanged:
                          controller.busy ||
                              session?.usableAt(controller.now) == true ||
                              controller.operationOpen
                          ? null
                          : controller.selectBin,
                    ),
                    if (selectedBin != null) ...[
                      const SizedBox(height: 8),
                      _SelectedBinDetails(bin: selectedBin),
                    ],
                    if (controller.bins.isEmpty && !controller.loading)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'No Smart Bins could be loaded. Use Reload to try again.',
                        ),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        style: _guidanceButtonStyle,
                        onPressed: () => showSmartBinAcceptedItems(
                          context,
                          store: controller.store,
                        ),
                        icon: const Icon(Icons.info_outline, size: 17),
                        label: const Text('Accepted items'),
                      ),
                    ),
                  ],
                ),
              ),
            if (completion == null) const SizedBox(height: 14),
            if (completion == null && scanVerified) ...[
              SurfaceCard(
                key: _qrStep,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DisposalStepHeading(
                      number: 2,
                      title: 'QR scanned successfully',
                      current: false,
                      completed: true,
                    ),
                    SizedBox(height: 12),
                    Center(child: _ScannedQrPreview()),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (completion == null)
              SurfaceCard(
                key: step == 2 ? _depositStep : _qrStep,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DisposalStepHeading(
                      number: step == 2 ? 3 : 2,
                      current: step != 0,
                      title: payload != null || qrRefreshing
                          ? 'Show your QR to the bin scanner'
                          : qrCancelling
                          ? 'Cancel your disposal QR'
                          : step == 2
                          ? 'Deposit your item'
                          : 'Generate a disposal QR',
                    ),
                    const SizedBox(height: 10),
                    if (qrActionPending)
                      Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Column(
                            children: [
                              AppLoadingIndicator(
                                color: context.colors.green,
                                semanticsLabel: null,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                qrCancelling
                                    ? 'Cancelling QR code…'
                                    : qrRefreshing
                                    ? 'Refreshing QR code…'
                                    : 'Generating QR code…',
                                style: Theme.of(context).textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                qrCancelling
                                    ? 'Please wait while we cancel your code.'
                                    : 'Please wait while we generate a new code.',
                                style: TextStyle(color: context.colors.muted),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (payload != null) ...[
                      TextButton(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                        onPressed: _enlargeQr,
                        child: Column(
                          children: [
                            ColoredBox(
                              color: Colors.white,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: QrCodeView(data: payload),
                              ),
                            ),
                            const SizedBox(
                              width: 236,
                              child: Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 26,
                                      ),
                                      child: Text(
                                        'Enlarge QR code',
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                    PositionedDirectional(
                                      end: 2,
                                      child: Icon(
                                        Icons.zoom_in_rounded,
                                        size: 22,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: ValueListenableBuilder<int>(
                          valueListenable: controller.countdown,
                          builder: (context, seconds, _) => StatusBadge(
                            'Valid ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                            color: AppColors.green,
                          ),
                        ),
                      ),
                    ] else if (showStation) ...[
                      ValueListenableBuilder<int?>(
                        valueListenable: controller.depositCountdown,
                        builder: (context, seconds, _) => seconds == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: StatusBadge(
                                  seconds == 0
                                      ? 'Disposal time is up'
                                      : 'Time remaining ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                                  color: seconds == 0
                                      ? AppColors.red
                                      : seconds <= 30
                                      ? AppColors.amber
                                      : AppColors.green,
                                ),
                              ),
                      ),
                      SmartBinStationPanel(
                        key: ValueKey((
                          controller.store.userId,
                          session.qrSessionId,
                          current?.disposalStatus,
                        )),
                        store: controller.store,
                        sessionId: session.qrSessionId,
                        declaredCategory: session.declaredCategory,
                        recordId: current?.timedOut == true
                            ? null
                            : current?.disposalId,
                        onReceipt: () => controller.refresh(background: true),
                        onStationState: (result) {
                          if (result.trayEmpty &&
                              result.captureId != null &&
                              result.intakeEnabled) {
                            _emptyTraySessionId = session.qrSessionId;
                          } else if (_emptyTraySessionId == session.qrSessionId) {
                            _emptyTraySessionId = null;
                          }
                          controller.observeStation(session.qrSessionId, result);
                        },
                        onScanProgressChanged: (scanning) =>
                            _onScanProgressChanged(
                              session.qrSessionId,
                              scanning,
                            ),
                        onViewRewards: widget.onViewRewards,
                        active: controller.stationActive,
                        windowOpen: controller.operationOpen,
                        allowCapture:
                            session.closedAt == null &&
                            controller.depositSeconds != 0,
                      ),
                    ] else if (!showQrSetup) ...[
                      Semantics(
                        liveRegion: expiredQr || rejectedQrScanned,
                        child: DisposalGuidance(
                          icon: current != null
                              ? Icons.inventory_2_outlined
                              : generationFailed
                              ? Icons.sensors_off
                              : Icons.qr_code_2,
                          warning: generationFailed,
                          title: current != null
                              ? 'Deposit recorded'
                              : rejectedQrScanned
                              ? (expiredQr
                                    ? 'Expired QR scanned'
                                    : 'Cancelled QR scanned')
                              : sessionLabel ?? 'QR could not be generated',
                          message: current != null
                              ? current.customerStatusLabel
                              : rejectedQrScanned
                              ? (expiredQr
                                    ? 'The bin rejected this expired code. $expiredQrAction'
                                    : 'The bin rejected this code. $cancelledQrScanAction')
                              : expiredQr
                              ? expiredQrAction
                              : activeQr
                              ? controller.error == null
                                    ? 'Refresh QR to issue a replacement, or reload to check the session.'
                                    : 'Reload to confirm the QR status, or try again.'
                              : session?.sessionStatus == 'used'
                              ? 'A QR scan authorizes the bin. A separate deposit event creates your record.'
                              : generationFailed
                              ? 'Check the error below, then try again.'
                              : selectedBin == null
                              ? chooseBinForNewCode
                              : 'Generate a new QR code when you’re ready.',
                        ),
                      ),
                    ] else ...[
                      DisposalGuidance(
                        icon: Icons.qr_code_2,
                        message: selectedBin == null
                            ? 'Choose a bin above to generate your code.'
                            : 'Show your code to the scanner at the bin.',
                      ),
                    ],
                    if (!qrActionPending)
                      SizedBox(height: showQrSetup ? 12 : 16),
                    if (!qrActionPending &&
                        session != null &&
                        payload == null) ...[
                      if (!showStation &&
                          current != null &&
                          sessionLabel != null)
                        Text(
                          sessionLabel,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      if (controller.readError != null)
                        const Text(
                          'Status above is from the last successful read.',
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (controller.actionError != null) ...[
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          controller.actionError!,
                          key: const Key('disposal-action-error'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    if (!qrActionPending &&
                        step != 2 &&
                        !controller.needsTrayRecovery)
                      FilledButton.icon(
                        onPressed: controller.canCreate
                            ? () => _confirmQrAction(replace: true)
                            : null,
                        icon: Icon(
                          controller.renewingQr
                              ? Icons.refresh
                              : Icons.qr_code_2,
                          size: 20,
                        ),
                        label: Text(
                          controller.busy
                              ? 'Please wait…'
                              : controller.renewingQr
                              ? 'Refresh QR'
                              : 'Generate QR',
                        ),
                      ),
                    if (controller.waitingForBinAfterEnd) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Waiting for this bin to report that it is available.',
                      ),
                    ],
                    if (!qrActionPending &&
                        activeQr &&
                        controller.canCancel) ...[
                      const SizedBox(height: 12),
                      OutlinedButton(
                        style: ecoActionOutline(context),
                        onPressed: () => _confirmQrAction(replace: false),
                        child: const Text('Cancel QR'),
                      ),
                    ],
                    if (session?.sessionStatus == 'used' && !showStation) ...[
                      const SizedBox(height: 8),
                      Text(
                        current == null
                            ? 'No disposal record has been received for this session. A scan alone does not confirm a deposit.'
                            : 'Disposal: ${current.customerStatusLabel}',
                      ),
                    ],
                    if (showDepositStatus) ...timeoutActions,
                  ],
                ),
              ),
            if (!showDepositStatus &&
                (completion == null || timeoutRecoveries.isNotEmpty)) ...[
              const SizedBox(height: 14),
              SurfaceCard(
                key: _depositStep,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DisposalStepHeading(
                      number: 3,
                      title: 'Deposit your item',
                      current: timeoutRecoveries.isNotEmpty,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Scan your QR code at the bin to start your deposit.',
                      style: TextStyle(color: context.colors.muted),
                    ),
                    ...timeoutActions,
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            for (final recovery in otherRecoveries.where(
              (recovery) => !recovery.stage.needsTimeoutRecovery,
            )) ...[
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: PlainExpansion(
                  card: true,
                  child: ExpansionTile(
                    key: ValueKey((
                      controller.store.userId,
                      recovery.sessionId,
                    )),
                    title: Text(
                      recovery.stage == StationStage.trayNotReceived
                          ? 'Tray request not received'
                          : 'Tray result missing',
                    ),
                    subtitle: Text(
                      '${recovery.binCode} · ${recovery.category?.label ?? 'Item'}\n${_date(recovery.createdAt)}',
                    ),
                    children: [
                      SmartBinStationPanel(
                        store: controller.store,
                        sessionId: recovery.sessionId,
                        declaredCategory: recovery.category,
                        active: controller.stationActive,
                        windowOpen: false,
                        onReceipt: () => controller.refresh(background: true),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              'Disposal history',
              key: _historyHeading,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ],
        );
        return AppPage(
          onRefresh: controller.refresh,
          scrollController: _scroll,
          children: [
            workflow,
            const SizedBox(height: 12),
            if (controller.records.isEmpty && !controller.loading)
              SurfaceCard(
                child: Column(
                  children: [
                    Icon(Icons.history, color: context.colors.muted, size: 28),
                    const SizedBox(height: 10),
                    Text(
                      controller.readError == null
                          ? 'Your recycling story starts here'
                          : 'History is unavailable',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      controller.readError == null
                          ? 'No disposal records yet.'
                          : 'Disposal history could not be confirmed.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            HistoryPreview(
              key: ValueKey((
                controller.store.userId,
                widget.historyRequestVersion,
              )),
              initiallyExpanded: widget.historyRequestVersion > 0,
              items: controller.records,
              spacing: 10,
              itemBuilder: (record) => DisposalHistoryCard(
                key: ValueKey(record.disposalId),
                record: record,
                recordedAt: _date(record.disposedAt),
                onTap: () => _openDetail(record),
              ),
              moreButton: controller.hasMore
                  ? OutlinedButton(
                      style: ecoActionOutline(context),
                      onPressed: controller.loading || controller.busy
                          ? null
                          : controller.loadMore,
                      child: controller.loading
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AppLoadingIndicator(
                                  size: 16,
                                  semanticsLabel: null,
                                ),
                                SizedBox(width: 8),
                                Flexible(child: Text('Loading disposals…')),
                              ],
                            )
                          : const Text('Load older disposals'),
                    )
                  : null,
            ),
          ],
        );
      },
    );
  }
}

class _DisposalTimeoutGuidance extends StatelessWidget {
  const _DisposalTimeoutGuidance();

  @override
  Widget build(BuildContext context) => const Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _DisposalTimeoutOption(
        title: 'If your item was recognized',
        icon: Icons.check_circle_outline,
        guidance: TextSpan(
          children: [
            TextSpan(text: 'Tap '),
            TextSpan(
              text: 'Deposit item',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: ' to finish.'),
          ],
        ),
      ),
      SizedBox(height: 10),
      _DisposalTimeoutOption(
        title: 'If your item wasn’t recognized',
        icon: Icons.door_front_door_outlined,
        guidance: TextSpan(
          children: [
            TextSpan(text: 'Remove any item, then tap '),
            TextSpan(
              text: 'End this disposal',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: '. Start a new session to try again.'),
          ],
        ),
      ),
    ],
  );
}

class _DisposalTimeoutOption extends StatelessWidget {
  const _DisposalTimeoutOption({
    required this.title,
    required this.icon,
    required this.guidance,
  });

  final String title;
  final IconData icon;
  final TextSpan guidance;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.field,
        border: Border.all(color: colors.lineSoft),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: colors.muted, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: text.titleSmall?.copyWith(
                      color: colors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text.rich(guidance, style: text.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DisposalFailureDetails extends StatelessWidget {
  const _DisposalFailureDetails({required this.reason, required this.message});

  final String reason;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.redSoft,
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              reason,
              style: text.titleSmall?.copyWith(
                color: colors.red,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(message, style: text.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _DisposalSuccessDetails extends StatelessWidget {
  const _DisposalSuccessDetails({required this.item, required this.points});

  final String? item;
  final int points;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.greenSoft,
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (item case final label?)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Item category', style: text.bodySmall),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            if (points > 0)
              Text(
                '+$points ${points == 1 ? 'point' : 'points'}',
                style: text.labelLarge?.copyWith(
                  color: colors.greenDeep,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CompletedDisposal extends StatelessWidget {
  const _CompletedDisposal({
    required this.result,
    required this.onAnother,
    required this.onViewRewards,
  });

  final DisposalStationState result;
  final VoidCallback onAnother, onViewRewards;

  @override
  Widget build(BuildContext context) {
    final rewarded = (result.points ?? 0) > 0;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rewarded)
            StationDisposalReceipt(result: result)
          else
            const Text('The bin completed the tray cycle.'),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onAnother,
            icon: const Icon(Icons.add),
            label: const Text('Dispose another item'),
          ),
          if (rewarded) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onViewRewards,
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: const Text('View rewards'),
            ),
          ],
        ],
      ),
    );
  }
}

class _EnlargedDisposalQr extends StatelessWidget {
  const _EnlargedDisposalQr({required this.payload});
  final String payload;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              tooltip: 'Close enlarged QR code',
              color: Colors.black,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final side = math.min(bounds.maxWidth, bounds.maxHeight);
                // This margin plus QrCodeView's inset provides >4 white
                // modules on every edge of the 45-module disposal symbol.
                return Center(
                  child: Semantics(
                    image: true,
                    label: 'Disposal QR code for the bin scanner',
                    child: QrCodeView(data: payload, size: side * 0.94),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _ScannedQrPreview extends StatelessWidget {
  const _ScannedQrPreview();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: Container(
        width: 88,
        height: 88,
        decoration: BoxDecoration(
          color: colors.greenSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.green.withValues(alpha: .24)),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(Icons.qr_code_2_rounded, size: 60, color: colors.greenDeep),
            CircleAvatar(
              radius: 15,
              backgroundColor: colors.greenSoft,
              child: CircleAvatar(
                radius: 12,
                backgroundColor: colors.green,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                child: const Icon(Icons.check_rounded, size: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DisposalStepHeading extends StatelessWidget {
  const _DisposalStepHeading({
    required this.number,
    required this.title,
    required this.current,
    this.completed = false,
  });

  final int number;
  final String title;
  final bool current;
  final bool completed;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    liveRegion: completed,
    label: 'Step $number. $title',
    excludeSemantics: true,
    child: Row(
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: current ? context.colors.green : context.colors.greenSoft,
            border: Border.all(
              color: context.colors.green.withValues(alpha: current ? 1 : .24),
            ),
          ),
          child: Text(
            '$number',
            style: TextStyle(
              color: current
                  ? Theme.of(context).colorScheme.onPrimary
                  : context.colors.greenDeep,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: current || completed
                  ? context.colors.greenDeep
                  : context.colors.ink,
              fontSize: 16,
              height: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (completed) ...[
          const SizedBox(width: 8),
          Icon(
            Icons.check_circle_outline,
            color: context.colors.green,
            size: 20,
          ),
        ],
      ],
    ),
  );
}

class _DisposalBinOption extends StatelessWidget {
  const _DisposalBinOption({required this.bin});

  final DisposalBin bin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          bin.location.locationName,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                bin.binCode,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: context.colors.muted),
              ),
              _DisposalBinStatus(status: bin.status),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DisposalBinStatus extends StatelessWidget {
  const _DisposalBinStatus({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) => StatusBadge(
    smartBinStatusLabel(status),
    maxLines: 2,
    color: switch (status) {
      'normal' => AppColors.green,
      'almost_full' => AppColors.amber,
      _ => AppColors.red,
    },
  );
}

class _SelectedBinDetails extends StatelessWidget {
  const _SelectedBinDetails({required this.bin});

  final DisposalBin bin;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('disposal-bin-metrics'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: context.colors.field,
        border: Border.all(color: context.colors.lineSoft),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Bin details',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Semantics(
                    label: 'Bin status',
                    child: _DisposalBinStatus(status: bin.status),
                  ),
                ),
              ),
            ],
          ),
          if (smartBinStatusLabel(bin.status) != 'Unavailable') ...[
            Divider(height: 12, color: context.colors.lineSoft),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Fill level',
                    style: TextStyle(color: context.colors.muted),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${bin.fillLevel.toStringAsFixed(0)}%',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class DisposalDetailPage extends StatefulWidget {
  const DisposalDetailPage({
    super.key,
    required this.store,
    required this.disposalId,
  });
  final SmartBinDisposalStore store;
  final String disposalId;

  @override
  State<DisposalDetailPage> createState() => _DisposalDetailPageState();
}

class _DisposalDetailPageState extends State<DisposalDetailPage>
    with WidgetsBindingObserver {
  SmartBinDisposal? _record;
  DisposalStationState? _receipt;
  String? _error;
  bool _loading = true, _foreground = true, _fetching = false;
  int _version = 0;
  StreamSubscription<String?>? _auth;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth = widget.store.accountChanges.listen((_) {
      _version++;
      _record = null;
      _receipt = null;
      _loading = _fetching = false;
      _load();
    });
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_foreground) _load(background: true);
    });
    _load();
  }

  Future<void> _load({bool background = false}) async {
    if (_fetching) return;
    _fetching = true;
    final version = ++_version;
    final owner = widget.store.userId;
    if (!background) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final record = await widget.store
          .detail(widget.disposalId)
          .timeout(const Duration(seconds: 15));
      DisposalStationState? receipt;
      if (record != null && record.hasStationItem) {
        try {
          final state = await widget.store
              .stationState(record.qrSessionId, includePhoto: false)
              .timeout(const Duration(seconds: 12));
          if (state.stage.isReceipt && state.disposalId == record.disposalId) {
            receipt = state;
          }
        } on Exception {
          // The permanent record remains readable when its receipt is unavailable.
        }
      }
      if (!mounted || version != _version || owner != widget.store.userId) {
        return;
      }
      _fetching = false;
      if (_loading ||
          _error != null ||
          _detailData(_record) != _detailData(record) ||
          (
                _receipt?.stage,
                _receipt?.points,
                _receipt?.pendingReason,
                _receipt?.reviewNote,
                _receipt?.creditedBasis,
                _receipt?.canRecheck,
                _receipt?.recheckStatus,
              ) !=
              (
                receipt?.stage,
                receipt?.points,
                receipt?.pendingReason,
                receipt?.reviewNote,
                receipt?.creditedBasis,
                receipt?.canRecheck,
                receipt?.recheckStatus,
              )) {
        setState(() {
          _record = record;
          _receipt = receipt;
          _loading = false;
          _error = null;
        });
      }
    } catch (error) {
      if (!mounted || version != _version || owner != widget.store.userId) {
        return;
      }
      _fetching = false;
      final message = disposalErrorMessage(error);
      if (_loading || _error != message) {
        setState(() {
          if (!background) _record = null;
          _loading = false;
          _error = message;
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _auth?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Disposal details'),
        actions: [
          IconButton(
            tooltip: 'Reload disposal',
            onPressed: _loading ? null : _load,
            icon: _loading
                ? const AppLoadingIndicator(size: 22)
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: AppPage(
        onRefresh: () => _load(background: true),
        children: [
          if (_error != null) Text(_error!),
          if (_loading)
            const Center(child: AppLoadingIndicator())
          else if (record == null && _error == null)
            const Text('This disposal is unavailable for your account.')
          else if (record != null)
            DisposalRecordDetails(
              record: record,
              receipt: _receipt,
              store: widget.store,
              onRefresh: () => _load(background: true),
              recordedAt: _date(record.disposedAt),
              verifiedAt: record.verifiedAt == null
                  ? null
                  : _date(record.verifiedAt!),
            ),
        ],
      ),
    );
  }
}

Object? _detailData(SmartBinDisposal? record) => record == null
    ? null
    : (
        record.disposalId,
        record.customerId,
        record.binCode,
        record.qrSessionId,
        record.itemType,
        record.disposalStatus,
        record.failureReason,
        record.disposedAt,
        record.verifiedAt,
        record.rewardPointsAwarded,
        record.rewardPointsReversed,
      );

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
