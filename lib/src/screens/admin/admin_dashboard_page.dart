import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dashboard_weekly_card.dart';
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
  });
  final Future<DashboardWeek> Function() loadWeek;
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
  int _weekRevision = 0;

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
      setState(() => _weekRevision++);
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
    setState(() => _weekRevision++);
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
      DashboardWeeklyCard(revision: _weekRevision, load: widget.loadWeek),
      const SizedBox(height: 18),
      LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth < 840) {
            return const Column(
              children: [
                _DashboardWorkspace(),
                SizedBox(height: 12),
                DashboardBinPlaceholder(),
              ],
            );
          }
          return const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: _DashboardWorkspace()),
              SizedBox(width: 18),
              Expanded(child: DashboardBinPlaceholder()),
            ],
          );
        },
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

    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Pickup schedule',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                '${MaterialLocalizations.of(context).formatMediumDate(today)} · MYT',
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SegmentedButton<bool>(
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
          ),
          const SizedBox(height: 12),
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
          for (final job in jobs.take(expanded ? jobs.length : 5)) ...[
            Divider(height: 1, color: context.colors.lineSoft),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        upcoming
                            ? '${MaterialLocalizations.of(context).formatShortMonthDay(job.pickupDate)} · ${job.pickupTime}'
                            : job.pickupTime,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: context.colors.green,
                        ),
                      ),
                      Text(
                        collectionStatusLabel(job.bookingStatus),
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.muted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${job.customerName} · ${job.deviceName}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    job.pickupAddress,
                    style: TextStyle(fontSize: 13, color: context.colors.muted),
                  ),
                  if (job.bookingStatus == 'confirmed' &&
                      job.collectorId == null &&
                      widget.onAssign != null)
                    TextButton.icon(
                      onPressed: () => widget.onAssign!(job.bookingId),
                      icon: const Icon(AppIcons.userPlus, size: 16),
                      label: const Text('Assign collector'),
                    )
                  else if (job.collectorId != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Collector · ${job.collectorName ?? "Assigned"}',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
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
          : times.isEmpty
          ? detail
          : oldest == null || known!.length != times.length
          ? '$detail · Time unavailable'
          : '$detail · Oldest ${_wait(oldest)}';
      return Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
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
          subtitle: Text(
            subtitle,
            style: TextStyle(fontSize: 12, color: context.colors.muted),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                times?.length.toString() ?? '—',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: context.colors.ink,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                AppIcons.chevronRight,
                size: 16,
                color: context.colors.muted,
              ),
            ],
          ),
          onTap: onOpen == null ? null : () => onOpen!(queue),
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
          const SizedBox(height: 8),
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
    if (elapsed.inDays >= 1) return '${elapsed.inDays}d';
    if (elapsed.inHours >= 1) return '${elapsed.inHours}h';
    if (elapsed.inMinutes >= 1) return '${elapsed.inMinutes}m';
    return 'Just now';
  }
}

class _DashboardWorkspace extends StatelessWidget {
  const _DashboardWorkspace();

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Workspace',
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 24,
          runSpacing: 12,
          children: [
            for (final item in const [
              (AppIcons.truck, 'Home collection'),
              (AppIcons.store, 'Marketplace'),
              (AppIcons.trash, 'Smart bins'),
              (AppIcons.chart, 'Reports'),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(item.$1, size: 17, color: context.colors.muted),
                  const SizedBox(width: 6),
                  Text(item.$2),
                  const SizedBox(width: 7),
                  Icon(Icons.circle, size: 6, color: context.colors.green),
                  const SizedBox(width: 4),
                  Text(
                    'Live',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.colors.green,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}
