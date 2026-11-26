import '../customer/smart_bin_navigation_page.dart';
import '../../models/collector_schedule.dart'
    show scheduleDate, kualaLumpurToday;
import '../shared/bin_clearance_page.dart';
import '../../widgets/inspection_review_button.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../widgets/logout_confirmation.dart';
import '../../widgets/staff_interactions.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../models/home_collection_data.dart';
import '../../models/pickup_tracking_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/auth_service.dart';
import '../../services/collector_position_source.dart';
import '../../services/home_collection_store.dart';
import '../../services/notification_store.dart';
import '../../services/onsite_collection_store.dart';
import '../../services/pickup_exception_store.dart';
import '../../services/pickup_tracking_store.dart';
import '../../services/road_routing_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/appraisal_evidence_button.dart';
import '../../widgets/eco_map.dart';
import '../../widgets/road_route_map.dart';
import '../shared/notification_center.dart';
import 'collector_navigation_page.dart';
import 'handover_verification_page.dart';
import 'onsite_inspection_page.dart';
import 'pickup_exception_report_page.dart';
import '../shared/collector_timetable_page.dart';
import '../../services/collector_schedule_store.dart';
import '../../services/bin_clearance_store.dart';

class HomeCollectionCollectorPage extends StatefulWidget {
  const HomeCollectionCollectorPage({
    super.key,
    required this.view,
    this.store,
    this.trackingStore,
    this.positionSource,
    this.onsiteStore,
    this.exceptionStore,
    this.routingService,
    this.notificationStore,
    this.scheduleStore,
    this.clearanceStore,
    this.onOpenTasks,
  });

  final int view;
  final HomeCollectionStore? store;
  final PickupTrackingStore? trackingStore;
  final CollectorPositionSource? positionSource;
  final OnsiteCollectionStore? onsiteStore;
  final PickupExceptionStore? exceptionStore;
  final RoadRoutingService? routingService;
  final NotificationStore? notificationStore;
  final CollectorScheduleStore? scheduleStore;
  final ClearanceStore? clearanceStore;
  final VoidCallback? onOpenTasks;

  @override
  State<HomeCollectionCollectorPage> createState() =>
      _HomeCollectionCollectorPageState();
}

class _HomeCollectionCollectorPageState
    extends State<HomeCollectionCollectorPage>
    with WidgetsBindingObserver {
  Timer? _clearanceTimer;
  List<BinClearance> _pendingClearances = const [];
  bool _clearanceAction = false;

  static int _binRank(BinClearance task) => switch (task.status) {
    'en_route' || 'arrived' => 0,
    'awaiting_reading' => 2,
    _ => 1,
  };
  static String _binTime(BinClearance task) =>
      "${task.row['work_date'] ?? '9999'} ${task.row['time_slot'] ?? ''}";

  static int _jobRank(CollectionJob job) =>
      job.taskStatus == 'assigned' ||
          (job.taskStatus == null && job.bookingStatus == 'assigned')
      ? 1
      : 0;

  bool _beforeBin(CollectionJob job, BinClearance task) {
    final rank = _jobRank(job).compareTo(_binRank(task));
    if (rank != 0) return rank < 0;
    return '${scheduleDate(job.pickupDate)} ${job.pickupTime}'.compareTo(
          _binTime(task),
        ) <=
        0;
  }

  Future<void> _showClearances({BinClearance? task, String? action}) async {
    if (_clearanceAction) return;
    setState(() => _clearanceAction = true);
    try {
      if (action != null) {
        final store =
            widget.clearanceStore ??
            SupabaseClearanceStore(Supabase.instance.client);
        await store.advance(task!, action);
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        StaffAppearance.route<void>(
          context,
          builder: (_) => BinClearancePage(
            admin: false,
            store: widget.clearanceStore,
            taskId: task?.id,
          ),
        ),
      );
    } catch (e) {
      if (mounted) _message(collectionErrorMessage(e));
    } finally {
      if (mounted) {
        await _refreshClearances();
        if (mounted) setState(() => _clearanceAction = false);
      }
    }
  }

  Widget _clearanceCard() {
    final task = _pendingClearances.firstOrNull;
    if (task == null) {
      return BinClearanceLink(
        admin: false,
        store: widget.clearanceStore,
        onReturn: _refreshClearances,
      );
    }
    final count = _pendingClearances.length;
    final date = DateTime.tryParse(task.row['work_date']?.toString() ?? '');
    final today = task.row['work_date'] == scheduleDate(kualaLumpurToday());
    final shift = [
      if (date != null) today ? 'Today' : formatDay(date),
      if (task.row['time_slot'] != null) task.row['time_slot'],
    ].join(' · ');
    final fill = task.row['fill_level'] as num?;
    final (label, action) = switch (task.status) {
      'assigned' when canStartClearance(task) => ('Start clearance', 'start'),
      'en_route' => ('Mark arrival', 'arrive'),
      'arrived' => ('Continue clearance', null),
      _ => ('View task', null),
    };
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: context.colors.greenSoft,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(
                    Icons.delete_outline_rounded,
                    size: 24,
                    color: context.colors.green,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: _clearanceAction ? null : () => _showClearances(),
                  child: const Text(
                    'Smart Bin clearances',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                ),
              ),
              DecoratedBox(
                key: const Key('pending-clearance-dot'),
                decoration: BoxDecoration(
                  color: context.colors.red,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 9),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                '$count unfinished',
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              StatusBadge(
                task.label,
                color: task.status == 'awaiting_reading'
                    ? AppColors.amber
                    : AppColors.blue,
              ),
            ],
          ),
          const Divider(height: 22),
          Text(
            task.location,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          Text(task.code, style: TextStyle(color: context.colors.muted)),
          if (shift.isNotEmpty || fill != null) ...[
            const SizedBox(height: 8),
            for (final (icon, text) in [
              if (shift.isNotEmpty) (Icons.calendar_today_outlined, shift),
              if (fill != null) (Icons.speed_outlined, '${fill.round()}% full'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: context.colors.muted),
                    const SizedBox(width: 7),
                    Expanded(child: Text(text)),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _clearanceAction
                ? null
                : () => _showClearances(task: task, action: action),
            icon: Icon(
              action == 'start'
                  ? Icons.play_arrow_rounded
                  : Icons.arrow_forward,
            ),
            label: Text(label),
          ),
          if (task.status == 'en_route' &&
              task.row['latitude'] is num &&
              task.row['longitude'] is num)
            OutlinedButton.icon(
              onPressed: _clearanceAction
                  ? null
                  : () => Navigator.push(
                      context,
                      StaffAppearance.route<void>(
                        context,
                        builder: (_) => SmartBinNavigationPage(bin: task.bin),
                      ),
                    ),
              icon: const Icon(Icons.map_outlined),
              label: const Text('Open map'),
            ),
          TextButton(
            onPressed: _clearanceAction ? null : () => _showClearances(),
            child: Text('View all $count'),
          ),
        ],
      ),
    );
  }

  int _clearanceRequest = 0;
  bool _loadingClearances = false;

  bool get _showsClearanceTasks => widget.view == 0 || widget.view == 1;

  Future<void> _refreshClearances() async {
    if (!mounted || !_showsClearanceTasks) return;
    final request = ++_clearanceRequest;
    _loadingClearances = true;
    try {
      final store =
          widget.clearanceStore ??
          SupabaseClearanceStore(Supabase.instance.client);
      final mine = await store.list(null);
      if (!mounted || request != _clearanceRequest) return;
      final pending = mine.where((t) => t.pendingForCollector).toList()
        ..sort((a, b) {
          final rank = _binRank(a).compareTo(_binRank(b));
          if (rank != 0) return rank;
          final time = _binTime(a).compareTo(_binTime(b));
          return time != 0 ? time : a.id.compareTo(b.id);
        });
      setState(() => _pendingClearances = pending);
    } catch (_) {
      // A failed read cannot establish that the collector finished their work.
    } finally {
      if (request == _clearanceRequest) _loadingClearances = false;
    }
  }

  void _scheduleClearanceRefresh() {
    _clearanceTimer?.cancel();
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_showsClearanceTasks ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    _clearanceTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_loadingClearances && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_refreshClearances());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _scheduleClearanceRefresh();
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_refreshClearances());
    }
  }

  HomeCollectionStore get store =>
      widget.store ??
      SupabaseHomeCollectionStore(
        Supabase.instance.client,
        CollectionRole.collector,
      );

  PickupTrackingStore get trackingStore =>
      widget.trackingStore ??
      SupabasePickupTrackingStore(Supabase.instance.client);

  OnsiteCollectionStore get onsiteStore =>
      widget.onsiteStore ??
      SupabaseOnsiteCollectionStore(Supabase.instance.client);

  PickupExceptionStore get exceptionStore =>
      widget.exceptionStore ??
      SupabasePickupExceptionStore(Supabase.instance.client);

  CollectorPositionSource get positionSource =>
      widget.positionSource ?? const DeviceCollectorPositionSource();

  Stream<List<CollectionJob>>? _jobs;
  Future<CollectorAccount?>? _profile;
  String? _busyId;
  String? _notificationBookingId;
  int _journeyGeneration = 0;
  bool _waitingForLocation = false;
  String? _journeyProgress;
  final _journeyProgressKey = GlobalKey();
  String? _sharingTaskId;
  String? _selectedRouteBookingId;
  PositionSample? _lastPosition;
  PositionSample? _routePreviewPosition;
  bool _locatingRoute = false;
  StreamSubscription<PositionSample>? _positionSubscription;
  // Every GPS sample waits here until the server has stored it, so a lost
  // connection delays points instead of dropping them.
  final _unsentSamples = <PositionSample>[];
  DateTime? _lastUploadAt;
  Future<void>? _upload;
  bool _locationErrorShown = false;
  // Handovers verified on this phone; the job list catches up on refresh.
  final _verifiedHere = <String, HandoverResult>{};

  /// Debug builds may start a journey before its date while the server's
  /// demo switch is on.
  static const _demoStartEnabled = kDebugMode;

  static const _uploadInterval = Duration(seconds: 8);
  static const _maxUnsentSamples = 5000;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleClearanceRefresh();
    _refresh();
  }

  @override
  void didUpdateWidget(HomeCollectionCollectorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clearanceStore != widget.clearanceStore) {
      _pendingClearances = const [];
      _clearanceRequest++;
    }
    if (oldWidget.view != widget.view ||
        oldWidget.clearanceStore != widget.clearanceStore) {
      _scheduleClearanceRefresh();
      unawaited(_refreshClearances());
    }
    if (oldWidget.view != widget.view) {
      _jobs = store.watchJobs();
      if (widget.view != 0) _notificationBookingId = null;
    }
  }

  void _refresh() {
    unawaited(_refreshClearances());
    setState(() {
      _jobs = store.watchJobs();
      _profile = store.loadMyCollectorProfile();
    });
  }

  Future<void> _pullToRefresh() async {
    if (_busyId != null) return;
    if (widget.view == 4) {
      setState(() => _profile = store.loadMyCollectorProfile());
      await waitForPageRead(_profile!);
      return;
    }
    await Future.wait([
      refreshPageStream(
        store.watchJobs(),
        (stream) => setState(() => _jobs = stream),
      ),
      _refreshClearances(),
    ]);
  }

  void _message(String text) => AppNotice.show(context, text);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clearanceTimer?.cancel();
    _journeyGeneration++;
    final taskId = _sharingTaskId;
    final subscription = _positionSubscription;
    unawaited(
      () async {
        await subscription?.cancel();
        if (taskId == null) return;
        try {
          await _flushSamples(taskId);
        } finally {
          await trackingStore.pause(taskId);
        }
      }().catchError((Object _) {}),
    );
    super.dispose();
  }

  Future<void> _startSharing(String taskId, {PositionSample? initial}) async {
    if (_sharingTaskId == taskId) return;
    if (_sharingTaskId != null) await _pauseSharing();
    final position = initial ?? await positionSource.current();
    await trackingStore.record(taskId, [position]);
    if (!mounted) return;
    setState(() {
      _sharingTaskId = taskId;
      _lastPosition = position;
      _lastUploadAt = DateTime.now();
      _locationErrorShown = false;
    });
    _positionSubscription = positionSource.updates().listen(
      (sample) => _queueSample(taskId, sample),
      onError: (Object error) {
        if (mounted) _message(_positionError(error));
        unawaited(_pauseSharing().catchError((Object _) {}));
      },
    );
  }

  void _queueSample(String taskId, PositionSample sample) {
    if (_sharingTaskId != taskId) return;
    _unsentSamples.add(sample);
    if (_unsentSamples.length > _maxUnsentSamples) _unsentSamples.removeAt(0);
    if (mounted) setState(() => _lastPosition = sample);
    final last = _lastUploadAt;
    if (_upload == null &&
        (last == null || DateTime.now().difference(last) >= _uploadInterval)) {
      _uploadInBackground(taskId);
    }
  }

  void _uploadInBackground(String taskId) {
    unawaited(
      _flushSamples(taskId).then(
        (_) {
          if (mounted && _locationErrorShown) {
            setState(() => _locationErrorShown = false);
          }
        },
        onError: (Object error) {
          if (mounted && !_locationErrorShown) {
            _locationErrorShown = true;
            _message(
              '${pickupTrackingErrorMessage(error)} '
              'Your route is kept on this phone and sent when you reconnect.',
            );
          }
        },
      ),
    );
  }

  /// Sends every queued sample, including ones that arrive while sending.
  Future<void> _flushSamples(String taskId) async {
    while (_unsentSamples.isNotEmpty || _upload != null) {
      final running = _upload;
      if (running != null) {
        await running;
        continue;
      }
      final upload = _sendBatch(taskId, List.of(_unsentSamples));
      _upload = upload;
      try {
        await upload;
      } finally {
        _upload = null;
      }
    }
  }

  Future<void> _sendBatch(String taskId, List<PositionSample> batch) async {
    await trackingStore.record(taskId, batch);
    final sent = Set<PositionSample>.identity()..addAll(batch);
    _unsentSamples.removeWhere(sent.contains);
    _lastUploadAt = DateTime.now();
  }

  Future<void> _stopLocalSharing() async {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    _unsentSamples.clear();
    if (mounted) {
      setState(() {
        _sharingTaskId = null;
        _lastPosition = null;
        _lastUploadAt = null;
      });
    } else {
      _sharingTaskId = null;
    }
    await subscription?.cancel();
  }

  Future<void> _pauseSharing() async {
    final taskId = _sharingTaskId;
    // Store what the phone already measured before hiding the live point.
    if (taskId != null) {
      try {
        await _flushSamples(taskId);
      } catch (_) {
        // Pausing still hides the live point; the error was already shown.
      }
    }
    // Local state clears at once; the stream cancel can finish afterwards.
    final stop = _stopLocalSharing();
    try {
      if (taskId != null) await trackingStore.pause(taskId);
    } finally {
      await stop;
    }
  }

  Future<void> _toggleSharing(CollectionJob job) async {
    final taskId = job.pickupTaskId;
    if (taskId == null) return;
    setState(() => _busyId = taskId);
    try {
      if (_sharingTaskId == taskId) {
        await _pauseSharing();
      } else {
        await _startSharing(taskId);
      }
    } catch (error) {
      if (mounted) _message(_positionError(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  String _positionError(Object error) => error is PositionSourceException
      ? error.message
      : pickupTrackingErrorMessage(error);

  Future<void> _previewRouteFromGps() async {
    if (_locatingRoute) return;
    setState(() => _locatingRoute = true);
    try {
      final position = await positionSource.current();
      if (mounted) setState(() => _routePreviewPosition = position);
    } catch (error) {
      if (mounted) _message(_positionError(error));
    } finally {
      if (mounted) setState(() => _locatingRoute = false);
    }
  }

  void _cancelLocationWait() {
    if (!_waitingForLocation) return;
    setState(() {
      _journeyGeneration++;
      _busyId = null;
      _waitingForLocation = false;
      _journeyProgress = null;
    });
  }

  Future<bool> _advance(
    CollectionJob job,
    String next, {
    bool demo = false,
  }) async {
    final taskId = job.pickupTaskId;
    if (taskId == null || _busyId != null) return false;
    final generation = ++_journeyGeneration;
    setState(() {
      _busyId = taskId;
      _waitingForLocation = true;
      _journeyProgress =
          'Getting your location… Allow location access when prompted.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final progressContext = _journeyProgressKey.currentContext;
      if (mounted && progressContext != null) {
        Scrollable.ensureVisible(
          progressContext,
          alignment: .2,
          duration: const Duration(milliseconds: 250),
        );
      }
    });
    bool requestSent = false;
    try {
      final position = await positionSource.current().timeout(
        const Duration(seconds: 30),
      );
      if (!mounted || generation != _journeyGeneration) return false;
      setState(() {
        _waitingForLocation = false;
        _journeyProgress = next == 'en_route'
            ? 'Starting journey…'
            : 'Confirming arrival…';
      });
      requestSent = true;
      if (next == 'arrived') {
        return await _markArrival(job, position);
      }
      await store
          .advancePickup(taskId, next, demo: demo)
          .timeout(const Duration(seconds: 20));
      if (!mounted || generation != _journeyGeneration) return false;
      try {
        await _startSharing(
          taskId,
          initial: position,
        ).timeout(const Duration(seconds: 15));
      } catch (error) {
        if (mounted) _message('Journey started, but ${_positionError(error)}');
      }
      if (mounted) _refresh();
      return true;
    } catch (error) {
      if (!mounted || generation != _journeyGeneration) return false;
      if (requestSent) {
        setState(() => _journeyProgress = 'Checking the saved journey status…');
        try {
          final jobs = await store.loadJobs().timeout(
            const Duration(seconds: 10),
          );
          final matches = jobs.where((j) => j.pickupTaskId == taskId);
          if (matches.isNotEmpty &&
              matches.first.taskStatus != job.taskStatus) {
            _refresh();
            _message(
              'The pickup status was saved. The task list has been refreshed; open it to continue.',
            );
            return false;
          }
        } catch (_) {
          // Never guess that a timed-out write failed or send it again here.
        }
        if (mounted) {
          _refresh();
          _message(
            'Could not confirm the latest pickup status. Refresh before trying again. ${collectionErrorMessage(error)}',
          );
        }
      } else {
        _message(
          error is TimeoutException
              ? 'Location timed out. Check device Location and app/browser permissions, then try again.'
              : _positionError(error),
        );
      }
      return false;
    } finally {
      if (mounted && generation == _journeyGeneration) {
        setState(() {
          _busyId = null;
          _waitingForLocation = false;
          _journeyProgress = null;
        });
      }
    }
  }

  /// The server checks the reading against the booked pin; [demo] skips
  /// that only while the server's demo switch is on.
  Future<bool> _markArrival(
    CollectionJob job,
    PositionSample? position, {
    bool demo = false,
  }) async {
    final taskId = job.pickupTaskId;
    if (taskId == null) return false;
    setState(() => _busyId = taskId);
    try {
      if (_sharingTaskId == taskId) {
        try {
          await _flushSamples(taskId);
        } catch (_) {
          // The arrival request below reports any connection problem.
        }
      }
      await store.markArrival(taskId, position: position, demo: demo);
      if (mounted) _refresh();
      return true;
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
      return false;
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _navigateTo(CollectionJob job, {bool demoStart = false}) async {
    if (_busyId != null) return;
    if (job.pickupPoint == null || job.pickupTaskId == null) {
      _message(
        'This pickup has no confirmed map point. Ask the customer to update it.',
      );
      return;
    }
    if (job.taskStatus == 'assigned' &&
        !await _advance(job, 'en_route', demo: demoStart)) {
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      StaffAppearance.route(
        context,
        builder: (_) => CollectorNavigationPage(
          job: job,
          positionSource: positionSource,
          routingService: widget.routingService,
          onMarkArrival: (position, {demo = false}) =>
              _markArrival(job, position, demo: demo),
          jobsStream: store.watchJobs(),
          onTaskClosed: _stopLocalSharing,
        ),
      ),
    );
  }

  bool _isVerified(CollectionJob job) =>
      job.handoverVerified || _verifiedHere.containsKey(job.pickupTaskId);

  /// Starts a journey before its date (debug builds, server demo switch).
  Future<void> _demoStart(CollectionJob job) async {
    if (job.pickupPoint != null) {
      await _navigateTo(job, demoStart: true);
    } else {
      await _advance(job, 'en_route', demo: true);
    }
  }

  void _handoverVerified(CollectionJob job, HandoverResult result) {
    setState(() => _verifiedHere[job.pickupTaskId!] = result);
    _message('Handover verified. Start the device check.');
    _refresh();
  }

  Future<void> _markCashPaid(CollectionJob job) async {
    final payout = job.payout;
    final taskId = job.pickupTaskId;
    if (payout == null || taskId == null) return;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Not yet'),
        ),
        title: const Text('Record cash payment?'),
        content: Text(
          'Confirm you handed ${formatRm(payout.amount ?? 0)} in cash to '
          '${job.customerName}. The customer is notified.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cash paid'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyId = taskId);
    try {
      await store.markCashPaid(taskId);
      if (!mounted) return;
      _message('Cash payment recorded.');
      _refresh();
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _inspect(CollectionJob job) async {
    if (!_isVerified(job)) {
      final verified = await Navigator.of(context).push<bool>(
        StaffAppearance.route(
          context,
          builder: (_) => HandoverVerificationPage(job: job, store: store),
        ),
      );
      if (verified != true || !mounted) return;
      _verifiedHere[job.pickupTaskId!] = const HandoverResult(
        verified: true,
        attemptsLeft: 5,
      );
    }
    final submitted = await Navigator.of(context).push<bool>(
      StaffAppearance.route(
        context,
        builder: (_) => OnsiteInspectionPage(
          job: job,
          store: onsiteStore,
          chooseProof: _chooseProof,
        ),
      ),
    );
    if (submitted == true && mounted) {
      var message =
          'Inspection saved. Refresh the task to check its next step.';
      try {
        if (_sharingTaskId == job.pickupTaskId) await _stopLocalSharing();
        final review = await onsiteStore
            .loadStaffReview(job.bookingId)
            .timeout(const Duration(seconds: 10));
        if (review != null) {
          message = review.offerStatus == 'pending_admin'
              ? 'Inspection saved. The price adjustment needs administrator approval.'
              : 'Inspection sent. Waiting for the customer decision.';
        }
      } catch (_) {
        // Submission already succeeded. A failed follow-up read must not imply
        // that the report/photo needs to be submitted a second time.
      }
      if (!mounted) return;
      _message(message);
      _refresh();
    }
  }

  Future<void> _reportException(CollectionJob job) async {
    final submitted = await Navigator.of(context).push<bool>(
      StaffAppearance.route(
        context,
        builder: (_) => PickupExceptionReportPage(
          job: job,
          store: exceptionStore,
          positionSource: positionSource,
        ),
      ),
    );
    if (submitted == true && mounted) {
      if (_sharingTaskId == job.pickupTaskId) await _stopLocalSharing();
      _message('Visit exception sent for customer review.');
      _refresh();
    }
  }

  Future<Uint8List?> _chooseProof() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EcoSheetHeader(
                'Pickup proof photo',
                subtitle: 'Photograph the device during inspection.',
              ),
              ListTile(
                leading: const Icon(AppIcons.camera),
                title: const Text('Take photo'),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(AppIcons.images),
                title: const Text('Choose photo'),
                onTap: () => Navigator.pop(context, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return null;
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      if (bytes.lengthInBytes > 12 * 1024 * 1024) {
        throw const CollectionException('Choose a photo smaller than 12 MB.');
      }
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw const CollectionException('This photo could not be opened.');
      }
      final resized = decoded.width > 1280
          ? img.copyResize(decoded, width: 1280)
          : decoded;
      final jpeg = Uint8List.fromList(img.encodeJpg(resized, quality: 78));
      if (jpeg.lengthInBytes > 4194304) {
        throw const CollectionException('Choose a smaller photo.');
      }
      return jpeg;
    } on PlatformException {
      if (mounted) {
        _message('Photo access is unavailable. Check device permissions.');
      }
      return null;
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
      return null;
    }
  }

  Future<void> _editProfile(CollectorAccount profile) async {
    final vehicle = TextEditingController(text: profile.vehicleNo);
    final area = TextEditingController(text: profile.assignedArea);
    var available = profile.availabilityStatus == 'available';
    String? formError;
    try {
      final result = await showEcoDialog<(String, String, bool)>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => EcoDialog(
            form: true,
            cancelAction: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            title: const Text('Work details'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: vehicle,
                    maxLength: 50,
                    decoration: const InputDecoration(
                      labelText: 'Vehicle number',
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: area,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Assigned area',
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile.adaptive(
                    title: const Text('Available for assignment'),
                    contentPadding: EdgeInsets.zero,
                    value: available,
                    onChanged: (value) => update(() => available = value),
                  ),
                  // Shown inline: a snackbar would sit behind the dialog.
                  if (formError != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formError!,
                        style: TextStyle(color: context.colors.red),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () {
                  if (vehicle.text.trim().length < 2 ||
                      area.text.trim().length < 2) {
                    update(
                      () => formError = 'Enter a vehicle and assigned area.',
                    );
                    return;
                  }
                  Navigator.pop(dialogContext, (
                    vehicle.text.trim(),
                    area.text.trim(),
                    available,
                  ));
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
      if (result == null || !mounted) return;
      await store.updateCollectorProfile(
        vehicleNo: result.$1,
        assignedArea: result.$2,
        available: result.$3,
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
    } finally {
      vehicle.dispose();
      area.dispose();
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
      await showEcoDialog<void>(
        context: context,
        builder: (context) => EcoDialog(
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          title: const Text('Pickup proof'),
          content: Image.network(
            url,
            width: 400,
            errorBuilder: (_, _, _) => const Text('Photo could not be loaded.'),
          ),
          actions: [],
        ),
      );
    } catch (error) {
      if (mounted) _message(collectionErrorMessage(error));
    }
  }

  Future<void> _logout() => confirmEcoLogout(
    context,
    onConfirmed: () async {
      try {
        // Stopping location sharing must not block signing out when offline.
        await _pauseSharing().catchError((Object _) {});
        if (!mounted) return;
        await AuthScope.of(context).signOut();
        if (!mounted) return;
        Navigator.of(
          context,
        ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
      } catch (error) {
        if (mounted) _message(collectionErrorMessage(error));
      }
    },
  );

  @override
  Widget build(BuildContext context) => AppPage(
    onRefresh: _pullToRefresh,
    maxWidth: 640,
    children: [
      ScreenTitle(
        title: switch (widget.view) {
          0 => 'My tasks',
          1 => 'Route',
          2 => 'Pickup verification',
          3 => 'Pickup history',
          _ => 'Collector profile',
        },
        subtitle: switch (widget.view) {
          0 => 'Home pickups and Smart Bin clearances',
          1 => 'Pickup stops and appointment details',
          2 => 'On-site device and handover check',
          3 => 'Completed collections and proof',
          _ => 'Shift, vehicle and availability',
        },
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            NotificationBell(
              store: widget.notificationStore,
              role: LoginRole.collector,
              onSelectTask: (id) {
                widget.onOpenTasks?.call();
                setState(() {
                  _notificationBookingId = id;
                  _jobs = store.watchJobs();
                });
              },
            ),
            const ThemeToggleButton(),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _refresh,
              icon: Icon(AppIcons.refresh, color: context.colors.green),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      Padding(
        padding: EdgeInsets.only(bottom: _journeyProgress == null ? 0 : 16),
        child: _journeyProgress == null
            ? const SizedBox.shrink()
            : SurfaceCard(
                key: _journeyProgressKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_journeyProgress!)),
                      ],
                    ),
                    if (_waitingForLocation)
                      TextButton(
                        onPressed: _cancelLocationWait,
                        child: const Text('Cancel location wait'),
                      ),
                  ],
                ),
              ),
      ),
      if (widget.view == 1) ...[_clearanceCard(), const SizedBox(height: 12)],
      switch (widget.view) {
        1 => _routeView(),
        2 => _verifyView(),
        4 => _profileView(),
        _ => _jobsView(),
      },
      if (widget.view == 3)
        BinClearanceLink(
          admin: false,
          history: true,
          store: widget.clearanceStore,
        ),
    ],
  );

  Widget _jobsView() => StreamBuilder<List<CollectionJob>>(
    stream: _jobs,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.view == 0) _clearanceCard(),
            _CollectorStatePanel(
              collectionErrorMessage(snapshot.error!),
              onRetry: _refresh,
            ),
          ],
        );
      }
      if (!snapshot.hasData) {
        return Column(
          children: [
            if (widget.view == 0) _clearanceCard(),
            const Center(child: CircularProgressIndicator()),
          ],
        );
      }
      if (_notificationBookingId != null &&
          snapshot.connectionState == ConnectionState.waiting) {
        return const Center(child: CircularProgressIndicator());
      }
      final jobs = snapshot.data!
          .where(
            (job) => _notificationBookingId != null
                ? job.bookingId == _notificationBookingId
                : widget.view == 0
                ? job.isActive || job.bookingStatus == 'exception_review'
                : const {'completed', 'cancelled'}.contains(job.bookingStatus),
          )
          .toList();
      // The feed is newest date first; open work reads best soonest first.
      if (widget.view == 0) {
        jobs.sort((a, b) {
          final rank = _jobRank(a).compareTo(_jobRank(b));
          return rank != 0 ? rank : CollectionJob.bySchedule(a, b);
        });
      }
      final showBins = widget.view == 0 && _notificationBookingId == null;
      final bin = _pendingClearances.firstOrNull;
      final binIndex = bin == null
          ? jobs.length
          : jobs.takeWhile((job) => _beforeBin(job, bin)).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_notificationBookingId != null) ...[
            TextButton.icon(
              onPressed: () => setState(() => _notificationBookingId = null),
              icon: const Icon(Icons.arrow_back),
              label: const Text('All assigned tasks'),
            ),
          ] else if (widget.view == 0) ...[
            if (binIndex == 0) ...[
              _clearanceCard(),
              const SizedBox(height: 12),
            ],
            if (jobs.isNotEmpty || bin == null)
              _ShiftBanner(activeCount: jobs.length),
            const SizedBox(height: 20),
            Text(
              bin != null && jobs.isEmpty ? 'Home pickups' : 'Assigned tasks',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
          ] else ...[
            _HistorySummary(jobs: jobs),
            const SizedBox(height: 18),
          ],
          if (jobs.isEmpty)
            _CollectorStatePanel(
              _notificationBookingId != null
                  ? 'This task is no longer available to you.'
                  : widget.view == 0
                  ? 'No pickups assigned yet.'
                  : 'No completed pickups yet.',
              onRetry: _refresh,
            ),
          for (final (i, job) in jobs.indexed) ...[
            _CollectorJobCard(
              key: ValueKey(job.bookingId),
              job: job,
              onsiteStore: widget.onsiteStore,
              onRefresh: _refresh,
              busy: _busyId != null,
              startsOn:
                  job.taskStatus == 'assigned' &&
                      job.startsLaterThan(DateTime.now())
                  ? formatDay(job.pickupDate, withYear: false)
                  : null,
              onDemoStart: _demoStartEnabled ? () => _demoStart(job) : null,
              onMarkCashPaid:
                  job.payout?.method == PayoutMethod.cash &&
                      job.payout?.status == 'pending'
                  ? () => _markCashPaid(job)
                  : null,
              onAdvance:
                  job.inspectionStatus != null ||
                      const {
                        'awaiting_customer',
                        'exception_review',
                      }.contains(job.taskStatus)
                  ? null
                  : job.taskStatus == 'arrived'
                  ? () => _inspect(job)
                  : () => _advance(
                      job,
                      job.taskStatus == 'assigned' ? 'en_route' : 'arrived',
                    ),
              onViewProof: job.proofImageUrl == null
                  ? null
                  : () => _viewProof(job.proofImageUrl!),
              sharing: _sharingTaskId == job.pickupTaskId,
              onReportException:
                  job.taskStatus == 'arrived' && job.inspectionStatus == null
                  ? () => _reportException(job)
                  : null,
              onNavigate:
                  job.pickupPoint != null &&
                      const {'assigned', 'en_route'}.contains(job.taskStatus)
                  ? () => _navigateTo(job)
                  : null,
              onToggleSharing:
                  job.taskStatus == 'en_route' || job.taskStatus == 'arrived'
                  ? () => _toggleSharing(job)
                  : null,
            ),
            const SizedBox(height: 12),
            if (showBins && i + 1 == binIndex) ...[
              _clearanceCard(),
              const SizedBox(height: 12),
            ],
          ],
        ],
      );
    },
  );

  Widget _routeView() => StreamBuilder<List<CollectionJob>>(
    stream: _jobs,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _CollectorStatePanel(
          collectionErrorMessage(snapshot.error!),
          onRetry: _refresh,
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final jobs = snapshot.data!.where((job) => job.isActive).toList()
        ..sort((a, b) {
          final dateOrder = a.pickupDate.compareTo(b.pickupDate);
          return dateOrder != 0
              ? dateOrder
              : a.pickupTime.compareTo(b.pickupTime);
        });
      final mappedJobs = jobs.where((job) => job.pickupPoint != null).toList();
      final mapJob = mappedJobs.isEmpty
          ? null
          : mappedJobs.firstWhere(
              (job) => _selectedRouteBookingId == null
                  ? job.pickupTaskId == _sharingTaskId
                  : job.bookingId == _selectedRouteBookingId,
              orElse: () => mappedJobs.first,
            );
      final pickupPoint = mapJob?.pickupPoint;
      final sharingThisTask = mapJob?.pickupTaskId == _sharingTaskId;
      final collectorPosition = sharingThisTask
          ? _lastPosition
          : _routePreviewPosition;
      final collectorPoint = collectorPosition?.point;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ShiftBanner(activeCount: jobs.length),
          const SizedBox(height: 20),
          const Text(
            'Scheduled stops',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 5),
          Text(
            'Stops are ordered by appointment time.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (pickupPoint != null) ...[
            OutlinedButton.icon(
              onPressed: _locatingRoute ? null : _previewRouteFromGps,
              icon: _locatingRoute
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.currentLocation),
              label: Text(
                _locatingRoute
                    ? 'Locating...'
                    : collectorPoint == null
                    ? 'Measure route from my GPS'
                    : 'Refresh my GPS point',
              ),
            ),
            if (!sharingThisTask && collectorPosition != null)
              Padding(
                padding: EdgeInsets.only(top: 5),
                child: Text(
                  'One-time GPS preview. Start the journey to share live location.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              '${mapJob!.customerName} · ${mapJob.pickupTime}',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: context.colors.ink,
              ),
            ),
            if (const {'assigned', 'en_route'}.contains(mapJob.taskStatus)) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final early =
                      mapJob.taskStatus == 'assigned' &&
                      mapJob.startsLaterThan(DateTime.now());
                  return SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: early || _busyId != null
                          ? null
                          : () => _navigateTo(mapJob),
                      icon: const Icon(AppIcons.navigation),
                      label: Text(
                        early
                            ? 'Starts on ${formatDay(mapJob.pickupDate, withYear: false)}'
                            : mapJob.taskStatus == 'assigned'
                            ? 'Start journey & navigate'
                            : 'Navigate in EcoCycle',
                      ),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 8),
            if (collectorPoint != null &&
                (collectorPosition?.accuracyMeters ?? 1000) <=
                    maxApproximateRouteAccuracyMeters)
              RoadRouteMap(
                key: ValueKey('route-${mapJob.bookingId}'),
                origin: collectorPoint,
                destination: pickupPoint,
                routingService: widget.routingService,
                originAccuracyMeters: collectorPosition?.accuracyMeters,
                height: 240,
                pins: [
                  MapPinData(
                    title: 'Pickup address',
                    subtitle: mapJob.pickupAddress,
                    point: pickupPoint,
                    icon: AppIcons.home,
                    color: AppColors.blue,
                  ),
                  MapPinData(
                    title: sharingThisTask
                        ? 'Your live position'
                        : 'Your GPS position',
                    subtitle: sharingThisTask
                        ? 'Sharing with the customer'
                        : 'Route preview only',
                    point: collectorPoint,
                    icon: AppIcons.truck,
                    color: AppColors.green,
                  ),
                ],
              )
            else
              EcoMap(
                center: collectorPoint == null
                    ? pickupPoint
                    : LatLng(
                        (pickupPoint.latitude + collectorPoint.latitude) / 2,
                        (pickupPoint.longitude + collectorPoint.longitude) / 2,
                      ),
                pins: [
                  MapPinData(
                    title: 'Pickup address',
                    subtitle: mapJob.pickupAddress,
                    point: pickupPoint,
                    icon: AppIcons.home,
                    color: AppColors.blue,
                  ),
                  if (collectorPoint != null)
                    MapPinData(
                      title: 'Your GPS position',
                      subtitle: 'Accuracy is improving',
                      point: collectorPoint,
                      icon: AppIcons.truck,
                      color: AppColors.green,
                    ),
                ],
                height: 240,
                zoom: 14,
                fitPins: true,
              ),
            if (collectorPoint != null &&
                (collectorPosition?.accuracyMeters ?? 1000) >
                    maxApproximateRouteAccuracyMeters)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'GPS accuracy is about +/-${collectorPosition!.accuracyMeters.round()} m. '
                  'An approximate road route appears when accuracy improves.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ),
            const SizedBox(height: 14),
          ],
          if (jobs.isEmpty)
            _CollectorStatePanel(
              'No route stops assigned yet.',
              onRetry: _refresh,
            )
          else
            SurfaceCard(
              child: Column(
                children: [
                  for (var i = 0; i < jobs.length; i++) ...[
                    if (i > 0) Divider(height: 22, color: context.colors.line),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 15,
                          backgroundColor: i == 0
                              ? AppColors.green
                              : context.colors.greenSoft,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: i == 0
                                  ? Colors.white
                                  : context.colors.green,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                jobs[i].customerName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                jobs[i].deviceName,
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    AppIcons.mapPin,
                                    size: 16,
                                    color: context.colors.green,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      jobs[i].pickupAddress,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          jobs[i].pickupTime,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: context.colors.green,
                          ),
                        ),
                        if (jobs[i].pickupPoint != null)
                          IconButton(
                            tooltip: 'Show stop on map',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(
                              () => _selectedRouteBookingId = jobs[i].bookingId,
                            ),
                            icon: Icon(
                              AppIcons.map,
                              color: context.colors.green,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _verifyView() => StreamBuilder<List<CollectionJob>>(
    stream: _jobs,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _CollectorStatePanel(
          collectionErrorMessage(snapshot.error!),
          onRetry: _refresh,
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final active = snapshot.data!.where((job) => job.isActive).toList()
        ..sort(CollectionJob.bySchedule);
      final arrived = active
          .where((job) => job.taskStatus == 'arrived')
          .toList();
      final job = arrived.isNotEmpty
          ? arrived.first
          : (active.isNotEmpty ? active.first : null);
      if (job == null) {
        return _CollectorStatePanel(
          'No pickup ready for verification.',
          onRetry: _refresh,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.shieldCheck, color: context.colors.green),
                        const SizedBox(width: 9),
                        const Flexible(
                          child: Text(
                            'Current handover',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    StatusBadge(
                      collectionStatusLabel(
                        job.taskStatus ?? job.bookingStatus,
                      ),
                      color: AppColors.blue,
                    ),
                  ],
                ),
                Divider(height: 24, color: context.colors.line),
                Text(
                  job.deviceName,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 9),
                InfoRow(label: 'Customer', value: job.customerName),
                InfoRow(label: 'Pickup time', value: job.pickupTime),
                if (job.estimatedPrice != null)
                  InfoRow(
                    label: 'Estimated value',
                    value: 'RM ${job.estimatedPrice!.toStringAsFixed(0)}',
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (job.taskStatus == 'arrived' && !_isVerified(job)) ...[
            HandoverVerificationPanel(
              key: ValueKey('verify-${job.pickupTaskId}'),
              job: job,
              store: store,
              onVerified: (result) => _handoverVerified(job, result),
            ),
            const SizedBox(height: 14),
          ] else if (job.taskStatus == 'en_route') ...[
            SurfaceCard(
              child: Text(
                'Mark arrival first. Then ask the customer for the 6-digit '
                'handover code shown in their app.',
                style: TextStyle(color: context.colors.muted),
              ),
            ),
            const SizedBox(height: 14),
          ],
          HandoverChecklist(
            job: job,
            verified: _isVerified(job),
            deviceSerial: _verifiedHere[job.pickupTaskId]?.deviceSerial,
          ),
          const SizedBox(height: 14),
          if (job.taskStatus == 'arrived' && job.inspectionStatus == null)
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('start-device-check'),
                onPressed: _busyId == job.pickupTaskId || !_isVerified(job)
                    ? null
                    : () => _inspect(job),
                icon: const Icon(AppIcons.checklist),
                label: const Text('Start device check'),
              ),
            ),
          if (job.taskStatus == 'arrived' && job.inspectionStatus == null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busyId == job.pickupTaskId
                    ? null
                    : () => _reportException(job),
                icon: const Icon(AppIcons.report),
                label: const Text('Unable to inspect'),
              ),
            ),
          ],
          if (job.inspectionStatus == 'pending_admin' ||
              job.inspectionStatus == 'revision_required')
            InspectionReviewButton(
              bookingId: job.bookingId,
              store: onsiteStore,
              canRevisePrice: true,
              onClosed: _refresh,
              label: job.inspectionStatus == 'pending_admin'
                  ? 'Price awaiting administrator approval'
                  : 'Revise inspected price',
            ),
          if (job.taskStatus == 'awaiting_customer')
            SurfaceCard(
              child: Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    job.inspectionStatus == 'accepted'
                        ? 'Cash handover'
                        : 'Awaiting customer decision',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  if (job.inspectionStatus == 'accepted')
                    if (job.payout?.status == 'pending')
                      FilledButton.icon(
                        onPressed: _busyId == job.pickupTaskId
                            ? null
                            : () => _markCashPaid(job),
                        icon: const Icon(AppIcons.wallet),
                        label: const Text('Mark cash paid'),
                      )
                    else
                      const Text(
                        'Waiting for the customer to confirm receipt of the cash.',
                      ),
                  if (job.proposedPrice != null)
                    InfoRow(
                      label: 'Offer',
                      value: 'RM ${job.proposedPrice!.toStringAsFixed(2)}',
                    ),
                  if (job.inspectionReport != null) Text(job.inspectionReport!),
                  if (job.inspectionStatus != null)
                    InspectionReviewButton(
                      canRevisePrice: true,
                      label: job.inspectionStatus == 'revision_required'
                          ? 'Revise inspected price'
                          : null,
                      bookingId: job.bookingId,
                      store: onsiteStore,
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _profileView() => FutureBuilder<CollectorAccount?>(
    future: _profile,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _CollectorStatePanel(
          collectionErrorMessage(snapshot.error!),
          onRetry: _refresh,
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final profile = snapshot.data;
      if (profile == null) {
        return _CollectorStatePanel(
          'Collector record missing. Ask an admin to check your role.',
          onRetry: _refresh,
        );
      }
      return Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: AppGradients.brand,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              boxShadow: AppShadows.card,
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: Colors.white.withValues(alpha: 0.18),
                  child: Text(
                    profile.name.isEmpty ? 'C' : profile.name[0].toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        profile.assignedArea ?? 'Area not set',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(AppIcons.truck, color: Colors.white),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Work details',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 12),
                InfoRow(
                  label: 'Vehicle',
                  value: profile.vehicleNo ?? 'Not set',
                ),
                InfoRow(
                  label: 'Area',
                  value: profile.assignedArea ?? 'Not set',
                ),
                InfoRow(
                  label: 'Availability',
                  value: profile.availabilityStatus,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => _editProfile(profile),
                  icon: const Icon(AppIcons.edit),
                  label: const Text('Edit work details'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              StaffAppearance.route<void>(
                context,
                builder: (routeContext) => Scaffold(
                  appBar: AppBar(title: const Text('My schedule')),
                  body: CollectorTimetablePage(
                    admin: false,
                    store: widget.scheduleStore,
                    onOpenTasks: widget.onOpenTasks == null
                        ? null
                        : () {
                            Navigator.of(routeContext).pop();
                            widget.onOpenTasks!();
                          },
                  ),
                ),
              ),
            ),
            icon: const Icon(Icons.calendar_month),
            label: const Text('My schedule'),
          ),
          const SizedBox(height: 12),
          const AppearanceSettings(),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _logout,
            icon: const Icon(AppIcons.logOut),
            label: const Text('Log out'),
          ),
        ],
      );
    },
  );
}

class _CollectorJobCard extends StatelessWidget {
  const _CollectorJobCard({
    super.key,
    required this.job,
    required this.busy,
    required this.onAdvance,
    required this.sharing,
    this.onToggleSharing,
    this.onViewProof,
    this.onReportException,
    this.onNavigate,
    this.startsOn,
    this.onDemoStart,
    this.onMarkCashPaid,
    this.onsiteStore,
    this.onRefresh,
  });
  final CollectionJob job;
  final OnsiteCollectionStore? onsiteStore;
  final VoidCallback? onRefresh;
  final bool busy;
  final VoidCallback? onAdvance;
  final bool sharing;
  final VoidCallback? onToggleSharing;
  final VoidCallback? onViewProof;
  final VoidCallback? onReportException;
  final VoidCallback? onNavigate;

  /// Set while the pickup date is still ahead; the journey cannot start.
  final String? startsOn;
  final VoidCallback? onDemoStart;
  final VoidCallback? onMarkCashPaid;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
          child: StaffTaskHeading(
            kind: 'Home pickup',
            icon: AppIcons.truck,
            title: job.deviceName,
            reference: job.reference,
            status: collectionStatusLabel(job.taskStatus ?? job.bookingStatus),
            statusColor: job.bookingStatus == 'completed'
                ? AppColors.green
                : AppColors.blue,
          ),
        ),
        Divider(height: 1, color: context.colors.line),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (job.isActive) ...[
                _TaskProgress(status: job.taskStatus ?? 'assigned'),
                const SizedBox(height: 14),
              ],
              InfoRow(
                label: 'Scheduled pickup',
                value: '${formatDay(job.pickupDate)} · ${job.pickupTime}',
              ),
              InfoRow(label: 'Address', value: job.pickupAddress),
              InfoRow(label: 'Customer', value: job.customerName),
              if (job.estimatedPrice != null) ...[
                const SizedBox(height: 8),
                Text(
                  'RM ${job.estimatedPrice!.toStringAsFixed(0)} estimated',
                  style: TextStyle(
                    color: context.colors.green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              if (job.customerPhone?.isNotEmpty == true) ...[
                const SizedBox(height: 9),
                InfoRow(label: 'Phone', value: job.customerPhone!),
              ],
              if (job.finalPrice != null)
                InfoRow(
                  label: 'Final price',
                  value: 'RM ${job.finalPrice!.toStringAsFixed(2)}',
                ),
              if (job.inspectionStatus != null)
                InspectionReviewButton(
                  canRevisePrice: true,
                  store: onsiteStore,
                  onClosed: onRefresh,
                  label: job.inspectionStatus == 'revision_required'
                      ? 'Revise inspected price'
                      : job.inspectionStatus == 'pending_admin'
                      ? 'Price awaiting administrator approval'
                      : null,
                  bookingId: job.bookingId,
                ),
              if (job.proposedPrice != null && job.finalPrice == null)
                InfoRow(
                  label: 'On-site offer',
                  value: 'RM ${job.proposedPrice!.toStringAsFixed(2)}',
                ),
              if (job.declineReason?.isNotEmpty == true)
                InfoRow(label: 'Decline reason', value: job.declineReason!),
              if (job.processRating != null && job.collectorRating != null)
                InfoRow(
                  label: 'Customer ratings',
                  value:
                      'Visit ${job.processRating}/5 · Collector ${job.collectorRating}/5',
                ),
              if (job.handoverVerified)
                InfoRow(
                  label: 'Handover',
                  value: 'Verified · ${job.deviceSerial ?? ''}'.trim(),
                ),
              if (job.payout case final payout?)
                InfoRow(label: 'Payout', value: payoutSummary(payout)),
              const SizedBox(height: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  if (startsOn != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: null,
                        icon: const Icon(AppIcons.lockTimer),
                        label: Text('Starts on $startsOn'),
                      ),
                    ),
                    Text(
                      'You can start the journey on the pickup date.',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                    if (onDemoStart != null)
                      TextButton(
                        onPressed: busy ? null : onDemoStart,
                        child: const Text('Demo: start today'),
                      ),
                  ] else if (onNavigate != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: busy ? null : onNavigate,
                        icon: const Icon(AppIcons.navigation),
                        label: Text(
                          job.taskStatus == 'assigned'
                              ? 'Start journey & navigate'
                              : 'Navigate to pickup',
                        ),
                      ),
                    ),
                  ] else if (job.isActive && onAdvance != null)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: busy ? null : onAdvance,
                        icon: Icon(
                          job.taskStatus == 'arrived'
                              ? AppIcons.checklist
                              : job.taskStatus == 'en_route'
                              ? AppIcons.mapPin
                              : AppIcons.navigation,
                        ),
                        label: Text(switch (job.taskStatus) {
                          'assigned' => 'Start journey',
                          'en_route' => 'Mark arrival',
                          _ => 'Inspect and send offer',
                        }),
                      ),
                    ),
                  if (job.taskStatus == 'awaiting_customer')
                    Text(
                      job.inspectionStatus == 'accepted'
                          ? (job.payout?.paid == true
                                ? 'Cash recorded. Waiting for the customer to confirm receipt.'
                                : 'Price accepted. Hand the cash to the customer and record payment below.')
                          : 'Inspection sent. Do not take the device until the customer accepts.',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  if (job.taskStatus == 'exception_review')
                    Text(
                      'Visit exception reported. Awaiting customer response or admin review.',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  if (onReportException != null)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : onReportException,
                        icon: const Icon(AppIcons.report),
                        label: const Text('Unable to inspect'),
                      ),
                    ),
                  if (onToggleSharing != null)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : onToggleSharing,
                        icon: Icon(
                          sharing ? AppIcons.pause : AppIcons.broadcast,
                        ),
                        label: Text(
                          sharing
                              ? 'Pause live location'
                              : 'Share live location',
                        ),
                      ),
                    ),
                  if (onMarkCashPaid != null)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: busy ? null : onMarkCashPaid,
                        icon: const Icon(AppIcons.wallet),
                        label: Text(
                          'Mark cash paid · ${formatRm(job.payout?.amount ?? 0)}',
                        ),
                      ),
                    ),
                  if (onViewProof != null)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: onViewProof,
                        icon: const Icon(AppIcons.image),
                        label: const Text('View proof'),
                      ),
                    ),
                ],
              ),
              AppraisalEvidenceButton(itemId: job.itemId),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ShiftBanner extends StatelessWidget {
  const _ShiftBanner({required this.activeCount});
  final int activeCount;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 17),
    decoration: BoxDecoration(
      gradient: AppGradients.brand,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      boxShadow: AppShadows.card,
    ),
    child: Row(
      children: [
        const Icon(AppIcons.truck, color: Colors.white, size: 29),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Collection shift',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '$activeCount active ${activeCount == 1 ? 'pickup' : 'pickups'}',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
        const Icon(AppIcons.route, color: Colors.white70),
      ],
    ),
  );
}

class _HistorySummary extends StatelessWidget {
  const _HistorySummary({required this.jobs});
  final List<CollectionJob> jobs;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Row(
      children: [
        Icon(AppIcons.taskDone, color: context.colors.green, size: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${jobs.length}',
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                'Past visits',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        Icon(AppIcons.history, color: context.colors.muted),
      ],
    ),
  );
}

class _TaskProgress extends StatelessWidget {
  const _TaskProgress({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final stage = switch (status) {
      'en_route' => 2,
      'arrived' => 3,
      _ => 1,
    };
    return Semantics(
      label: 'Pickup progress',
      value: 'Step $stage of 3',
      child: Row(
        children: [
          for (var i = 1; i <= 3; i++) ...[
            Expanded(
              child: AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.fast),
                height: 5,
                decoration: BoxDecoration(
                  color: i <= stage
                      ? context.colors.green
                      : context.colors.lineSoft,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            if (i < 3) const SizedBox(width: 5),
          ],
        ],
      ),
    );
  }
}

class _CollectorStatePanel extends StatelessWidget {
  const _CollectorStatePanel(this.message, {required this.onRetry});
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
