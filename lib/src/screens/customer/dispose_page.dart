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
            .where((bin) => bin.binId == controller.selectedBinId)
            .firstOrNull;
        // Public monitoring can rule out a bin. Only the server can confirm
        // private device connectivity and authorize a new QR.
        final unavailable =
            selectedBin != null &&
            (!['normal', 'almost_full'].contains(selectedBin.status) ||
                selectedBin.fillLevel >= 90 ||
                selectedBin.location.operatingStatus != 'active');
        final step = session?.sessionStatus == 'used'
            ? 2
            : session?.usableAt(controller.now) == true
            ? 1
            : 0;
        return RefreshIndicator(
          onRefresh: controller.refresh,
          child: AppPage(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(20, 20, 12, 20),
                decoration: BoxDecoration(
                  gradient: AppGradients.brand,
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Disposal QR',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 27,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'A small drop. A better tomorrow.',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Reload disposal data',
                      onPressed: controller.loading || controller.busy
                          ? null
                          : controller.refresh,
                      icon: controller.loading || controller.busy
                          ? const AppLoadingIndicator(
                              size: 22,
                              color: Colors.white,
                              semanticsLabel: 'Loading disposal data',
                            )
                          : const Icon(Icons.refresh, color: Colors.white),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _DisposalSteps(current: step),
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
                              value: bin.binId,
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
                      (b) => b.binId == controller.selectedBinId,
                    )) ...[
                      const SizedBox(height: 12),
                      _SelectedBinDetails(bin: bin, unavailable: unavailable),
                    ],
                    if (controller.bins.isEmpty && !controller.loading)
                      const Text(
                        'No Smart Bins could be loaded. Use Reload to try again.',
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => showSmartBinAcceptedItems(context),
                        icon: const Icon(Icons.info_outline, size: 17),
                        label: const Text('Accepted items'),
                      ),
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
                      _DisposalGuidance(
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
                        'Session bin: ${_binLabel(controller.bins, session.binId)}',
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
                          ? controller.create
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
                        onPressed: controller.cancel,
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
                        '${_binLabel(controller.bins, record.binId)}\n${_date(record.disposedAt)}\n${record.statusLabel}',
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
  const _SelectedBinDetails({required this.bin, required this.unavailable});
  final DisposalBin bin;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final showFill = smartBinStatusLabel(bin.status) != 'Unavailable';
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
                      smartBinStatusLabel(bin.status),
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
          _BinInfoRow(
            label: 'Monitoring updated',
            value: _date(bin.lastUpdated),
          ),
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

class _DisposalSteps extends StatelessWidget {
  const _DisposalSteps({required this.current});
  final int current;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var index = 0; index < 3; index++)
        Expanded(
          child: Semantics(
            key: ValueKey('disposal-step-$index'),
            label: 'Step ${index + 1} of 3',
            selected: index == current,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: index == 0
                            ? Colors.transparent
                            : context.colors.line,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Container(
                        width: 27,
                        height: 27,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: index <= current
                              ? context.colors.green
                              : context.colors.lineSoft,
                        ),
                        child: index < current
                            ? Icon(
                                Icons.check,
                                size: 16,
                                color: Theme.of(context).colorScheme.onPrimary,
                              )
                            : Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: index == current
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : context.colors.muted,
                                ),
                              ),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: index == 2
                            ? Colors.transparent
                            : context.colors.line,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  ['Choose bin', 'Show QR', 'Deposit'][index],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: index == current
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: index == current
                        ? context.colors.greenDeep
                        : context.colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _DisposalGuidance extends StatelessWidget {
  const _DisposalGuidance({
    required this.icon,
    required this.title,
    required this.message,
    required this.warning,
  });
  final IconData icon;
  final String title, message;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
    child: Column(
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: warning
                ? context.colors.amberSoft
                : context.colors.greenSoft,
          ),
          child: Icon(
            icon,
            size: 27,
            color: warning ? context.colors.amber : context.colors.greenDeep,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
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
                  const Text('Smart Bin ID'),
                  SelectableText(record.binId),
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
                  const Text(
                    'This record does not confirm a reward allocation. Recognition, measured weight and rewards are not available in this phase.',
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
        record.binId,
        record.qrSessionId,
        record.itemType,
        record.disposalStatus,
        record.disposedAt,
        record.verifiedAt,
      );

String _binLabel(List<DisposalBin> bins, String id) {
  for (final bin in bins) {
    if (bin.binId == id) return bin.binCode;
  }
  return id;
}

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int number) => number.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
