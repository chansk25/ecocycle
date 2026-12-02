import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dashboard_weekly_card.dart';
import 'dashboard_bin_alerts_card.dart';
import '../../services/dashboard_bin_alerts.dart';
import '../../services/dashboard_weekly_activity.dart';
import '../../models/app_models.dart';
import '../../models/home_collection_data.dart';
import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart';
import '../../services/collection_jobs_controller.dart';
import '../../services/home_collection_store.dart';
import '../../services/marketplace_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/staff_interactions.dart';

enum DashboardQueue { transfers, shipping, reviews, certificates }

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({
    super.key,
    required this.store,
    required this.onOpenCollection,
    this.marketplaceStore,
    this.onOpenQueue,
    this.onAssign,
    this.loadWeek = DashboardWeek.load,
    this.loadBinAlerts = DashboardBinAlert.load,
  });
  final Future<DashboardWeek> Function() loadWeek;
  final Future<List<DashboardBinAlert>> Function() loadBinAlerts;
  final HomeCollectionStore store;
  final VoidCallback onOpenCollection;
  final MarketplaceStore? marketplaceStore;
  final ValueChanged<DashboardQueue>? onOpenQueue;
  final ValueChanged<String>? onAssign;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  late final _feed = CollectionJobsController(widget.store)
    ..addListener(_updated);

  void _updated() {
    if (mounted) setState(() {});
  }

  List<MarketplaceOrder>? _orders;
  bool _ordersLoading = false;
  Object? _ordersError;
  Timer? _midnight;
  int _dashboardRevision = 0;

  @override
  void initState() {
    super.initState();
    _loadOrders();
    _scheduleDateChange();
  }

  void _scheduleDateChange() {
    final malaysia = DateTime.now().toUtc().add(const Duration(hours: 8));
    final tomorrow = DateTime.utc(
      malaysia.year,
      malaysia.month,
      malaysia.day + 1,
    );
    _midnight = Timer(tomorrow.difference(malaysia), () {
      if (!mounted) return;
      setState(() => _dashboardRevision++);
      _scheduleDateChange();
    });
  }

  Future<void> _loadOrders() async {
    if (_ordersLoading) return;
    setState(() {
      _ordersLoading = true;
      _ordersError = null;
    });
    try {
      final store =
          widget.marketplaceStore ??
          SupabaseMarketplaceStore(Supabase.instance.client);
      final orders = await store.loadOrders(admin: true);
      if (mounted) setState(() => _orders = orders);
    } catch (error) {
      if (mounted) {
        setState(() {
          _ordersError = error;
          _orders = null;
        });
      }
    } finally {
      if (mounted) setState(() => _ordersLoading = false);
    }
  }

  void _refresh() {
    setState(() => _dashboardRevision++);
    _feed.refresh();
    _loadOrders();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _feed.dispose();
    super.dispose();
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
              title: 'Operations Dashboard',
              subtitle: 'Pickup schedule, payments and work awaiting review',
              owner: 'Admin',
            ),
          ),
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: (_feed.loading || _ordersLoading) ? null : _refresh,
            icon: (_feed.loading || _ordersLoading)
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      if (_feed.loading)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              LinearProgressIndicator(),
              SizedBox(height: 6),
              Text('Loading fresh dashboard data…'),
            ],
          ),
        ),
      if (_feed.error != null)
        SurfaceCard(
          child: Row(
            children: [
              Icon(AppIcons.offline, color: context.colors.amber),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  collectionErrorMessage(_feed.error!),
                  style: TextStyle(color: context.colors.muted),
                ),
              ),
              IconButton(
                tooltip: 'Retry',
                onPressed: _refresh,
                icon: const Icon(AppIcons.refresh),
              ),
            ],
          ),
        ),
      if (_feed.jobs case final jobs?)
        StatsRow(
          stats: [
            StatData(
              '${jobs.where((j) => j.bookingStatus == 'pending').length}',
              'New requests',
              AppIcons.inbox,
              color: AppColors.amber,
            ),
            StatData(
              '${jobs.where((j) => j.bookingStatus == 'confirmed').length}',
              'To dispatch',
              AppIcons.userPlus,
              color: AppColors.blue,
            ),
            StatData(
              '${jobs.where((j) => j.isActive).length}',
              'Active pickups',
              AppIcons.truck,
            ),
            StatData(
              '${jobs.where((j) => j.bookingStatus == 'completed').length}',
              'Completed',
              AppIcons.taskDone,
            ),
          ],
        ),
      const SizedBox(height: 22),
      LayoutBuilder(
        builder: (context, constraints) {
          final jobs = _feed.jobs;
          final schedule = _DashboardSchedule(
            jobs: jobs,
            loading: _feed.loading,
            onOpen: widget.onOpenCollection,
            onAssign: widget.onAssign,
            now: DateTime.now(),
          );
          final inbox = _DashboardAttention(
            jobs: jobs,
            orders: _orders,
            orderError: _ordersError,
            onOpen: widget.onOpenQueue,
            collectionLoading: _feed.loading,
            marketLoading: _ordersLoading,
          );
          if (constraints.maxWidth < 810) {
            return Column(
              children: [schedule, const SizedBox(height: 16), inbox],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: schedule),
              const SizedBox(width: 18),
              Expanded(flex: 5, child: inbox),
            ],
          );
        },
      ),
      const SizedBox(height: 18),
      DashboardWeeklyCard(revision: _dashboardRevision, load: widget.loadWeek),
      const SizedBox(height: 18),
      DashboardBinAlertsCard(
        revision: _dashboardRevision,
        load: widget.loadBinAlerts,
      ),
    ],
  );
}

class _DashboardSchedule extends StatefulWidget {
  const _DashboardSchedule({
    required this.jobs,
    required this.loading,
    required this.now,
    required this.onOpen,
    required this.onAssign,
  });
  final List<CollectionJob>? jobs;
  final bool loading;
  final DateTime now;
  final VoidCallback onOpen;
  final ValueChanged<String>? onAssign;

  @override
  State<_DashboardSchedule> createState() => _DashboardScheduleState();
}

class _DashboardScheduleState extends State<_DashboardSchedule> {
  bool upcoming = false;
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final local = widget.now.toUtc().add(const Duration(hours: 8));
    final today = DateUtils.dateOnly(local);
    final jobs = (widget.jobs ?? const <CollectionJob>[]).where((job) {
      if (!job.isActive &&
          job.bookingStatus != 'pending' &&
          job.bookingStatus != 'confirmed') {
        return false;
      }
      final date = DateUtils.dateOnly(job.pickupDate);
      return upcoming ? date.isAfter(today) : date == today;
    }).toList()..sort(CollectionJob.bySchedule);

    final shown = jobs.take(expanded ? jobs.length : 5).toList();
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pickup schedule', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 3),
        Text(
          '${MaterialLocalizations.of(context).formatMediumDate(today)} · MYT',
          style: TextStyle(fontSize: 12.5, color: context.colors.muted),
        ),
      ],
    );
    final range = SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: false, label: Text('Today')),
        ButtonSegment(value: true, label: Text('Upcoming')),
      ],
      selected: {upcoming},
      onSelectionChanged: (s) => setState(() {
        upcoming = s.first;
        expanded = false;
      }),
    );
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, bounds) => bounds.maxWidth >= 430
                ? Row(
                    children: [
                      Expanded(child: heading),
                      const SizedBox(width: 12),
                      range,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [heading, const SizedBox(height: 12), range],
                  ),
          ),
          const SizedBox(height: 18),
          if (jobs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                widget.jobs == null
                    ? (widget.loading
                          ? 'Loading pickups…'
                          : 'Pickup schedule unavailable.')
                    : upcoming
                    ? 'No upcoming pickups scheduled.'
                    : 'No open pickups scheduled for today.',
                style: TextStyle(color: context.colors.muted),
              ),
            ),
          for (final (n, job) in shown.indexed)
            _ScheduleEntry(
              job: job,
              upcoming: upcoming,
              last: n == shown.length - 1,
              onAssign: widget.onAssign,
            ),
          if (jobs.length > 5)
            TextButton(
              onPressed: () => setState(() => expanded = !expanded),
              child: Text(
                expanded ? 'Show fewer' : 'Show all ${jobs.length} pickups',
              ),
            ),
          Divider(height: 1, color: context.colors.lineSoft),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: widget.onOpen,
              label: const Text('Open dispatch'),
              icon: const Icon(AppIcons.arrowRight, size: 17),
              iconAlignment: IconAlignment.end,
            ),
          ),
        ],
      ),
    );
  }
}

/// One pickup on the day's timeline: when, who and what, and the one action
/// that may be waiting on the administrator.
class _ScheduleEntry extends StatelessWidget {
  const _ScheduleEntry({
    required this.job,
    required this.upcoming,
    required this.last,
    required this.onAssign,
  });
  final CollectionJob job;
  final bool upcoming, last;
  final ValueChanged<String>? onAssign;

  @override
  Widget build(BuildContext context) {
    final p = context.colors;
    final unassigned =
        job.bookingStatus == 'confirmed' && job.collectorId == null;
    // Amber waits on the customer, blue waits on the administrator.
    final tone = job.bookingStatus == 'pending'
        ? p.amber
        : unassigned
        ? p.blue
        : p.green;
    final time = Text(
      upcoming
          ? '${MaterialLocalizations.of(context).formatShortMonthDay(job.pickupDate)} · ${job.pickupTime}'
          : job.pickupTime,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w800,
        color: p.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final status = Text(
      collectionStatusLabel(job.bookingStatus),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tone),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${job.customerName} · ${job.deviceName}',
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: p.ink,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          job.pickupAddress,
          style: TextStyle(fontSize: 13, color: p.muted, height: 1.35),
        ),
        if (job.collectorId != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Collector · ${job.collectorName ?? "Assigned"}',
              style: TextStyle(fontSize: 12, color: p.muted),
            ),
          ),
      ],
    );
    final assign = unassigned && onAssign != null
        ? TextButton.icon(
            onPressed: () => onAssign!(job.bookingId),
            icon: const Icon(AppIcons.userPlus, size: 16),
            label: const Text('Assign collector'),
          )
        : null;
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 470 ||
            MediaQuery.textScalerOf(context).scale(14) > 19) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Divider(height: 1, color: p.lineSoft),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [time, status],
                    ),
                    const SizedBox(height: 6),
                    details,
                    if (assign != null) ...[const SizedBox(height: 8), assign],
                  ],
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: upcoming ? 156 : 108,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [time, const SizedBox(height: 3), status],
              ),
            ),
            Expanded(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // The rail joins one pickup to the next and stops at the last.
                  Container(
                    margin: const EdgeInsets.only(left: 5),
                    padding: EdgeInsets.fromLTRB(22, 0, 0, last ? 6 : 22),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: last ? Colors.transparent : p.lineSoft,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: details),
                        if (assign != null) ...[
                          const SizedBox(width: 12),
                          assign,
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 3,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: tone,
                        shape: BoxShape.circle,
                        border: Border.all(color: p.panel, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: tone.withValues(alpha: .28),
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DashboardAttention extends StatelessWidget {
  const _DashboardAttention({
    required this.jobs,
    required this.orders,
    required this.onOpen,
    required this.orderError,
    required this.marketLoading,
    required this.collectionLoading,
  });
  final List<CollectionJob>? jobs;
  final List<MarketplaceOrder>? orders;
  final ValueChanged<DashboardQueue>? onOpen;
  final Object? orderError;
  final bool marketLoading, collectionLoading;

  @override
  Widget build(BuildContext context) {
    final transfers = jobs?.where(
      (j) =>
          j.payout?.status == 'pending' &&
          j.payout!.method != PayoutMethod.cash,
    );
    final wipes = jobs?.where((j) => j.canIssueWipeCertificate);
    final shipping = orders?.where((o) => o.readyToShip);
    final reviews = orders?.where((o) => o.needsReturnDecision);
    Widget row(
      DashboardQueue queue,
      String label,
      String detail,
      IconData icon,
      Color tint,
      Iterable<DateTime?>? dates,
      bool loading,
    ) {
      final times = dates?.toList();
      final known = times?.whereType<DateTime>().toList();
      known?.sort();
      final oldest = known?.firstOrNull;
      final subtitle = times == null
          ? (loading ? 'Loading…' : 'Count unavailable')
          : detail;
      final waiting = times == null || times.isEmpty
          ? null
          : oldest == null || known!.length != times.length
          ? 'Waiting time unavailable'
          : _wait(oldest);
      final count = times?.length ?? 0;
      // A queue left for a day reads as overdue; a few hours, as due.
      final age = oldest == null
          ? Duration.zero
          : DateTime.now().difference(oldest);
      final urgency = age.inHours >= 24
          ? context.colors.red
          : age.inHours >= 6
          ? context.colors.amber
          : context.colors.muted;
      return StaffActionSurface(
        onTap: onOpen == null ? null : () => onOpen!(queue),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 3,
          ),
          minLeadingWidth: 32,
          horizontalTitleGap: 12,
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: tint),
          ),
          title: Text(
            label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
              if (waiting != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.schedule_rounded, size: 13, color: urgency),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          waiting,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: urgency == context.colors.muted
                                ? context.colors.ink
                                : urgency,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 34),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: count > 0
                      ? tint.withValues(alpha: .13)
                      : context.colors.field,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  times?.length.toString() ?? '—',
                  textAlign: TextAlign.center,
                  style: AppType.heading(
                    size: 16,
                    weight: FontWeight.w800,
                    color: count > 0
                        ? context.colors.ink
                        : context.colors.muted,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                AppIcons.chevronRight,
                size: 16,
                color: context.colors.muted,
              ),
            ],
          ),
        ),
      );
    }

    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Needs attention',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 3),
          Text(
            'Oldest waiting item in each queue',
            style: TextStyle(fontSize: 12.5, color: context.colors.muted),
          ),
          const SizedBox(height: 10),
          row(
            DashboardQueue.transfers,
            'Buyback transfers',
            'DuitNow and bank payments',
            AppIcons.wallet,
            context.colors.green,
            transfers?.map((j) => j.completedAt),
            collectionLoading,
          ),
          Divider(height: 1, color: context.colors.lineSoft),
          row(
            DashboardQueue.shipping,
            'Orders to ship',
            'Paid and ready to dispatch',
            AppIcons.package,
            context.colors.blue,
            shipping?.map((o) => o.payment?.paidAt ?? o.createdAt),
            marketLoading,
          ),
          Divider(height: 1, color: context.colors.lineSoft),
          row(
            DashboardQueue.reviews,
            'Refund requests',
            'Returns and cancellations to review',
            AppIcons.undo,
            context.colors.amber,
            reviews?.map((o) => o.returnRequest!.requestedAt),
            marketLoading,
          ),
          Divider(height: 1, color: context.colors.lineSoft),
          row(
            DashboardQueue.certificates,
            'Wipe certificates',
            'Awaiting wipe confirmation',
            AppIcons.shieldCheck,
            context.colors.purple,
            wipes?.map((j) => j.wipeStartedAt),
            collectionLoading,
          ),
          if (orderError != null)
            Text(
              marketplaceErrorMessage(orderError!),
              style: TextStyle(fontSize: 12, color: context.colors.muted),
            ),
        ],
      ),
    );
  }

  String _wait(DateTime start) {
    final elapsed = DateTime.now().difference(start);
    final (value, unit) = elapsed.inDays > 0
        ? (elapsed.inDays, 'day')
        : elapsed.inHours > 0
        ? (elapsed.inHours, 'hour')
        : (elapsed.inMinutes, 'minute');
    if (value <= 0) return 'Waiting less than a minute';
    return 'Waiting $value $unit${value == 1 ? '' : 's'}';
  }
}
