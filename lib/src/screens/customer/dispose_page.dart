import '../../widgets/app_loading_indicator.dart';
import 'dart:async';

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
import '../../widgets/app_confirmation.dart';
import 'smart_bin_demo_page.dart';
import '../../widgets/disposal_presentation.dart';

class DisposePage extends StatefulWidget {
  const DisposePage({
    super.key,
    this.active = true,
    this.store,
    this.requestedBinId,
    this.requestVersion = 0,
  });
  final bool active;
  final SmartBinDisposalStore? store;
  final String? requestedBinId;
  final int requestVersion;

  @override
  State<DisposePage> createState() => _DisposePageState();
}

class _DisposePageState extends State<DisposePage> with WidgetsBindingObserver {
  SmartBinDisposalController? _controller;
  bool _foreground = true;
  bool _sessionPromptOpen = false;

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
    } catch (_) {
      // Also supports an unconfigured local build without fake fixtures.
    }
  }

  @override
  void didUpdateWidget(DisposePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.requestVersion != widget.requestVersion ||
        oldWidget.requestedBinId != widget.requestedBinId) {
      _controller?.requestBin(widget.requestedBinId);
    }
    _controller?.setActive(widget.active && _foreground);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _controller?.setActive(widget.active && _foreground);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _openDetail(SmartBinDisposal record) async {
    final controller = _controller!;
    controller.setActive(false);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DisposalDetailPage(
          store: controller.store,
          disposalId: record.disposalId,
        ),
      ),
    );
    if (mounted) controller.setActive(widget.active && _foreground);
  }

  Future<void> _confirmQrAction({required bool replace}) async {
    final controller = _controller;
    if (controller == null || _sessionPromptOpen) return;
    final session = controller.session;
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
        controller.session?.qrSessionId == session.qrSessionId &&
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
          await controller.cancel();
        }
      }
    } finally {
      _sessionPromptOpen = false;
    }
  }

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
        final session = controller.session;
        final current = controller.currentDisposal;
        final payload = controller.qrPayload;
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
            children: [
              DisposalPageHeader(
                loading: controller.loading || controller.busy,
                onRefresh: controller.refresh,
              ),
              const SizedBox(height: 18),
              DisposalProgress(current: step),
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
                      decoration: const InputDecoration(
                        labelText: 'Select Smart Bin',
                      ),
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
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () => showSmartBinAcceptedItems(context),
                          icon: const Icon(Icons.info_outline, size: 17),
                          label: const Text('Accepted items'),
                        ),
                        if (smartBinDemoBuildEnabled)
                          TextButton.icon(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const SmartBinDemoPage(),
                              ),
                            ),
                            icon: const Icon(Icons.science_outlined, size: 17),
                            label: const Text('Try demo workflow'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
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
                      Center(
                        child: ColoredBox(
                          color: Colors.white,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: QrCodeView(data: payload),
                          ),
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
                            : 'Generate a temporary QR code for this bin. Its connection and availability will be checked first.',
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (session != null) ...[
                      Text(
                        session.labelAt(controller.now),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Session bin: ${_binLabel(controller.bins, session.binCode)}',
                      ),
                      Text('Expires ${_date(session.expiredAt)}'),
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
                    FilledButton(
                      onPressed: controller.canCreate
                          ? () => _confirmQrAction(replace: true)
                          : null,
                      child: Text(
                        controller.busy
                            ? 'Please wait…'
                            : session == null
                            ? 'Generate QR'
                            : 'Refresh QR',
                      ),
                    ),
                    if (controller.canCancel)
                      OutlinedButton(
                        onPressed: () => _confirmQrAction(replace: false),
                        child: const Text('Cancel QR'),
                      ),
                    if (session?.sessionStatus == 'used') ...[
                      const SizedBox(height: 8),
                      Text(
                        current == null
                            ? 'No disposal record has been received for this session. A scan alone does not confirm a deposit.'
                            : 'Disposal: ${current.statusLabel}',
                      ),
                    ],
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
                ),
              ),
              const SizedBox(height: 20),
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
                SurfaceCard(
                  child: Material(
                    color: Colors.transparent,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(record.itemLabel),
                      subtitle: Text(
                        '${_binLabel(controller.bins, record.binCode)}\n${_date(record.disposedAt)}\n${record.statusLabel}${record.isDemo ? ' · Demo' : ''}',
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _openDetail(record),
                    ),
                  ),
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
          divider(),
          _BinInfoRow(label: 'Last bin update', value: _date(bin.lastUpdated)),
        ],
      ),
    );
  }
}

class _BinInfoRow extends StatelessWidget {
  const _BinInfoRow({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        flex: 2,
        child: Text(
          label,
          style: TextStyle(
            color: context.colors.muted,
            fontSize: 12,
            height: 1.4,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        flex: 3,
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
      ),
    ],
  );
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
      if (!mounted || version != _version || owner != widget.store.userId) {
        return;
      }
      _fetching = false;
      if (_loading ||
          _error != null ||
          _detailData(_record) != _detailData(record)) {
        setState(() {
          _record = record;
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
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusBadge(record.statusLabel, color: AppColors.blue),
                  const SizedBox(height: 16),
                  Text(
                    record.itemLabel,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Recorded: ${_date(record.disposedAt)}'),
                  const SizedBox(height: 12),
                  const Text('Disposal ID'),
                  SelectableText(record.disposalId),
                  const SizedBox(height: 12),
                  const Text('Smart Bin code'),
                  SelectableText(record.binCode),
                  const SizedBox(height: 12),
                  const Text('QR session ID'),
                  SelectableText(record.qrSessionId),
                  const SizedBox(height: 12),
                  Text(
                    record.verifiedAt == null
                        ? 'Verification: awaiting trusted processing'
                        : 'Verified: ${_date(record.verifiedAt!)}',
                  ),
                  const SizedBox(height: 16),
                  Text(
                    record.isDemo
                        ? 'Demo shortcut: hardware was skipped. Check Rewards for the points recorded in your wallet.'
                        : 'Points are awarded after the item is accepted, using the reward rule for its item type.',
                  ),
                ],
              ),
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

String _binLabel(List<DisposalBin> bins, String id) {
  for (final bin in bins) {
    if (bin.binCode == id) return bin.binCode;
  }
  return id;
}

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
