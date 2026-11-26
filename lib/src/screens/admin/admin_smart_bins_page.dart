import 'dart:async';
import '../../services/bin_clearance_store.dart';
import '../shared/bin_clearance_page.dart';
import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import '../../theme/app_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/smart_bin_disposal_data.dart';
import '../../models/smart_bin_admin_disposal.dart';
import '../../services/smart_bin_admin_controller.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../services/smart_bin_device_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/disposal_record_card.dart' show disposalItemTitle;
import '../../widgets/admin_mouse_review.dart';
import 'admin_smart_bin_editor.dart';
import 'admin_smart_bin_removal_dialog.dart';
import 'admin_bin_device_dialog.dart';
import '../customer/smart_bin_demo_page.dart';

class AdminSmartBinsPage extends StatelessWidget {
  const AdminSmartBinsPage({
    super.key,
    this.store,
    this.clearanceStore,
    this.deviceStore,
    this.initialSearch = '',
  });
  final ClearanceStore? clearanceStore;
  final SmartBinDeviceStore? deviceStore;
  final String initialSearch;
  final SmartBinAdminStore? store;
  @override
  Widget build(BuildContext context) => _AdminSmartBinWorkspace(
    store: store,
    clearanceStore: clearanceStore,
    deviceStore: deviceStore,
    section: SmartBinAdminSection.bins,
    initialSearch: initialSearch,
  );
}

class AdminSmartBinDisposalsPage extends StatelessWidget {
  const AdminSmartBinDisposalsPage({
    super.key,
    this.store,
    this.initialSearch = '',
  });
  final String initialSearch;
  final SmartBinAdminStore? store;
  @override
  Widget build(BuildContext context) => _AdminSmartBinWorkspace(
    store: store,
    section: SmartBinAdminSection.disposals,
    initialSearch: initialSearch,
  );
}

class _AdminSmartBinWorkspace extends StatefulWidget {
  const _AdminSmartBinWorkspace({
    required this.section,
    this.clearanceStore,
    this.deviceStore,
    this.store,
    this.initialSearch = '',
  });
  final String initialSearch;
  final SmartBinAdminSection section;
  final ClearanceStore? clearanceStore;
  final SmartBinDeviceStore? deviceStore;
  final SmartBinAdminStore? store;
  @override
  State<_AdminSmartBinWorkspace> createState() =>
      _AdminSmartBinWorkspaceState();
}

class _AdminSmartBinWorkspaceState extends State<_AdminSmartBinWorkspace> {
  late final SmartBinAdminController data;
  String? _owner;
  List<BinClearance>? _openTasks;
  Map<String, BinClearance> _byBin = {};
  bool _dispatchFailed = false, _dispatchLoading = false;
  int _dispatchRead = 0;
  Timer? _dispatchPoll;
  ClearanceStore get _clearanceStore =>
      widget.clearanceStore ?? SupabaseClearanceStore(Supabase.instance.client);
  Future<void> _readDispatch() async {
    final owner = data.owner;
    if (widget.section != SmartBinAdminSection.bins ||
        owner == null ||
        data.accessDenied) {
      return;
    }
    final read = ++_dispatchRead;
    _dispatchLoading = true;
    try {
      final tasks = await _clearanceStore.list(null);
      if (!mounted ||
          read != _dispatchRead ||
          data.owner != owner ||
          data.accessDenied) {
        return;
      }
      setState(() {
        _openTasks = tasks.where((t) => !t.history).toList();
        _byBin = {for (final t in _openTasks!) t.code: t};
        _dispatchFailed = false;
      });
    } catch (_) {
      if (mounted && read == _dispatchRead && data.owner == owner) {
        setState(() => _dispatchFailed = true);
      }
    } finally {
      if (read == _dispatchRead) _dispatchLoading = false;
    }
  }

  Future<void> _openDispatch(DispatchView view, {String? taskId}) async {
    await Navigator.push(
      context,
      StaffAppearance.route<void>(
        context,
        builder: (_) => BinClearancePage(
          admin: true,
          initialView: view,
          taskId: taskId,
          store: widget.clearanceStore,
        ),
      ),
    );
    if (mounted) await _readDispatch();
  }

  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    data = SmartBinAdminController(
      widget.store ?? SupabaseSmartBinAdminStore(Supabase.instance.client),
      widget.section,
    );
    _owner = data.owner;
    if (widget.section == SmartBinAdminSection.bins) {
      unawaited(_readDispatch());
      _dispatchPoll = Timer.periodic(const Duration(seconds: 30), (_) {
        if (ModalRoute.of(context)?.isCurrent == true && !_dispatchLoading) {
          unawaited(_readDispatch());
        }
      });
    }
    data.addListener(_accountChanged);
    if (widget.initialSearch.isNotEmpty) {
      search.text = widget.initialSearch;
      data.filter(search: widget.initialSearch);
    }
  }

  void _accountChanged() {
    if (_owner == data.owner) return;
    _owner = data.owner;
    _dispatchRead++;
    _dispatchLoading = false;
    _openTasks = null;
    _byBin = {};
    _dispatchFailed = false;
    unawaited(_readDispatch());
    search.clear();
  }

  @override
  void dispose() {
    _dispatchPoll?.cancel();
    data.removeListener(_accountChanged);
    data.dispose();
    search.dispose();
    super.dispose();
  }

  String _code(String code) => code;

  void _section(SmartBinAdminSection section) {
    if (data.section == section) return;
    search.clear();
    data.filter(section: section);
  }

  Future<void> _edit({Object? record}) async {
    final owner = data.owner;
    final saved = await showAdminBinEditor(
      context,
      data.store,
      record: record as DisposalBin?,
    );
    if (saved != null &&
        mounted &&
        data.owner == owner &&
        data.store.userId == owner) {
      await data.refresh();
      if (mounted && data.owner == owner && data.store.userId == owner) {
        await AppNotice.show(
          context,
          record == null
              ? 'Smart Bin added.\nBin code: $saved'
              : 'Smart Bin updated.',
          title: record == null
              ? 'Added successfully!'
              : 'Updated successfully!',
          kind: NoticeKind.success,
          centerMessage: true,
        );
      }
    }
  }

  Future<void> _details(Object record, {bool review = false}) async {
    final openedOwner = data.owner;
    final openedAt = DateTime.now();
    await showEcoDialog<void>(
      context: context,
      builder: (_) => AnimatedBuilder(
        animation: data,
        builder: (context, _) {
          final allowed =
              openedOwner != null &&
              openedOwner == data.owner &&
              !data.accessDenied;
          // Never leave another account's cached details open after sign-out.
          return EcoDialog(
            title: Text(
              review
                  ? record is SmartBinDisposal && record.hardwareMouse
                        ? 'Mouse disposal review'
                        : 'Disposal review'
                  : record is SmartBinDisposal
                  ? 'Disposal details'
                  : 'Record details',
            ),
            scrollable: true,
            content: SizedBox(
              width: 520,
              child: allowed
                  ? review &&
                            record is SmartBinAdminDisposal &&
                            record.hasMouseReview
                        ? AdminMouseReview(
                            record: record,
                            store: data.store,
                            onDecision: () => data.refresh(silent: true),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Snapshot opened ${_time(openedAt)}',
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 14),
                              _RecordDetails(
                                record: record,
                                connected: record is DisposalBin
                                    ? data.connected(record.binCode)
                                    : null,
                              ),
                              if (record is SmartBinAdminDisposal &&
                                  record.hasMouseReview)
                                OutlinedButton.icon(
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    _details(record, review: true);
                                  },
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  label: const Text('View disposal photos'),
                                ),
                            ],
                          )
                  : const Text(
                      'Administrator access changed. Close this window and sign in again.',
                    ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _manageDevice(DisposalBin bin) async {
    final owner = data.owner;
    final saved = await showAdminBinDeviceDialog(
      context,
      widget.deviceStore ??
          SupabaseSmartBinDeviceStore(Supabase.instance.client),
      code: bin.binCode,
      name: bin.location.locationName,
    );
    if (saved == true &&
        mounted &&
        owner == data.owner &&
        owner == data.store.userId) {
      await data.refresh();
      if (mounted && owner == data.owner && owner == data.store.userId) {
        await AppNotice.show(
          context,
          'Device assigned. Restart the station, check its new readings, then enable the destination bin.',
          title: 'Device assigned',
          kind: NoticeKind.success,
        );
      }
    }
  }

  Future<void> _changeBin(DisposalBin bin, AdminBinAction action) async {
    final owner = data.owner;
    final done = await showAdminBinAction(
      context,
      data.store,
      bin,
      action: action,
    );
    if (done == true &&
        mounted &&
        owner == data.owner &&
        owner == data.store.userId) {
      await data.refresh();
      if (mounted && owner == data.owner && owner == data.store.userId) {
        if (action == AdminBinAction.restore) {
          await _showRestored();
          return;
        }
        await AppNotice.show(
          context,
          switch (action) {
            AdminBinAction.delete => 'Smart Bin deleted.',
            AdminBinAction.archive => 'Smart Bin archived.',
            AdminBinAction.restore => 'Smart Bin restored as Unavailable.',
          },
          kind: NoticeKind.success,
          title: switch (action) {
            AdminBinAction.delete => 'Deleted successfully!',
            AdminBinAction.archive => 'Archived successfully!',
            AdminBinAction.restore => 'Restored successfully!',
          },
          centerMessage: true,
        );
      }
    }
  }

  Future<void> _showRestored() => showEcoDialog<void>(
    context: context,
    builder: (context) => EcoDialog(
      key: const Key('bin-restored-notice'),
      title: const Text('Restored successfully!'),
      icon: CircleAvatar(
        radius: 28,
        backgroundColor: context.colors.green.withValues(alpha: .12),
        child: Icon(
          Icons.check_circle_outline,
          color: context.colors.green,
          size: 30,
        ),
      ),
      scrollable: true,
      content: Semantics(
        liveRegion: true,
        child: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'This bin is back in your current bin list.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: context.colors.red.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Expanded(child: Text('Status')),
                    Text(
                      'Unavailable',
                      style: TextStyle(
                        color: context.colors.red,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Connect an ESP32 before enabling this bin.',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.colors.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Got it'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: data,
    builder: (context, _) {
      final bins = data.section == SmartBinAdminSection.bins;
      final disposals = data.section == SmartBinAdminSection.disposals;
      final sortOptions = bins
          ? smartBinAdminSortOptions
          : smartBinAdminDisposalSortOptions;
      final directory = bins;
      final filters = switch (data.section) {
        SmartBinAdminSection.bins => const {
          'all': 'All',
          'normal': 'Normal',
          'almost_full': 'Almost full',
          'full': 'Full',
          'unavailable': 'Unavailable',
          'archived': 'Archived',
        },
        SmartBinAdminSection.disposals => const {
          'all': 'All',
          'pending': 'Pending verification',
          'accepted': 'Accepted',
          'rejected': 'Rejected',
          'reviewed': 'Reviewed',
        },
        SmartBinAdminSection.sessions => const {
          'all': 'All',
          'active': 'Active',
          'used': 'QR authorized',
          'expired': 'Expired',
          'failed': 'Failed / cancelled',
        },
      };
      return AppPage(
        maxWidth: 1240,
        padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
        children: [
          Row(
            children: [
              Expanded(
                child: AdminHeader(
                  title: directory
                      ? 'Existing Smart Bins'
                      : 'Smart Bin disposals',
                  subtitle: directory
                      ? 'Bin locations, fill levels and latest updates'
                      : 'Disposal records and QR activity',
                  owner: directory ? 'Manage' : 'Records',
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Refresh Smart Bin data',
                onPressed: data.showLoading
                    ? null
                    : () {
                        data.refresh();
                        _readDispatch();
                      },
                icon: data.showLoading
                    ? const AppLoadingIndicator(size: 22)
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          if (directory && data.owner != null && !data.accessDenied) ...[
            const SizedBox(height: 16),
            _DispatchSummary(
              key: const ValueKey('admin-bin-clearances'),
              tasks: _openTasks,
              failed: _dispatchFailed,
              retry: _readDispatch,
              open: _openDispatch,
            ),
          ],
          if (!directory) ...[
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Disposal records'),
                  selected: data.section == SmartBinAdminSection.disposals,
                  onSelected: (_) => _section(SmartBinAdminSection.disposals),
                ),
                ChoiceChip(
                  label: const Text('QR activity'),
                  selected: data.section == SmartBinAdminSection.sessions,
                  onSelected: (_) => _section(SmartBinAdminSection.sessions),
                ),
                if (smartBinDemoBuildEnabled)
                  OutlinedButton.icon(
                    onPressed: data.owner == null || data.accessDenied
                        ? null
                        : () => Navigator.of(context).push(
                            StaffAppearance.route<void>(
                              context,
                              builder: (_) =>
                                  const SmartBinDemoPage(adminView: true),
                            ),
                          ),
                    icon: const Icon(Icons.science_outlined, size: 18),
                    label: const Text('Demo access'),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          TextField(
            controller: search,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: bins
                  ? 'Search bin code, location name or address'
                  : disposals
                  ? 'Search customer, bin or item'
                  : 'Filter by customer ID',
              hintText: bins
                  ? 'For example, SB-JHR-001, Bukit Siput or Segamat'
                  : disposals
                  ? 'Customer name, bin code, location name, item or record ID'
                  : 'Paste a complete customer ID from record details',
              counterText: '',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        search.clear();
                        data.filter(search: '');
                      },
                    ),
            ),
            onChanged: (value) => data.filter(search: value),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, size) {
              final fields = Wrap(
                key: const ValueKey('admin-bin-filters'),
                spacing: 14,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: 250,
                    child: ecoSelectField<String>(
                      context,
                      key: ValueKey('${data.section}-${data.status}'),
                      initialValue: data.status,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: [
                        for (final f in filters.entries)
                          DropdownMenuItem(value: f.key, child: Text(f.value)),
                      ],
                      onChanged: (value) {
                        if (value != null) data.filter(status: value);
                      },
                    ),
                  ),
                  if (disposals)
                    SizedBox(
                      width: 250,
                      child: ecoSelectField<String>(
                        context,
                        key: ValueKey('admin-disposal-period-${data.period}'),
                        initialValue: data.period,
                        decoration: const InputDecoration(labelText: 'Date'),
                        items: [
                          for (final option
                              in smartBinAdminDisposalPeriods.entries)
                            DropdownMenuItem(
                              value: option.key,
                              child: Text(option.value),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) data.filter(period: value);
                        },
                      ),
                    ),
                  if (bins || disposals)
                    SizedBox(
                      width: 300,
                      child: ecoSelectField<String>(
                        context,
                        key: ValueKey('admin-bin-sort-${data.sort}'),
                        initialValue: data.sort,
                        decoration: const InputDecoration(
                          labelText: 'Sort by',
                          prefixIcon: Icon(Icons.swap_vert),
                        ),
                        items: [
                          for (final option in sortOptions.entries)
                            DropdownMenuItem(
                              value: option.key,
                              child: Text(option.value),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) data.filter(sort: value);
                        },
                      ),
                    ),
                ],
              );
              if (!directory) return fields;
              final add = FilledButton.icon(
                key: const ValueKey('admin-add-bin'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: data.accessDenied || data.owner == null
                    ? null
                    : () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('Add bin'),
              );
              if (size.maxWidth >= 760) {
                return Row(
                  children: [
                    Expanded(child: fields),
                    const SizedBox(width: 16),
                    add,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  fields,
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerRight, child: add),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          if (data.error != null) ...[
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: data.showLoading ? null : () => data.refresh(),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (directory && data.connectionsUnavailable)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text('Bin connection information is not available yet.'),
            ),
          if (directory && data.loaded && !data.lifecycleAvailable)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text(
                'Archive and delete will be available after the database update is approved and installed.',
              ),
            ),
          if (!data.loaded && data.error == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: AppLoadingIndicator()),
            ),
          if (data.loaded && data.rows.isEmpty && data.error == null)
            SurfaceCard(
              child: Text(
                data.search.isNotEmpty ||
                        data.status != 'all' ||
                        data.period != 'all'
                    ? 'No records match these filters.'
                    : bins
                    ? 'No Smart Bins registered yet.'
                    : data.section == SmartBinAdminSection.sessions
                    ? 'No QR activity yet.'
                    : 'No disposal records yet.',
              ),
            ),
          if (directory && data.rows.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Bin directory',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
            ),
          for (final record in data.rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _recordCard(record),
            ),
          if (data.loaded && !data.accessDenied) ...[
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(
                  data.rows.isEmpty
                      ? '0 records on this page'
                      : 'Showing ${data.offset + 1}–${data.offset + data.rows.length}',
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: data.showLoading || data.offset == 0
                          ? null
                          : () => data.page(
                              data.offset - SmartBinAdminStore.pageSize,
                            ),
                      child: const Text('Previous'),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: data.showLoading || !data.hasMore
                          ? null
                          : () => data.page(
                              data.offset + SmartBinAdminStore.pageSize,
                            ),
                      child: const Text('Next'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ],
      );
    },
  );

  Widget _recordCard(Object record) {
    final now = DateTime.now();
    final (title, subtitle, badge, footer, icon) = switch (record) {
      DisposalBin b => (
        b.location.locationName,
        '${b.binCode} · ${b.location.address}',
        b.archivedAt == null ? _words(b.status) : 'Archived',
        b.archivedAt == null
            ? 'Fill level: ${b.fillLevel.toStringAsFixed(0)}% · Last updated: ${_time(b.lastUpdated)}'
            : 'Archived: ${_time(b.archivedAt!)}',
        Icons.delete_outline,
      ),
      SmartBinAdminDisposal d => (
        d.locationName ?? d.binCode,
        '${d.binCode} · ${disposalItemTitle(d)} · ${d.customerName ?? 'Customer ${_short(d.customerId)}'}',
        d.statusLabel,
        'Recorded ${_time(d.disposedAt)}',
        smartBinItemIcon(d.itemType),
      ),
      SmartBinDisposal d => (
        _code(d.binCode),
        '${disposalItemTitle(d)} · Customer ${_short(d.customerId)}',
        d.statusLabel,
        'Recorded ${_time(d.disposedAt)}',
        smartBinItemIcon(d.itemType),
      ),
      DisposalQrSession s => (
        _code(s.binCode),
        'Customer ${_short(s.customerId)} · Session ${_short(s.qrSessionId)}',
        s.labelAt(now),
        'Created ${_time(s.createdAt)}',
        Icons.qr_code,
      ),
      _ => throw StateError('Unsupported admin record'),
    };
    final tone = context.colors.tone(switch (record) {
      DisposalBin b when b.archivedAt != null => AppColors.red,
      DisposalBin b => switch (b.status) {
        'normal' => AppColors.green,
        'almost_full' => AppColors.amber,
        'full' || 'unavailable' => AppColors.red,
        _ => AppColors.muted,
      },
      SmartBinDisposal d => switch (d.disposalStatus) {
        'accepted' => AppColors.green,
        'rejected' => AppColors.red,
        'reviewed' => AppColors.blue,
        _ => AppColors.amber,
      },
      DisposalQrSession s =>
        s.sessionStatus == 'used'
            ? AppColors.blue
            : s.usableAt(now)
            ? AppColors.green
            : AppColors.muted,
      _ => AppColors.muted,
    });
    return SurfaceCard(
      onTap: () => _details(record),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: context.colors.green),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      style: TextStyle(color: context.colors.muted),
                    ),
                  ],
                ),
              ),
              if (record is DisposalBin && record.archivedAt == null) ...[
                IconButton(
                  tooltip: 'Edit bin',
                  onPressed: data.accessDenied
                      ? null
                      : () => _edit(record: record),
                  icon: const Icon(Icons.edit_outlined),
                ),
                if (data.lifecycleAvailable)
                  PopupMenuButton<Object>(
                    tooltip: 'Bin actions',
                    enabled: !data.accessDenied && data.owner != null,
                    onSelected: (action) => action == 'device'
                        ? _manageDevice(record)
                        : _changeBin(record, action as AdminBinAction),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'device',
                        child: Text('Manage device'),
                      ),
                      const PopupMenuItem(
                        value: AdminBinAction.archive,
                        child: Text('Archive bin'),
                      ),
                      if (data.deletableCodes.contains(record.binCode))
                        const PopupMenuItem(
                          value: AdminBinAction.delete,
                          child: Text('Delete bin'),
                        ),
                    ],
                  ),
              ] else if (record is DisposalBin && data.lifecycleAvailable)
                PopupMenuButton<AdminBinAction>(
                  tooltip: 'Bin actions',
                  enabled: !data.accessDenied && data.owner != null,
                  onSelected: (action) => _changeBin(record, action),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: AdminBinAction.restore,
                      child: Text('Restore bin'),
                    ),
                  ],
                )
              else
                const Icon(Icons.chevron_right),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if ((record is SmartBinDisposal && record.isDemo) ||
                  (record is DisposalQrSession && record.isDemo))
                const StatusBadge('Demo', color: AppColors.amber),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badge,
                  style: TextStyle(color: tone, fontWeight: FontWeight.w700),
                ),
              ),
              if (record is DisposalBin && !data.accessDenied)
                if (_byBin[record.binCode] case final task?)
                  ActionChip(
                    avatar: Icon(
                      Icons.event_available_outlined,
                      size: 16,
                      color: task.status == 'queued'
                          ? context.colors.amber
                          : context.colors.blue,
                    ),
                    label: Text(task.label),
                    onPressed: () => _openDispatch(
                      task.status == 'queued'
                          ? DispatchView.unassigned
                          : DispatchView.working,
                      taskId: task.id,
                    ),
                  ),
              Text(
                footer,
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              if (record is SmartBinAdminDisposal)
                Text(
                  record.pointsLabel,
                  style: TextStyle(
                    color: context.colors.green,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (record is SmartBinAdminDisposal &&
                  record.hasMouseReview &&
                  record.disposalStatus == 'pending')
                OutlinedButton.icon(
                  onPressed: () => _details(record, review: true),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Review disposal'),
                ),
              if (record is DisposalBin)
                if (data.connected(record.binCode) case final connected?)
                  Semantics(
                    label:
                        'Bin connection: ${connected ? 'Connected' : 'Disconnected'}',
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (connected
                                    ? context.colors.green
                                    : context.colors.muted)
                                .withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            connected ? Icons.wifi : Icons.wifi_off,
                            size: 16,
                            color: connected
                                ? context.colors.green
                                : context.colors.muted,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              connected ? 'Connected' : 'Disconnected',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: connected
                                    ? context.colors.green
                                    : context.colors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecordDetails extends StatelessWidget {
  const _RecordDetails({required this.record, this.connected});
  final Object record;
  final bool? connected;
  @override
  Widget build(BuildContext context) {
    if (record case final SmartBinDisposal disposal) {
      return _DisposalDetails(disposal: disposal);
    }
    final fields = switch (record) {
      DisposalBin b => <(String, String)>[
        ('Bin', b.binCode),
        ('Location name', b.location.locationName),
        ('Address', b.location.address),
        ('Latitude', '${b.location.latitude}'),
        ('Longitude', '${b.location.longitude}'),
        ('Last saved status', _words(b.status)),
        ('Last reported fill level', '${b.fillLevel}%'),
        ('Last updated', _time(b.lastUpdated)),
        if (b.archivedAt != null) ('Archived', _time(b.archivedAt!)),
        if (connected != null)
          ('Bin connection', connected! ? 'Connected' : 'Disconnected'),
      ],
      SmartBinDisposal d => <(String, String)>[
        ('Disposal ID', d.disposalId),
        ('Customer ID', d.customerId),
        ('Bin code', d.binCode),
        ('QR session ID', d.qrSessionId),
        ('Item type', disposalItemTitle(d)),
        ('Disposal status', d.statusLabel),
        ('Recorded at', _time(d.disposedAt)),
        ('Verified at', _optionalTime(d.verifiedAt)),
        ('Recording device ID', d.recordedByDeviceId ?? 'Not recorded'),
        ('Device event ID', d.deviceEventId ?? 'Not recorded'),
      ],
      DisposalQrSession s => <(String, String)>[
        ('Session ID', s.qrSessionId),
        if (s.isDemo) ('Source', 'Demo shortcut — hardware skipped'),
        ('Customer ID', s.customerId),
        ('Bin code', s.binCode),
        ('Current QR status', s.labelAt(DateTime.now())),
        ('Stored QR status', _words(s.sessionStatus)),
        ('Created at', _time(s.createdAt)),
        ('Expires at', _time(s.expiredAt)),
        ('QR verified at', _optionalTime(s.verifiedAt)),
        ('Verifying device ID', s.verifiedDeviceId ?? 'Not recorded'),
        ('Verification request ID', s.verificationRequestId ?? 'Not recorded'),
        ('Deposit deadline', _optionalTime(s.evidenceDeadline)),
        ('Closed at', _optionalTime(s.closedAt)),
        (
          'Closure reason',
          s.failureReason == null ? 'Not recorded' : _words(s.failureReason!),
        ),
      ],
      _ => <(String, String)>[],
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (label, value) in fields)
          InfoRow(label: label, value: value, selectable: true),
      ],
    );
  }
}

class _DisposalDetails extends StatelessWidget {
  const _DisposalDetails({required this.disposal});
  final SmartBinDisposal disposal;

  @override
  Widget build(BuildContext context) {
    final d = disposal;
    final info = d is SmartBinAdminDisposal ? d : null;
    final tone = context.colors.tone(switch (d.disposalStatus) {
      'accepted' => AppColors.green,
      'rejected' => AppColors.red,
      'reviewed' => AppColors.blue,
      _ => AppColors.amber,
    });
    Widget fields(List<(String, String)> values) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (label, value) in values)
          InfoRow(label: label, value: value, selectable: true),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: tone.withValues(alpha: .25)),
          ),
          child: Column(
            children: [
              SoftIcon(
                icon: smartBinItemIcon(d.itemType),
                color: context.colors.green,
                size: 44,
              ),
              const SizedBox(height: 10),
              Text(
                disposalItemTitle(d),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.colors.ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                d.statusLabel,
                style: TextStyle(color: tone, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        fields([
          if (d.isDemo) ('Source', 'Demo shortcut — hardware skipped'),
          if (info?.customerName != null) ('Customer', info!.customerName!),
          ('Customer ID', d.customerId),
          if (info?.locationName != null)
            ('Location name', info!.locationName!),
          ('Bin code', d.binCode),
          ('Recorded at', _time(d.disposedAt)),
          ('Verified at', _optionalTime(d.verifiedAt)),
        ]),
        if (info != null) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.colors.green.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(label: 'Reward points', value: info.pointsLabel),
                if (info.reversedPoints > 0) ...[
                  const SizedBox(height: 6),
                  Text('Originally awarded: ${info.awardedPoints} points.'),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        fields([
          ('Disposal ID', d.disposalId),
          ('QR session ID', d.qrSessionId),
        ]),
        ExpansionTile(
          title: const Text('Device details'),
          children: [
            fields([
              ('Recording device ID', d.recordedByDeviceId ?? 'Not recorded'),
              ('Device event ID', d.deviceEventId ?? 'Not recorded'),
            ]),
          ],
        ),
      ],
    );
  }
}

String _short(String value) =>
    value.length > 12 ? '${value.substring(0, 8)}…' : value;
String _words(String value) => value.isEmpty
    ? 'Unknown'
    : '${value[0].toUpperCase()}${value.substring(1).replaceAll('_', ' ')}';
String _time(DateTime value) {
  final t = value.toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
}

String _optionalTime(DateTime? value) =>
    value == null ? 'Not recorded' : _time(value);

class _DispatchSummary extends StatelessWidget {
  const _DispatchSummary({
    super.key,
    required this.tasks,
    required this.failed,
    required this.retry,
    required this.open,
  });
  final List<BinClearance>? tasks;
  final bool failed;
  final VoidCallback retry;
  final ValueChanged<DispatchView> open;
  @override
  Widget build(BuildContext context) {
    final rows = tasks ?? const <BinClearance>[];
    final queued = rows.where(DispatchView.unassigned.includes).length;
    final sensor = rows.where((t) => t.status == 'awaiting_reading').length;
    final progress = rows.where(DispatchView.working.includes).length - sensor;
    final action = FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
      onPressed: () =>
          open(queued > 0 ? DispatchView.unassigned : DispatchView.working),
      icon: const Icon(Icons.arrow_forward),
      label: Text(queued > 0 ? 'View unassigned ($queued)' : 'View clearances'),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Bin dispatch',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (tasks != null) ...[
          Row(
            children: [
              if (queued > 0) ...[
                Icon(Icons.circle, size: 11, color: context.colors.amber),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  queued == 0
                      ? 'No bins awaiting assignment'
                      : '$queued ${queued == 1 ? 'needs' : 'need'} assignment',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: context.colors.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (queued + progress + sensor > 0)
            Text(
              '$progress in progress · $sensor awaiting sensor',
              style: TextStyle(color: context.colors.muted),
            ),
        ] else if (!failed)
          const LinearProgressIndicator(),
        if (failed)
          TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh),
            label: Text(
              tasks == null
                  ? 'Retry dispatch summary'
                  : 'Update last known counts',
            ),
          ),
      ],
    );
    return SurfaceCard(
      color: queued > 0
          ? Color.lerp(context.colors.panel, context.colors.greenSoft, .65)
          : null,
      child: LayoutBuilder(
        builder: (context, size) => size.maxWidth >= 540
            ? Row(
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 16),
                  action,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [info, const SizedBox(height: 12), action],
              ),
      ),
    );
  }
}
