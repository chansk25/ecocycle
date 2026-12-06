import '../../widgets/collector_work_photo.dart';
import '../../widgets/inspection_gallery.dart';
import '../../services/onsite_collection_store.dart';
import '../shared/bin_clearance_page.dart';
import '../../widgets/inspection_review_button.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/home_collection_data.dart';
import '../../models/collector_schedule.dart';
import '../../models/pickup_exception_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/home_collection_store.dart';
import '../../services/collection_jobs_controller.dart';
import '../../services/pickup_exception_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/appraisal_evidence_button.dart';
import '../shared/buyback_payment_page.dart';
import '../../services/buyback_payment_store.dart';
import 'admin_widgets.dart';

class HomeCollectionAdminPage extends StatefulWidget {
  const HomeCollectionAdminPage({
    super.key,
    this.store,
    this.exceptionStore,
    this.payoutStore,
    this.assignmentId,
    this.bookingId,
    this.openVisitReport = false,
    this.certificatesOnly = false,
  });

  final HomeCollectionStore? store;
  final String? assignmentId;
  final String? bookingId;
  final bool openVisitReport;
  final bool certificatesOnly;
  final PickupExceptionStore? exceptionStore;
  final BuybackPaymentStore? payoutStore;

  @override
  State<HomeCollectionAdminPage> createState() =>
      _HomeCollectionAdminPageState();
}

class _HomeCollectionAdminPageState extends State<HomeCollectionAdminPage> {
  late final HomeCollectionStore store =
      widget.store ??
      SupabaseHomeCollectionStore(
        Supabase.instance.client,
        CollectionRole.admin,
      );
  PickupExceptionStore get exceptionStore =>
      widget.exceptionStore ??
      SupabasePickupExceptionStore(Supabase.instance.client);

  late final CollectionJobsController _feed;
  Future<List<CollectorAccount>>? _collectors;
  final _busy = <String, String>{};
  final _success = <String, String>{};

  /// Where each booking stood when its last action was confirmed.
  final _successStage = <String, String>{};
  final _errors = <String, String>{};
  final _needsRefresh = <String>{};
  String? _selectedId;
  String _query = '';
  late int _filter = widget.certificatesOnly ? 2 : 0;
  late bool _certificatesOnly = widget.certificatesOnly;
  late bool _openVisitReport = widget.openVisitReport;
  late String? _assignmentToOpen = widget.assignmentId;

  @override
  void initState() {
    super.initState();
    _feed = CollectionJobsController(store)..addListener(_updated);
    if (widget.bookingId == null) _collectors = store.loadCollectors();
  }

  void _updated() {
    if (!mounted) return;
    setState(() {});
    if (_openVisitReport && _feed.jobs != null) {
      _openVisitReport = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final job = _feed.jobs
            ?.where((j) => j.bookingId == widget.bookingId)
            .firstOrNull;
        if (job != null &&
            job.exceptionStatus != null &&
            job.pickupTaskId != null) {
          _reviewException(job);
        }
      });
    }
    final id = _assignmentToOpen;
    if (id == null || _feed.jobs == null) return;
    _assignmentToOpen = null;
    _selectedId = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final job = _feed.jobs?.where((j) => j.bookingId == id).firstOrNull;
      if (job?.bookingStatus == 'confirmed' && job?.collectorId == null) {
        _assign(job!);
      } else {
        _message('This booking is no longer waiting for assignment.');
      }
    });
  }

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_feed.loading) return;
    setState(() {
      if (widget.bookingId == null) _collectors = store.loadCollectors();
    });
    await _feed.refresh();
    if (mounted && _feed.error == null) setState(_needsRefresh.clear);
  }

  Future<void> _run(
    String bookingId,
    Future<void> Function() action, {
    String progress = 'Saving…',
    String success = 'Changes saved.',
  }) async {
    if (_busy.containsKey(bookingId) || _needsRefresh.contains(bookingId)) {
      return;
    }
    setState(() {
      _busy[bookingId] = progress;
      _success.remove(bookingId);
      _successStage.remove(bookingId);
      _errors.remove(bookingId);
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _success[bookingId] = success;
        _needsRefresh.add(bookingId);
      });
      _message('${bookingRef(bookingId)} · $success');
      await _feed.refreshAfterChange();
      if (!mounted) return;
      if (_feed.error == null) {
        setState(() {
          _needsRefresh.remove(bookingId);
          final job = _feed.jobs
              ?.where((j) => j.bookingId == bookingId)
              .firstOrNull;
          if (job != null) _successStage[bookingId] = _stage(job);
        });
      } else {
        setState(
          () =>
              _errors[bookingId] = 'Saved. Refresh to load the current status.',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errors[bookingId] = collectionErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(bookingId));
    }
  }

  void _message(String text) => AppNotice.show(context, text);

  static String _stage(CollectionJob job) =>
      '${job.bookingStatus}/${job.taskStatus}/${job.inspectionStatus}/'
      '${job.payout?.status}/${job.wipeStartedAt}/${job.wipeCertifiedAt}';

  /// The line under a booking confirms the last action taken here. It goes
  /// once the booking has moved on, so it never describes an earlier step.
  String? _freshSuccess(CollectionJob job) {
    final seen = _successStage[job.bookingId];
    return seen != null && seen != _stage(job) ? null : _success[job.bookingId];
  }

  Future<void> _markPayoutPaid(CollectionJob job) async {
    await Navigator.push(
      context,
      StaffAppearance.route<void>(
        context,
        builder: (_) => BuybackPaymentPage(
          bookingId: job.bookingId,
          admin: true,
          store: widget.payoutStore,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _startDataWipe(CollectionJob job) async {
    if (!job.canStartDataWipe || _busy.containsKey(job.bookingId)) return;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Not yet'),
        ),
        title: const Text('Start data wipe at facility?'),
        content: Text(
          'Confirm ${job.deviceName} (${job.reference}) is at the '
          'facility and you are starting the actual data wipe now. '
          'The customer will see that wiping is in progress.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm start'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        job.bookingId,
        () => store.startDataWipe(job.bookingId),
        progress: 'Recording wipe start…',
        success: 'Data wipe started at facility.',
      );
    }
  }

  Future<void> _issueCertificate(CollectionJob job) async {
    if (!job.canIssueWipeCertificate || _busy.containsKey(job.bookingId)) {
      return;
    }
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Not yet'),
        ),
        title: const Text('Confirm actual wipe completion'),
        content: Text(
          'Confirm you have completed and verified the actual data wipe of '
          '${job.deviceName} (${job.reference}) at the facility. All user '
          'data must already be erased. This records completion and issues '
          'the customer certificate; this button does not erase the device.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Wipe completed — issue certificate'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        job.bookingId,
        () => store.issueWipeCertificate(job.bookingId),
        progress: 'Issuing certificate…',
        success: 'Wipe completed and certificate issued.',
      );
    }
  }

  Future<void> _assign(CollectionJob job) async {
    if (_busy.containsKey(job.bookingId)) return;
    setState(() {
      _busy[job.bookingId] = 'Checking timetable…';
      _success.remove(job.bookingId);
      _errors.remove(job.bookingId);
    });
    late final List<CollectorAssignmentOption> options;
    try {
      options = await store.loadAssignmentOptions(job.bookingId);
      if (!mounted) return;
    } catch (error) {
      if (mounted) {
        setState(() => _errors[job.bookingId] = collectionErrorMessage(error));
      }
      return;
    } finally {
      if (mounted) setState(() => _busy.remove(job.bookingId));
    }
    final free = options.where((o) => o.eligible).toList();
    String? selected =
        free.any((o) => o.collector.collectorId == job.collectorId)
        ? job.collectorId
        : free.firstOrNull?.collector.collectorId;
    final chosen = await showEcoDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => EcoDialog(
          form: true,
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          title: Text(
            job.collectorId == null ? 'Assign collector' : 'Reassign collector',
          ),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${job.pickupDate.day}/${job.pickupDate.month}/${job.pickupDate.year} · ${job.pickupTime}',
                  ),
                  const SizedBox(height: 12),
                  if (free.isEmpty)
                    Text(
                      'No collector can take this slot. Check Collectors → Timetable.',
                      style: TextStyle(color: context.colors.amber),
                    ),
                  if (options.isEmpty)
                    const Text(
                      'Create an active Collector account and complete Work details first.',
                    ),
                  for (final option in options)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          CollectorWorkAvatar(
                            name: option.collector.name,
                            path: option.collector.approvedPhoto,
                            size: 36,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${option.collector.name} · ${option.recommended ? "Recommended" : option.reason ?? "Scheduled and available"}',
                                  style: TextStyle(
                                    fontWeight: option.recommended
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                  ),
                                ),
                                if (option.eligible)
                                  Text(
                                    '${option.areaName ?? option.collector.assignedArea} · ${option.dayTasks} ${option.dayTasks == 1 ? "task" : "tasks"} on this date'
                                    '${option.previousStopKm == null ? "" : " · ${option.previousStopKm!.toStringAsFixed(1)} km from previous stop"}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: context.colors.muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            option.recommended
                                ? Icons.star_outline
                                : option.eligible
                                ? Icons.check_circle_outline
                                : Icons.block,
                            size: 19,
                            color: option.eligible
                                ? context.colors.green
                                : context.colors.muted,
                          ),
                        ],
                      ),
                    ),
                  if (free.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ecoSelectField<String>(
                      context,
                      initialValue: selected,
                      decoration: InputDecoration(
                        labelText: 'Available collector',
                        prefixIcon: selected == null
                            ? null
                            : Icon(
                                Icons.check_circle_outline,
                                color: context.colors.green,
                              ),
                      ),
                      items: [
                        for (final option in free)
                          DropdownMenuItem(
                            value: option.collector.collectorId,
                            child: Text(
                              '${option.recommended ? "Recommended · " : ""}${option.collector.name} · ${option.areaName ?? option.collector.assignedArea}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => update(() => selected = value),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Collectors must have a free shift in this area. Same-day assignments also require Available status. The suggestion favours fewer pickup and bin tasks that day, then the shortest straight-line distance from the previous pickup. Ties are sorted by name. You can choose any eligible collector.',
                    style: TextStyle(fontSize: 12, color: context.colors.muted),
                  ),
                ],
              ),
            ),
          ),
          actions: [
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
    await _run(
      job.bookingId,
      () => store.assignPickup(job.bookingId, chosen),
      progress: 'Assigning…',
      success: 'Collector assigned.',
    );
  }

  Future<void> _reject(CollectionJob job) async {
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Keep booking'),
        ),
        title: const Text('Decline this pickup?'),
        content: const Text('The customer will see the booking as declined.'),
        actions: [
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
        progress: 'Declining…',
        success: 'Booking declined.',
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
      final result = await showEcoDialog<(double, String)>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => EcoDialog(
            form: true,
            cancelAction: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            title: const Text('Final buyback price'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${job.deviceName} · Estimated ${job.estimatedPrice == null ? 'RM —' : formatRmWhole(job.estimatedPrice!)}',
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
                  const SizedBox(height: 16),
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
                        style: TextStyle(color: context.colors.red),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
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
          progress: 'Saving price…',
          success: 'Final price saved.',
        );
      }
    } finally {
      price.dispose();
      note.dispose();
    }
  }

  Future<void> _viewProof(CollectionJob job) async {
    final path = job.proofImageUrl!;
    if (path.startsWith('demo://')) {
      _message('Demo collection record: no real pickup photo exists.');
      return;
    }
    var paths = [path];
    var evidence = <Map<String, dynamic>>[];
    var screenLabel = false;
    final source = store;
    if (job.inspectionStatus != null && source is SupabaseHomeCollectionStore) {
      try {
        final review = await SupabaseOnsiteCollectionStore(
          Supabase.instance.client,
        ).loadStaffReview(job.bookingId);
        if (review != null && review.proofImageUrl.isNotEmpty) {
          evidence = review.evidencePhotos;
          paths = [
            review.proofImageUrl,
            for (final item in evidence)
              if (item['path'] case final String extra) extra,
          ];
          screenLabel = true;
        }
      } catch (_) {
        if (!mounted) return;
        _message(
          'Could not load the inspection gallery. Try View proof again.',
        );
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InspectionGallery(
          paths: paths,
          evidence: evidence,
          resolve: store.signedProofUrl,
          fullscreen: true,
          screenLabel: screenLabel,
        ),
      ),
    );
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
    final decision = await showEcoDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => EcoDialog(
          form: true,
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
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
                    ecoSelectField<String>(
                      context,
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
                    const SizedBox(height: 16),
                    TextField(
                      maxLength: 1000,
                      maxLines: 3,
                      onChanged: (value) => update(() => note = value.trim()),
                      decoration: const InputDecoration(
                        labelText: 'Decision rationale',
                      ),
                    ),
                  ] else if (job.bookingStatus == 'exception_review')
                    Text(
                      'Await the customer response or the 24-hour review period.',
                      style: TextStyle(color: context.colors.muted),
                    ),
                ],
              ),
            ),
          ),
          actions: [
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
        progress: 'Closing case…',
        success: 'Exception case closed.',
      );
    }
  }

  Widget _detail(CollectionJob job) => _AdminJobCard(
    job: job,
    busy:
        _busy.containsKey(job.bookingId) ||
        _needsRefresh.contains(job.bookingId),
    progress: _busy[job.bookingId],
    success: _freshSuccess(job),
    error: _errors[job.bookingId],
    onConfirm: () => _run(
      job.bookingId,
      () => store.decideBooking(job.bookingId, 'confirm'),
      progress: 'Confirming…',
      success: 'Booking confirmed.',
    ),
    onReject: () => _reject(job),
    onAssign: () => _assign(job),
    onFinalize: () => _finalize(job),
    onViewProof: job.proofImageUrl == null ? null : () => _viewProof(job),
    onViewException: job.exceptionStatus == null || job.pickupTaskId == null
        ? null
        : () => _reviewException(job),
    // Cash is recorded by the collector at the door.
    onMarkPayoutPaid:
        job.payout?.status == 'pending' &&
            job.payout?.method != PayoutMethod.cash
        ? () => _markPayoutPaid(job)
        : null,
    onStartDataWipe: job.canStartDataWipe ? () => _startDataWipe(job) : null,
    onIssueCertificate: job.canIssueWipeCertificate
        ? () => _issueCertificate(job)
        : null,
  );

  Widget _focusedBooking(String id) {
    if (_feed.error != null) {
      return _StatePanel(
        collectionErrorMessage(_feed.error!),
        onRetry: _refresh,
      );
    }
    if (_feed.jobs == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final job = _feed.jobs!.where((job) => job.bookingId == id).firstOrNull;
    if (job == null) {
      return _StatePanel(
        'This booking is no longer available.',
        onRetry: _refresh,
      );
    }
    return _detail(job);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.bookingId case final id?) {
      return AppPage(maxWidth: 760, children: [_focusedBooking(id)]);
    }
    return _dispatchPage();
  }

  Widget _dispatchPage() => AppPage(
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
              owner: 'Dispatch',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _feed.loading ? null : _refresh,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      const BinClearanceLink(admin: true),
      const SizedBox(height: 12),
      if (_feed.loading) const LinearProgressIndicator(),
      if (_feed.error != null)
        _StatePanel(collectionErrorMessage(_feed.error!), onRetry: _refresh),
      Builder(
        builder: (context) {
          final jobs = _feed.jobs;
          if (jobs == null) return const SizedBox.shrink();
          bool inTab(CollectionJob job, int tab) => switch (tab) {
            0 =>
              job.bookingStatus == 'pending' ||
                  job.bookingStatus == 'confirmed',
            1 => job.isActive || job.bookingStatus == 'exception_review',
            _ => const {
              'completed',
              'cancelled',
              'rejected',
            }.contains(job.bookingStatus),
          };
          // What each tab lists with the current search text.
          final found = jobs
              .where(
                (job) =>
                    _query.isEmpty ||
                    job.customerName.toLowerCase().contains(_query) ||
                    job.deviceName.toLowerCase().contains(_query) ||
                    job.pickupAddress.toLowerCase().contains(_query),
              )
              .toList();
          int inTabCount(int tab) => found.where((j) => inTab(j, tab)).length;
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
                    context.colors.muted,
                  ),
                ],
              ),
              const SizedBox(height: 22),
              LayoutBuilder(
                builder: (context, constraints) {
                  final tabs = SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      for (final (tab, name) in const [
                        (0, 'Queue'),
                        (1, 'Active'),
                        (2, 'History'),
                      ])
                        ButtonSegment(
                          value: tab,
                          label: FilterCountLabel(
                            name,
                            inTabCount(tab),
                            selected: _filter == tab,
                          ),
                        ),
                    ],
                    selected: {_filter},
                    onSelectionChanged: (value) => setState(() {
                      _filter = value.first;
                      _certificatesOnly = false;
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
                  // Tabs left, search right; with large text the search
                  // moves to its own line instead of running out.
                  return SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 16,
                      runSpacing: 12,
                      children: [tabs, search],
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
              if (_filter == 2)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilterChip(
                    label: FilterCountLabel(
                      'Awaiting wipe confirmation',
                      found
                          .where(
                            (j) => inTab(j, 2) && j.canIssueWipeCertificate,
                          )
                          .length,
                      selected: _certificatesOnly,
                    ),
                    selected: _certificatesOnly,
                    onSelected: (value) =>
                        setState(() => _certificatesOnly = value),
                  ),
                ),
              if (_filter == 2) const SizedBox(height: 12),
              FutureBuilder<List<CollectorAccount>>(
                future: _collectors,
                builder: (context, collectorSnapshot) {
                  final visible = found
                      .where(
                        (job) =>
                            !_certificatesOnly || job.canIssueWipeCertificate,
                      )
                      .where((job) => inTab(job, _filter))
                      .toList();
                  if (visible.isEmpty) {
                    return _StatePanel(
                      _filter == 0
                          ? 'No bookings waiting for dispatch.'
                          : _filter == 1
                          ? 'No pickups in progress.'
                          : _certificatesOnly
                          ? 'No certificates awaiting wipe confirmation.'
                          : 'No past pickups yet.',
                      onRetry: _refresh,
                    );
                  }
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
                                  _detail(job),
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
                                      Padding(
                                        padding: const EdgeInsets.all(18),
                                        child: Text(
                                          switch (_filter) {
                                            0 => 'Pickup assignment queue',
                                            1 => 'Active pickups',
                                            _ => 'Pickup history',
                                          },
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                      Divider(
                                        height: 1,
                                        color: context.colors.line,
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
                              Expanded(flex: 3, child: _detail(selected)),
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
  Widget build(BuildContext context) {
    final tone = context.colors.tone(color);
    // The same tile as the dashboard's figures, kept compact: this row is a
    // summary above the queue, not the page's subject.
    return Container(
      constraints: const BoxConstraints(minWidth: 156),
      padding: const EdgeInsets.fromLTRB(14, 11, 16, 12),
      decoration: BoxDecoration(
        color: context.colors.panel,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: context.colors.lineSoft),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              // Large text on a narrow screen wraps instead of running out.
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            '$count',
            style: AppType.heading(
              size: 25,
              weight: FontWeight.w800,
              color: context.colors.ink,
              height: 1.05,
            ),
          ),
        ],
      ),
    );
  }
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
  Widget build(BuildContext context) => StaffActionSurface(
    fill: selected
        ? context.colors.greenSoft.withValues(alpha: 0.55)
        : context.colors.panel,
    onTap: onTap,
    child: Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.line)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      child: Row(
        children: [
          Container(
            width: 37,
            height: 37,
            decoration: BoxDecoration(
              color: selected ? context.colors.panel : context.colors.bg,
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Icon(
              AppIcons.devices,
              color: context.colors.green,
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
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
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
                style: TextStyle(
                  // Same colours as the badge in the detail panel: waiting is
                  // amber, and a booking that ended without a collection is
                  // not green.
                  color: switch (job.bookingStatus) {
                    'pending' || 'exception_review' => context.colors.amber,
                    'cancelled' => context.colors.muted,
                    'rejected' => context.colors.red,
                    _ => context.colors.green,
                  },
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(width: 5),
          Icon(AppIcons.chevronRight, size: 18, color: context.colors.muted),
        ],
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
          Text(
            'No collector accounts yet.',
            style: TextStyle(color: context.colors.muted),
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
                    color: context.colors.bgTop,
                    border: Border.all(color: context.colors.line),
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
                        style: TextStyle(
                          color: context.colors.muted,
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
                              ? context.colors.green
                              : context.colors.amber,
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
    this.onStartDataWipe,
    this.onIssueCertificate,
    this.progress,
    this.success,
    this.error,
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
  final VoidCallback? onStartDataWipe;
  final VoidCallback? onIssueCertificate;
  final String? progress;
  final String? success;
  final String? error;

  Widget _icon(IconData icon, String label) => progress == label
      ? const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Icon(icon);

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              job.deviceName,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
            StatusBadge(
              collectionStatusLabel(job.bookingStatus),
              color:
                  job.bookingStatus == 'pending' ||
                      job.bookingStatus == 'exception_review'
                  ? AppColors.amber
                  : job.bookingStatus == 'rejected'
                  ? AppColors.red
                  : job.bookingStatus == 'cancelled'
                  ? context.colors.muted
                  : AppColors.green,
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          job.reference,
          style: TextStyle(color: context.colors.muted, fontSize: 11),
        ),
        Divider(height: 24, color: context.colors.line),
        InfoRow(label: 'Customer', value: job.customerName),
        if (job.customerPhone?.isNotEmpty == true)
          InfoRow(label: 'Phone', value: job.customerPhone!),
        InfoRow(
          label: 'Pickup',
          value: '${formatDay(job.pickupDate)} · ${job.pickupTime}',
        ),
        InfoRow(label: 'Address', value: job.pickupAddress),
        if (job.estimatedPrice != null)
          InfoRow(label: 'Estimate', value: formatRmWhole(job.estimatedPrice!)),
        if (job.collectorName != null)
          InfoRow(label: 'Collector', value: job.collectorName!),
        AppraisalEvidenceButton(itemId: job.itemId),
        if (job.startedAt != null)
          InfoRow(label: 'Started', value: formatDayTime(job.startedAt!)),
        if (job.completedAt != null)
          InfoRow(label: 'Completed', value: formatDayTime(job.completedAt!)),
        if (job.finalPrice != null)
          InfoRow(label: 'Final buyback', value: formatRm(job.finalPrice!)),
        if (job.proposedPrice != null && job.finalPrice == null)
          InfoRow(label: 'On-site offer', value: formatRm(job.proposedPrice!)),
        if (job.inspectionStatus != null)
          InspectionReviewButton(
            bookingId: job.bookingId,
            canApprovePrice: true,
            label: job.inspectionStatus == 'pending_admin'
                ? 'Review price adjustment'
                : null,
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
        if (job.ratingComment case final comment?)
          InfoRow(label: 'Customer comment', value: comment),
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
        if (job.wipeConsent case final wipe?)
          InfoRow(
            label: 'Data wipe',
            value: wipe.statusLabel(bookingStatus: job.bookingStatus),
          ),
        if (job.wipeStartedAt != null || job.wipeCertifiedAt != null)
          InfoRow(
            label: 'Wipe started',
            value: recordedWipeTime(job.wipeStartedAt),
          ),
        if (job.wipeCompletedAt != null || job.wipeCertifiedAt != null)
          InfoRow(
            label: 'Wipe completed',
            value: recordedWipeTime(job.wipeCompletedAt),
          ),
        if (job.wipeCertifiedAt case final issued?)
          InfoRow(label: 'Certificate issued', value: formatDayTime(issued)),
        if (job.wipeNote case final note? when note.isNotEmpty)
          InfoRow(label: 'Wipe note', value: note),
        if (progress case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(text)),
              ],
            ),
          ),
        if (success case final text?)
          Text(
            text,
            key: ValueKey('job-success-${job.bookingId}'),
            style: TextStyle(color: context.colors.green),
          ),
        if (error case final text?)
          Text(
            text,
            key: ValueKey('job-error-${job.bookingId}'),
            style: TextStyle(color: context.colors.red),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (job.bookingStatus == 'pending') ...[
              FilledButton.icon(
                key: ValueKey('confirm-${job.bookingId}'),
                onPressed: busy ? null : onConfirm,
                icon: _icon(AppIcons.check, 'Confirming…'),
                label: Text(
                  progress == 'Confirming…' ? 'Confirming…' : 'Confirm',
                ),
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
                icon: _icon(AppIcons.userPlus, 'Assigning…'),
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
                onPressed: busy ? null : onViewException,
                icon: const Icon(AppIcons.report),
                label: const Text('Review exception'),
              ),
            if (onMarkPayoutPaid != null)
              FilledButton.icon(
                onPressed: busy ? null : onMarkPayoutPaid,
                icon: const Icon(AppIcons.wallet),
                label: const Text('Mark payout paid'),
              ),
            if (onStartDataWipe != null)
              OutlinedButton.icon(
                onPressed: busy ? null : onStartDataWipe,
                icon: _icon(AppIcons.shieldCheck, 'Recording wipe start…'),
                label: const Text('Start data wipe'),
              ),
            if (onIssueCertificate != null)
              OutlinedButton.icon(
                onPressed: busy ? null : onIssueCertificate,
                icon: _icon(AppIcons.shieldCheck, 'Issuing certificate…'),
                label: const Text('Complete wipe & issue certificate'),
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
        Text(message, style: TextStyle(color: context.colors.muted)),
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
