import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/home_collection_data.dart';
import '../../models/pickup_exception_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/home_collection_store.dart';
import '../../services/pickup_exception_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class HomeCollectionAdminPage extends StatefulWidget {
  const HomeCollectionAdminPage({super.key, this.store, this.exceptionStore});

  final HomeCollectionStore? store;
  final PickupExceptionStore? exceptionStore;

  @override
  State<HomeCollectionAdminPage> createState() =>
      _HomeCollectionAdminPageState();
}

class _HomeCollectionAdminPageState extends State<HomeCollectionAdminPage> {
  HomeCollectionStore get store =>
      widget.store ??
      SupabaseHomeCollectionStore(
        Supabase.instance.client,
        CollectionRole.admin,
      );
  PickupExceptionStore get exceptionStore =>
      widget.exceptionStore ??
      SupabasePickupExceptionStore(Supabase.instance.client);

  Stream<List<CollectionJob>>? _jobs;
  Future<List<CollectorAccount>>? _collectors;
  String? _busyId;
  String? _selectedId;
  String _query = '';
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() {
      _jobs = store.watchJobs();
      _collectors = store.loadCollectors();
    });
  }

  Future<void> _run(String bookingId, Future<void> Function() action) async {
    setState(() => _busyId = bookingId);
    try {
      await action();
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _markPayoutPaid(CollectionJob job) async {
    final reference = await showDialog<String>(
      context: context,
      builder: (_) => _PayoutReferenceDialog(job: job),
    );
    if (reference != null && mounted) {
      await _run(
        job.bookingId,
        () => store.markPayoutPaid(job.bookingId, reference),
      );
    }
  }

  Future<void> _issueCertificate(CollectionJob job) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Issue data wipe certificate?'),
        content: Text(
          'Confirm ${job.deviceName} (${job.reference}) has been factory '
          'reset and all user data erased. The customer can then view the '
          'certificate.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Issue certificate'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        job.bookingId,
        () => store.issueWipeCertificate(job.bookingId),
      );
    }
  }

  Future<void> _assign(CollectionJob job) async {
    setState(() => _busyId = job.bookingId);
    late final List<CollectorAccount> collectors;
    late final List<CollectionJob> jobs;
    try {
      collectors = await store.loadCollectors();
      jobs = await store.loadJobs();
      if (!mounted) return;
      setState(() {
        _collectors = Future.value(collectors);
      });
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
      return;
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
    final ready = collectors
        .where((collector) => collector.readyForAssignment)
        .toList();
    final conflicts = {
      for (final other in jobs)
        if (other.bookingId != job.bookingId &&
            other.collectorId != null &&
            other.pickupDate.year == job.pickupDate.year &&
            other.pickupDate.month == job.pickupDate.month &&
            other.pickupDate.day == job.pickupDate.day &&
            other.pickupTime == job.pickupTime &&
            other.isActive)
          other.collectorId!,
    };
    if (ready.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('No collector ready for assignment'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (collectors.isEmpty)
                    const Text(
                      'No active Collector record was found. Check the staff role setup in Supabase.',
                    )
                  else ...[
                    for (final collector in collectors) ...[
                      Text(
                        collector.name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(collector.missingAssignmentDetails.join(', ')),
                      const SizedBox(height: 12),
                    ],
                    const Text(
                      'Sign in as Collector, open Me > Edit shift details, add a vehicle and assigned area, then turn on Available for assignment.',
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    final free = ready
        .where((c) => !conflicts.contains(c.collectorId))
        .toList();
    String? selected =
        free.any((collector) => collector.collectorId == job.collectorId)
        ? job.collectorId
        : free.firstOrNull?.collectorId;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            job.collectorId == null ? 'Assign collector' : 'Reassign collector',
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${job.pickupDate.day}/${job.pickupDate.month}/${job.pickupDate.year} · ${job.pickupTime}',
                ),
                const SizedBox(height: 12),
                if (free.isEmpty)
                  const Text(
                    'All available collectors already have a pickup in this slot.',
                  ),
                if (free.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: selected,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Available collector',
                    ),
                    items: [
                      for (final collector in free)
                        DropdownMenuItem(
                          value: collector.collectorId,
                          child: Text(
                            '${collector.name} · ${collector.assignedArea}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => update(() => selected = value),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(dialogContext, selected),
              child: const Text('Assign'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await _run(job.bookingId, () => store.assignPickup(job.bookingId, chosen));
  }

  Future<void> _reject(CollectionJob job) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Decline this pickup?'),
        content: const Text('The customer will see the booking as declined.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep booking'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Decline'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        job.bookingId,
        () => store.decideBooking(job.bookingId, 'reject'),
      );
    }
  }

  Future<void> _finalize(CollectionJob job) async {
    final price = TextEditingController(
      text:
          job.finalPrice?.toStringAsFixed(2) ??
          job.estimatedPrice?.toStringAsFixed(2) ??
          '',
    );
    final note = TextEditingController();
    String? priceError;
    try {
      final result = await showDialog<(double, String)>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Final buyback price'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${job.deviceName} · Estimated RM ${job.estimatedPrice?.toStringAsFixed(0) ?? '—'}',
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Inspected price (RM)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: note,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Inspection note (optional)',
                    ),
                  ),
                  // Shown inline: a snackbar would sit behind the dialog.
                  if (priceError != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        priceError!,
                        style: const TextStyle(color: AppColors.red),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final value = double.tryParse(price.text.trim());
                  if (value == null || value < 0 || value > 99999999) {
                    update(() => priceError = 'Enter a valid RM amount.');
                    return;
                  }
                  Navigator.pop(dialogContext, (value, note.text));
                },
                child: const Text('Save final price'),
              ),
            ],
          ),
        ),
      );
      if (result != null && mounted) {
        await _run(
          job.bookingId,
          () => store.finalizePrice(job.bookingId, result.$1, result.$2),
        );
      }
    } finally {
      price.dispose();
      note.dispose();
    }
  }

  Future<void> _viewProof(String path) async {
    if (path.startsWith('demo://')) {
      _message('Demo collection record: no real pickup photo exists.');
      return;
    }
    try {
      final url = await store.signedProofUrl(path);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Pickup proof'),
          content: Image.network(
            url,
            width: 400,
            errorBuilder: (_, _, _) => const Text('Photo could not be loaded.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
    }
  }

  Future<void> _reviewException(CollectionJob job) async {
    final canResolve =
        job.bookingStatus == 'exception_review' &&
        (job.exceptionStatus == 'disputed' ||
            (job.exceptionReportedAt != null &&
                DateTime.now().difference(job.exceptionReportedAt!) >=
                    const Duration(hours: 24)));
    var finding = 'admin_not_customer_fault';
    var note = '';
    final attempts = exceptionStore.contactAttempts(job.pickupTaskId!);
    final decision = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Visit exception review'),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(pickupExceptionReason(job.exceptionReason ?? '')),
                  const SizedBox(height: 10),
                  if (job.exceptionCollectorNote?.isNotEmpty == true)
                    InfoRow(
                      label: 'Collector report',
                      value: job.exceptionCollectorNote!,
                    ),
                  if (job.exceptionCustomerNote?.isNotEmpty == true)
                    InfoRow(
                      label: 'Customer response',
                      value: job.exceptionCustomerNote!,
                    ),
                  if (job.exceptionDistanceMeters != null)
                    InfoRow(
                      label: 'GPS to pickup pin',
                      value:
                          '${job.exceptionDistanceMeters!.round()} m '
                          '(accuracy +/-${job.exceptionGpsAccuracyMeters?.round() ?? '?'} m)',
                    ),
                  FutureBuilder<List<PickupContactAttempt>>(
                    future: attempts,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Text(
                          pickupExceptionErrorMessage(snapshot.error!),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const LinearProgressIndicator();
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Logged contact attempts',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          for (final attempt in snapshot.data!)
                            Text(
                              '${attempt.method} · '
                              '${TimeOfDay.fromDateTime(attempt.attemptedAt).format(context)}',
                            ),
                          if (snapshot.data!.isEmpty)
                            const Text('None logged.'),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 9),
                  if (job.exceptionResolution != null)
                    InfoRow(
                      label: 'Finding',
                      value: pickupExceptionResolution(job.exceptionResolution),
                    ),
                  if (job.exceptionAdminNote?.isNotEmpty == true)
                    InfoRow(
                      label: 'Admin note',
                      value: job.exceptionAdminNote!,
                    ),
                  if (canResolve) ...[
                    const Divider(height: 24),
                    DropdownButtonFormField<String>(
                      initialValue: finding,
                      decoration: const InputDecoration(labelText: 'Finding'),
                      items: [
                        const DropdownMenuItem(
                          value: 'admin_not_customer_fault',
                          child: Text('No customer fault'),
                        ),
                        if (job.exceptionReason == 'no_show')
                          const DropdownMenuItem(
                            value: 'admin_no_show',
                            child: Text('No-show confirmed'),
                          ),
                        const DropdownMenuItem(
                          value: 'admin_mutual_cancellation',
                          child: Text('Mutual cancellation'),
                        ),
                      ],
                      onChanged: (value) => update(() => finding = value!),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      maxLength: 1000,
                      maxLines: 3,
                      onChanged: (value) => update(() => note = value.trim()),
                      decoration: const InputDecoration(
                        labelText: 'Decision rationale',
                      ),
                    ),
                  ] else if (job.bookingStatus == 'exception_review')
                    const Text(
                      'Await the customer response or the 24-hour review period.',
                      style: TextStyle(color: AppColors.muted),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
            if (canResolve)
              FilledButton(
                onPressed: note.length < 10
                    ? null
                    : () => Navigator.pop(dialogContext, (finding, note)),
                child: const Text('Close case'),
              ),
          ],
        ),
      ),
    );
    if (decision != null && mounted) {
      await _run(
        job.bookingId,
        () => exceptionStore.adminResolve(
          job.bookingId,
          decision.$1,
          decision.$2,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Collection Dispatch',
              subtitle:
                  'Appointments, collector assignments and pickup progress',
              owner: 'Live',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(AppIcons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      StreamBuilder<List<CollectionJob>>(
        stream: _jobs,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _StatePanel(
              collectionErrorMessage(snapshot.error!),
              onRetry: _refresh,
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final jobs = snapshot.data!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _CountChip(
                    'New requests',
                    jobs.where((j) => j.bookingStatus == 'pending').length,
                    AppColors.amber,
                  ),
                  _CountChip(
                    'To dispatch',
                    jobs.where((j) => j.bookingStatus == 'confirmed').length,
                    AppColors.blue,
                  ),
                  _CountChip(
                    'Active pickups',
                    jobs.where((j) => j.isActive).length,
                    AppColors.green,
                  ),
                  _CountChip(
                    'Visit exceptions',
                    jobs
                        .where((j) => j.bookingStatus == 'exception_review')
                        .length,
                    AppColors.amber,
                  ),
                  _CountChip(
                    'Completed',
                    jobs.where((j) => j.bookingStatus == 'completed').length,
                    AppColors.muted,
                  ),
                ],
              ),
              const SizedBox(height: 22),
              LayoutBuilder(
                builder: (context, constraints) {
                  final tabs = SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Queue')),
                      ButtonSegment(value: 1, label: Text('Active')),
                      ButtonSegment(value: 2, label: Text('History')),
                    ],
                    selected: {_filter},
                    onSelectionChanged: (value) => setState(() {
                      _filter = value.first;
                      _selectedId = null;
                    }),
                  );
                  final search = SizedBox(
                    width: constraints.maxWidth < 690 ? double.infinity : 310,
                    child: TextField(
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                      decoration: const InputDecoration(
                        hintText: 'Search customer or device',
                        prefixIcon: Icon(AppIcons.search),
                        isDense: true,
                      ),
                    ),
                  );
                  if (constraints.maxWidth < 690) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [tabs, const SizedBox(height: 12), search],
                    );
                  }
                  return Row(children: [tabs, const Spacer(), search]);
                },
              ),
              const SizedBox(height: 18),
              FutureBuilder<List<CollectorAccount>>(
                future: _collectors,
                builder: (context, collectorSnapshot) {
                  final visible = jobs
                      .where(
                        (job) => switch (_filter) {
                          0 =>
                            job.bookingStatus == 'pending' ||
                                job.bookingStatus == 'confirmed',
                          1 =>
                            job.isActive ||
                                job.bookingStatus == 'exception_review',
                          _ => const {
                            'completed',
                            'cancelled',
                            'rejected',
                          }.contains(job.bookingStatus),
                        },
                      )
                      .where(
                        (job) =>
                            _query.isEmpty ||
                            job.customerName.toLowerCase().contains(_query) ||
                            job.deviceName.toLowerCase().contains(_query) ||
                            job.pickupAddress.toLowerCase().contains(_query),
                      )
                      .toList();
                  if (visible.isEmpty) {
                    return _StatePanel(
                      _filter == 0
                          ? 'No bookings waiting for dispatch.'
                          : _filter == 1
                          ? 'No pickups in progress.'
                          : 'No past pickups yet.',
                      onRetry: _refresh,
                    );
                  }
                  Widget detail(CollectionJob job) => _AdminJobCard(
                    job: job,
                    busy: _busyId == job.bookingId,
                    onConfirm: () => _run(
                      job.bookingId,
                      () => store.decideBooking(job.bookingId, 'confirm'),
                    ),
                    onReject: () => _reject(job),
                    onAssign: () => _assign(job),
                    onFinalize: () => _finalize(job),
                    onViewProof: job.proofImageUrl == null
                        ? null
                        : () => _viewProof(job.proofImageUrl!),
                    onViewException: job.exceptionStatus == null
                        ? null
                        : () => _reviewException(job),
                    // Cash is recorded by the collector at the door.
                    onMarkPayoutPaid:
                        job.payout?.status == 'pending' &&
                            job.payout?.method != PayoutMethod.cash
                        ? () => _markPayoutPaid(job)
                        : null,
                    onIssueCertificate:
                        job.bookingStatus == 'completed' &&
                            job.wipeCertificateRequested &&
                            job.wipeCertifiedAt == null
                        ? () => _issueCertificate(job)
                        : null,
                  );
                  return Column(
                    children: [
                      if (collectorSnapshot.hasError) ...[
                        _StatePanel(
                          collectionErrorMessage(collectorSnapshot.error!),
                          onRetry: _refresh,
                        ),
                        const SizedBox(height: 12),
                      ],
                      LayoutBuilder(
                        builder: (context, constraints) {
                          if (constraints.maxWidth < 780) {
                            return Column(
                              children: [
                                for (final job in visible) ...[
                                  detail(job),
                                  const SizedBox(height: 12),
                                ],
                              ],
                            );
                          }
                          final selected = visible.firstWhere(
                            (job) => job.bookingId == _selectedId,
                            orElse: () => visible.first,
                          );
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 4,
                                child: SurfaceCard(
                                  padding: EdgeInsets.zero,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Padding(
                                        padding: EdgeInsets.all(18),
                                        child: Text(
                                          'Pickup assignment queue',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      const Divider(
                                        height: 1,
                                        color: AppColors.line,
                                      ),
                                      for (final job in visible)
                                        _QueueRow(
                                          job: job,
                                          selected:
                                              job.bookingId ==
                                              selected.bookingId,
                                          onTap: () => setState(
                                            () => _selectedId = job.bookingId,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(flex: 3, child: detail(selected)),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 18),
                      _CollectorRoster(collectors: collectorSnapshot.data),
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _CountChip extends StatelessWidget {
  const _CountChip(this.label, this.count, this.color);
  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 148),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border(left: BorderSide(color: color, width: 4)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count',
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900),
        ),
        Text(
          label,
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.job,
    required this.selected,
    required this.onTap,
  });
  final CollectionJob job;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected
        ? AppColors.greenSoft.withValues(alpha: 0.55)
        : Colors.white,
    child: InkWell(
      onTap: onTap,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.line)),
        ),
        padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
        child: Row(
          children: [
            Container(
              width: 37,
              height: 37,
              decoration: BoxDecoration(
                color: selected ? Colors.white : AppColors.bg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: const Icon(
                AppIcons.devices,
                color: AppColors.green,
                size: 19,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    job.customerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    job.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${job.pickupDate.day}/${job.pickupDate.month} ${job.pickupTime}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  collectionStatusLabel(job.bookingStatus),
                  style: const TextStyle(color: AppColors.green, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(width: 5),
            const Icon(AppIcons.chevronRight, size: 18, color: AppColors.muted),
          ],
        ),
      ),
    ),
  );
}

class _CollectorRoster extends StatelessWidget {
  const _CollectorRoster({required this.collectors});
  final List<CollectorAccount>? collectors;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Collector availability',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        if (collectors == null)
          const LinearProgressIndicator()
        else if (collectors!.isEmpty)
          const Text(
            'No collector accounts yet.',
            style: TextStyle(color: AppColors.muted),
          )
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final collector in collectors!)
                Container(
                  constraints: const BoxConstraints(minWidth: 185),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.bgTop,
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        collector.name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        collector.assignedArea ?? 'Area not set',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        collector.readyForAssignment
                            ? 'Available'
                            : 'Unavailable',
                        style: TextStyle(
                          color: collector.readyForAssignment
                              ? AppColors.green
                              : AppColors.amber,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    ),
  );
}

class _AdminJobCard extends StatelessWidget {
  const _AdminJobCard({
    required this.job,
    required this.busy,
    required this.onConfirm,
    required this.onReject,
    required this.onAssign,
    required this.onFinalize,
    this.onViewProof,
    this.onViewException,
    this.onMarkPayoutPaid,
    this.onIssueCertificate,
  });

  final CollectionJob job;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onReject;
  final VoidCallback? onAssign;
  final VoidCallback onFinalize;
  final VoidCallback? onViewProof;
  final VoidCallback? onViewException;
  final VoidCallback? onMarkPayoutPaid;
  final VoidCallback? onIssueCertificate;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                job.deviceName,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            StatusBadge(
              collectionStatusLabel(job.bookingStatus),
              color:
                  job.bookingStatus == 'pending' ||
                      job.bookingStatus == 'exception_review'
                  ? AppColors.amber
                  : job.bookingStatus == 'rejected'
                  ? AppColors.red
                  : AppColors.green,
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          job.reference,
          style: const TextStyle(color: AppColors.muted, fontSize: 11),
        ),
        const Divider(height: 24, color: AppColors.line),
        InfoRow(label: 'Customer', value: job.customerName),
        if (job.customerPhone?.isNotEmpty == true)
          InfoRow(label: 'Phone', value: job.customerPhone!),
        InfoRow(
          label: 'Pickup',
          value:
              '${job.pickupDate.day}/${job.pickupDate.month}/${job.pickupDate.year} · ${job.pickupTime}',
        ),
        InfoRow(label: 'Address', value: job.pickupAddress),
        if (job.estimatedPrice != null)
          InfoRow(
            label: 'Estimate',
            value: 'RM ${job.estimatedPrice!.toStringAsFixed(0)}',
          ),
        if (job.collectorName != null)
          InfoRow(label: 'Collector', value: job.collectorName!),
        if (job.startedAt != null)
          InfoRow(
            label: 'Started',
            value: job.startedAt!.toLocal().toString().substring(0, 16),
          ),
        if (job.completedAt != null)
          InfoRow(
            label: 'Completed',
            value: job.completedAt!.toLocal().toString().substring(0, 16),
          ),
        if (job.finalPrice != null)
          InfoRow(
            label: 'Final buyback',
            value: 'RM ${job.finalPrice!.toStringAsFixed(2)}',
          ),
        if (job.proposedPrice != null && job.finalPrice == null)
          InfoRow(
            label: 'On-site offer',
            value: 'RM ${job.proposedPrice!.toStringAsFixed(2)}',
          ),
        if (job.inspectionReport?.isNotEmpty == true)
          InfoRow(label: 'Inspection', value: job.inspectionReport!),
        if (job.declineReason?.isNotEmpty == true)
          InfoRow(label: 'Decline reason', value: job.declineReason!),
        if (job.exceptionReason != null)
          InfoRow(
            label: 'Visit exception',
            value: pickupExceptionReason(job.exceptionReason!),
          ),
        if (job.processRating != null && job.collectorRating != null)
          InfoRow(
            label: 'Customer ratings',
            value:
                'Visit ${job.processRating}/5 · Collector ${job.collectorRating}/5',
          ),
        if (job.handoverVerified)
          InfoRow(
            label: 'Handover',
            value:
                '${job.handoverMethod == 'demo' ? 'Demo check' : 'Code matched'}'
                '${job.deviceSerial == null ? '' : ' · ${job.deviceSerial}'}',
          ),
        if (job.payout case final payout?)
          InfoRow(
            label: 'Payout',
            value: [
              payout.method == PayoutMethod.cash
                  ? payout.method.label
                  : '${payout.method.label} · ${payout.accountName ?? ''}'
                        '${payout.bankName == null ? '' : ' · ${payout.bankName}'}'
                        ' · ${payout.accountRef ?? ''}',
              if (payout.amount != null) formatRm(payout.amount!),
              payout.paid
                  ? 'Paid ${payout.payoutRef ?? ''}'.trim()
                  : payoutStatusLabel(payout.status),
            ].join(' · '),
          ),
        if (job.wipeConsentedAt != null)
          InfoRow(
            label: 'Data wipe',
            value: job.wipeCertifiedAt != null
                ? 'Certificate issued ${formatDay(job.wipeCertifiedAt!)}'
                : job.wipeCertificateRequested
                ? 'Consent given · certificate requested'
                : 'Consent given',
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (job.bookingStatus == 'pending') ...[
              FilledButton.icon(
                onPressed: busy ? null : onConfirm,
                icon: const Icon(AppIcons.check),
                label: const Text('Confirm'),
              ),
              OutlinedButton(
                onPressed: busy ? null : onReject,
                child: const Text('Decline'),
              ),
            ],
            if (job.bookingStatus == 'confirmed' ||
                job.bookingStatus == 'assigned')
              FilledButton.icon(
                onPressed: busy ? null : onAssign,
                icon: const Icon(AppIcons.userPlus),
                label: Text(
                  job.collectorId == null ? 'Assign collector' : 'Reassign',
                ),
              ),
            if (job.bookingStatus == 'confirmed')
              OutlinedButton(
                onPressed: busy ? null : onReject,
                child: const Text('Decline'),
              ),
            if (onViewProof != null)
              OutlinedButton.icon(
                onPressed: onViewProof,
                icon: const Icon(AppIcons.image),
                label: const Text('View proof'),
              ),
            if (onViewException != null)
              OutlinedButton.icon(
                onPressed: onViewException,
                icon: const Icon(AppIcons.report),
                label: const Text('Review exception'),
              ),
            if (onMarkPayoutPaid != null)
              FilledButton.icon(
                onPressed: busy ? null : onMarkPayoutPaid,
                icon: const Icon(AppIcons.wallet),
                label: const Text('Mark payout paid'),
              ),
            if (onIssueCertificate != null)
              OutlinedButton.icon(
                onPressed: busy ? null : onIssueCertificate,
                icon: const Icon(AppIcons.shieldCheck),
                label: const Text('Issue wipe certificate'),
              ),
            if (job.bookingStatus == 'completed' &&
                job.inspectionStatus == null)
              FilledButton.icon(
                onPressed: busy ? null : onFinalize,
                icon: const Icon(AppIcons.priceCheck),
                label: Text(
                  job.finalPrice == null
                      ? 'Set final price'
                      : 'Edit final price',
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

class _StatePanel extends StatelessWidget {
  const _StatePanel(this.message, {required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      children: [
        Text(message, style: const TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(AppIcons.refresh),
          label: const Text('Refresh'),
        ),
      ],
    ),
  );
}

/// Owns its text controller, so it is disposed only after the dialog's
/// closing animation has finished.
class _PayoutReferenceDialog extends StatefulWidget {
  const _PayoutReferenceDialog({required this.job});

  final CollectionJob job;

  @override
  State<_PayoutReferenceDialog> createState() => _PayoutReferenceDialogState();
}

class _PayoutReferenceDialogState extends State<_PayoutReferenceDialog> {
  final _reference = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  void _save() {
    final text = _reference.text.trim();
    if (text.length < 4) {
      setState(() => _error = 'Enter the transfer reference.');
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final payout = job.payout!;
    return AlertDialog(
      title: const Text('Record payout'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Send ${formatRm(payout.amount ?? 0)} to '
              '${payout.accountName ?? job.customerName}.',
            ),
            const SizedBox(height: 8),
            InfoRow(label: 'Method', value: payout.method.label),
            if (payout.bankName != null)
              InfoRow(label: 'Bank', value: payout.bankName!),
            if (payout.accountRef != null)
              InfoRow(
                label: payout.method == PayoutMethod.duitnow
                    ? 'DuitNow ID'
                    : 'Account number',
                value: payout.accountRef!,
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _reference,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Transfer reference',
                helperText: 'As shown in your banking app',
              ),
            ),
            // Shown inline: a snackbar would sit behind the dialog.
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppColors.red)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Mark as paid')),
      ],
    );
  }
}
