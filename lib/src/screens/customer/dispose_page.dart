import '../../widgets/app_loading_indicator.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_disposal_controller.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/qr_code_view.dart';
import '../../widgets/smart_bin_status.dart';
import '../../widgets/smart_bin_accepted_items.dart';
import '../../widgets/smart_bin_station_panel.dart';
import '../../widgets/app_confirmation.dart';
import 'smart_bin_demo_page.dart';
import 'rewards_page.dart';
import '../../widgets/disposal_presentation.dart';
import '../../widgets/disposal_record_card.dart';

class DisposePage extends StatefulWidget {
  const DisposePage({
    super.key,
    this.active = true,
    this.store,
    this.requestedBinId,
    this.requestVersion = 0,
    this.onViewRewards,
  });
  final bool active;
  final SmartBinDisposalStore? store;
  final String? requestedBinId;
  final int requestVersion;
  final VoidCallback? onViewRewards;

  @override
  State<DisposePage> createState() => _DisposePageState();
}

class _DisposePageState extends State<DisposePage>
    with WidgetsBindingObserver, RouteAware {
  SmartBinDisposalController? _controller;
  final _scroll = ScrollController(keepScrollOffset: false);
  RouteObserver<PageRoute<dynamic>>? _routeObserver;
  PageRoute<dynamic>? _route;
  bool _foreground = true;
  bool _away = false;
  bool _hadCompletion = false;
  String? _lastSessionId;
  bool _sessionPromptOpen = false;
  VoidCallback? _closeEnlargedQr;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      _controller =
          SmartBinDisposalController(
              widget.store ??
                  SupabaseSmartBinDisposalStore(Supabase.instance.client),
            )
            ..requestBin(widget.requestedBinId)
            ..start(active: widget.active);
      _controller!.addListener(_onWorkflowChange);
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

  void _syncActivity() =>
      _controller?.setActive(widget.active && _foreground && !_away);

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

  @override
  void didUpdateWidget(DisposePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.requestVersion != widget.requestVersion ||
        oldWidget.requestedBinId != widget.requestedBinId) {
      _controller?.requestBin(widget.requestedBinId);
    }
    _syncActivity();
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
    final category = controller.selectedCategory;
    bool available() =>
        mounted &&
        widget.active &&
        _foreground &&
        owner != null &&
        controller.store.userId == owner &&
        controller.currentSession?.qrSessionId == session.qrSessionId &&
        controller.selectedBinId == selected &&
        (!replace || controller.selectedCategory == category) &&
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
        subtitle: replace && category != null
            ? '${session.binCode} · ${category.label}'
            : session.binCode,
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
          await controller.cancel();
        }
      }
    } finally {
      _sessionPromptOpen = false;
    }
  }

  static final _guidanceButtonStyle = TextButton.styleFrom(
    alignment: AlignmentDirectional.centerStart,
    padding: const EdgeInsetsDirectional.only(end: 12),
    minimumSize: const Size(48, 48),
  );

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const AppPage(
        children: [
          ScreenTitle(title: 'Disposal QR', subtitle: 'Smart Bin disposal'),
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
        final showStation =
            session != null &&
            !session.isDemo &&
            session.sessionStatus == 'used' &&
            session.verifiedAt != null &&
            session.verifiedDeviceId != null &&
            (current == null ||
                (current.hasStationItem &&
                    session.declaredCategory?.code == current.itemType)) &&
            (controller.selectedBinId == null ||
                controller.selectedBinId == session.binCode);
        final generationFailed =
            session == null && controller.actionError != null;
        final selectedBin = controller.bins
            .where((bin) => bin.binCode == controller.selectedBinId)
            .firstOrNull;
        // Display the saved status. The server checks connection and readiness
        // when Generate QR is pressed, even if the saved status is Normal.
        final unavailable =
            selectedBin != null &&
            (!['normal', 'almost_full'].contains(selectedBin.status) ||
                selectedBin.fillLevel >= 90);
        final step = session?.sessionStatus == 'used'
            ? 2
            : session?.usableAt(controller.now) == true
            ? 1
            : 0;
        return RefreshIndicator(
          onRefresh: controller.refresh,
          child: AppPage(
            scrollController: _scroll,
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
              DisposalProgress(current: completion == null ? step : 3),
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
              if (controller.binSelectionNotice != null) ...[
                SurfaceCard(
                  child: Text(
                    controller.binSelectionNotice!,
                    key: const ValueKey('disposal-selection-notice'),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'YOUR SMART BIN',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 11,
                          letterSpacing: 1.3,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey('bin-${controller.selectedBinId}'),
                        initialValue: controller.selectedBinId,
                        isExpanded: true,
                        hint: const Text('Select Smart Bin'),
                        decoration: const InputDecoration(),
                        items: controller.bins
                            .map(
                              (bin) => DropdownMenuItem(
                                value: bin.binCode,
                                child: Text(
                                  '${bin.binCode} · ${bin.location.locationName}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged:
                            controller.busy ||
                                session?.usableAt(controller.now) == true ||
                                controller.operationOpen
                            ? null
                            : controller.selectBin,
                      ),
                      for (final bin in controller.bins.where(
                        (b) => b.binCode == controller.selectedBinId,
                      )) ...[
                        const SizedBox(height: 12),
                        _SelectedBinDetails(
                          bin: bin,
                          unavailable: unavailable,
                          status: bin.status,
                        ),
                      ],
                      if (controller.bins.isEmpty && !controller.loading)
                        const Text(
                          'No Smart Bins could be loaded. Use Reload to try again.',
                        ),
                      const SizedBox(height: 6),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextButton.icon(
                            style: _guidanceButtonStyle,
                            onPressed: () => showSmartBinAcceptedItems(
                              context,
                              store: controller.store,
                            ),
                            icon: const Icon(Icons.info_outline, size: 17),
                            label: const Text('Accepted items'),
                          ),
                          if (smartBinDemoBuildEnabled)
                            TextButton.icon(
                              style: _guidanceButtonStyle,
                              onPressed: () =>
                                  _openPage(const SmartBinDemoPage()),
                              icon: const Icon(
                                Icons.science_outlined,
                                size: 17,
                              ),
                              label: const Text('Try demo workflow'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              if (completion == null) const SizedBox(height: 14),
              if (completion == null)
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (payload != null) ...[
                        const Text(
                          'Show this to the bin scanner',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 14),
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
                        const SizedBox(height: 12),
                        const Text(
                          'Keep this code private. Use it only at the selected bin.',
                        ),
                      ] else if (showStation) ...[
                        SmartBinStationPanel(
                          key: ValueKey((
                            controller.store.userId,
                            session.qrSessionId,
                            current?.disposalStatus,
                          )),
                          store: controller.store,
                          sessionId: session.qrSessionId,
                          declaredCategory: session.declaredCategory,
                          recordId: current?.disposalId,
                          onReceipt: () => controller.refresh(background: true),
                          onStationState: (result) => controller.observeStation(
                            session.qrSessionId,
                            result,
                          ),
                          onViewRewards: widget.onViewRewards,
                          active: controller.stationActive,
                          windowOpen: controller.operationOpen,
                        ),
                      ] else ...[
                        DisposalGuidance(
                          icon: current != null
                              ? Icons.inventory_2_outlined
                              : generationFailed
                              ? Icons.sensors_off
                              : Icons.qr_code_2,
                          warning: generationFailed,
                          title: current != null
                              ? 'Deposit recorded'
                              : session != null
                              ? session.labelAt(controller.now)
                              : generationFailed
                              ? 'QR could not be generated'
                              : selectedBin == null
                              ? 'Choose a Smart Bin'
                              : 'Generate a disposal QR',
                          message: current != null
                              ? current.statusLabel
                              : session?.usableAt(controller.now) == true
                              ? 'Refresh QR to issue a replacement, or reload to check the session.'
                              : session?.sessionStatus == 'used'
                              ? 'A QR scan authorizes the bin. A separate deposit event creates your record.'
                              : generationFailed
                              ? 'No QR was issued. Check the message below before trying again.'
                              : 'Choose the item you are dropping off. Your QR code will be linked to this item and bin.',
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (session != null) ...[
                        if (!showStation)
                          Text(
                            session.labelAt(controller.now),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        Text('Session bin: ${session.binCode}'),
                        if (session.declaredCategory case final category?)
                          Text('Item for this QR: ${category.label}'),
                        if (!showStation)
                          Text('Expires ${_date(session.expiredAt)}'),
                        if (controller.readError != null)
                          const Text(
                            'Status above is from the last successful read.',
                          ),
                        const SizedBox(height: 12),
                      ],
                      if (!controller.categoryLocked) ...[
                        Text(
                          session?.usableAt(controller.now) == true
                              ? 'Item for replacement QR'
                              : 'What are you dropping off?',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          children: [
                            for (final category in DisposalItemCategory.values)
                              ChoiceChip(
                                label: Text(category.label),
                                avatar: Icon(
                                  smartBinItemIcon(category.code),
                                  size: 18,
                                ),
                                selected:
                                    controller.selectedCategory == category,
                                onSelected: controller.busy
                                    ? null
                                    : (_) =>
                                          controller.selectCategory(category),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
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
                      if ((!showStation || !controller.operationOpen) &&
                          !controller.needsTrayRecovery)
                        FilledButton(
                          onPressed: controller.canCreate
                              ? () => _confirmQrAction(replace: true)
                              : null,
                          child: Text(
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
                      if (controller.canCancel) ...[
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => _confirmQrAction(replace: false),
                          child: const Text('Cancel QR'),
                        ),
                      ],
                      if (session?.sessionStatus == 'used' && !showStation) ...[
                        const SizedBox(height: 8),
                        Text(
                          current == null
                              ? 'No disposal record has been received for this session. A scan alone does not confirm a deposit.'
                              : 'Disposal: ${current.statusLabel}',
                        ),
                      ],
                      if (current?.hasStationItem != true) ...[
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              size: 15,
                              color: context.colors.muted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'QR authorization does not award points. Disposals need separate verification.',
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              for (final recovery in controller.recoveries.where(
                (r) => !showStation || session.qrSessionId != r.sessionId,
              )) ...[
                SurfaceCard(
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
                const SizedBox(height: 14),
              ],
              const Text(
                'Disposal history',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              if (controller.records.isEmpty && !controller.loading)
                SurfaceCard(
                  child: Column(
                    children: [
                      Icon(
                        Icons.history,
                        color: context.colors.muted,
                        size: 28,
                      ),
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
              for (final record in controller.records) ...[
                DisposalHistoryCard(
                  record: record,
                  recordedAt: _date(record.disposedAt),
                  onTap: () => _openDetail(record),
                ),
                const SizedBox(height: 10),
              ],
              if (controller.hasMore)
                OutlinedButton(
                  onPressed: controller.loading || controller.busy
                      ? null
                      : controller.loadMore,
                  child: const Text('Load older disposals'),
                ),
            ],
          ),
        );
      },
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
    final rewarded = result.stage == StationStage.mouseRewarded;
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

class _SelectedBinDetails extends StatelessWidget {
  const _SelectedBinDetails({
    required this.bin,
    required this.unavailable,
    required this.status,
  });
  final String status;
  final DisposalBin bin;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final displayStatus = status;
    final showFill = smartBinStatusLabel(displayStatus) != 'Unavailable';
    Widget divider() => Divider(height: 20, color: context.colors.lineSoft);
    return Container(
      key: const ValueKey('disposal-bin-metrics'),
      padding: const EdgeInsets.all(14),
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
                    child: StatusBadge(
                      smartBinStatusLabel(displayStatus),
                      color: unavailable ? AppColors.amber : AppColors.green,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (showFill) ...[
            divider(),
            _BinInfoRow(
              label: 'Fill level',
              value: '${bin.fillLevel.toStringAsFixed(0)}%',
            ),
          ],
        ],
      ),
    );
  }
}

class _BinInfoRow extends StatelessWidget {
  const _BinInfoRow({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) => InfoRow(label: label, value: value);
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
        record.disposedAt,
        record.verifiedAt,
      );

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
