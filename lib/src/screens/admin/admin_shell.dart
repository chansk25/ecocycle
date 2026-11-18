import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../models/home_collection_data.dart';
import '../../services/admin_store.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../services/collection_jobs_controller.dart';
import '../../services/auth_service.dart';
import '../../services/document_store.dart';
import '../../services/home_collection_store.dart';
import '../../services/collector_schedule_store.dart';
import '../../services/marketplace_store.dart';
import '../../services/notification_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import '../shared/notification_center.dart';
import '../shared/collector_timetable_page.dart';
import 'admin_notifications_page.dart';
import 'admin_pricing_page.dart';
import 'admin_reports_page.dart';
import 'admin_security_page.dart';
import 'admin_users_page.dart';
import 'admin_rewards_page.dart';
import 'admin_smart_bins_page.dart';
import 'home_collection_admin_page.dart';
import 'marketplace_admin_page.dart';
import 'buyback_payouts_page.dart';
import '../../widgets/collector_invitation_panel.dart';
import '../../services/collector_account_store.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({
    super.key,
    this.collectionStore,
    this.marketplaceStore,
    this.notificationStore,
    this.adminStore,
    this.documentStore,
    this.scheduleStore,
    this.smartBinStore,
    this.collectorAccountStore,
  });

  final HomeCollectionStore? collectionStore;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;
  final AdminStore? adminStore;
  final DocumentStore? documentStore;
  final CollectorScheduleStore? scheduleStore;
  final SmartBinAdminStore? smartBinStore;
  final CollectorAccountStore? collectorAccountStore;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int index = 0;

  static const navItems = [
    AdminNavData('Dashboard', AppIcons.grid),
    AdminNavData('Home Collection', AppIcons.truck),
    AdminNavData('Collectors', AppIcons.group),
    AdminNavData('AI Pricing', AppIcons.priceCheck),
    AdminNavData('Marketplace', AppIcons.store),
    AdminNavData('Orders & Payments', AppIcons.receipt),
    AdminNavData('Smart Bins', AppIcons.trash),
    AdminNavData('Disposals', AppIcons.chip),
    AdminNavData('Rewards', AppIcons.gift),
    AdminNavData('Users & Roles', AppIcons.userCheck),
    AdminNavData('Reports & Audit', AppIcons.chart),
    AdminNavData('Notifications', AppIcons.bell),
    AdminNavData('Security', AppIcons.shield),
    AdminNavData('Buyback payouts', AppIcons.wallet),
  ];

  HomeCollectionStore get _store =>
      widget.collectionStore ??
      SupabaseHomeCollectionStore(
        Supabase.instance.client,
        CollectionRole.admin,
      );

  Future<void> _logout() async {
    try {
      await AuthScope.of(context).signOut();
      if (!mounted) return;
      Navigator.of(
        context,
      ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          authErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    }
  }

  Widget _page() => switch (index) {
    0 => AdminDashboardPage(
      store: _store,
      onOpenCollection: () => setState(() => index = 1),
    ),
    1 => HomeCollectionAdminPage(store: _store),
    2 => _AdminCollectorsPage(
      store: _store,
      accountStore: widget.collectorAccountStore,
      scheduleStore: widget.scheduleStore,
      onOpenCollection: () => setState(() => index = 1),
    ),
    3 => AdminPricingPage(store: widget.adminStore),
    4 => AdminMarketplacePage(store: widget.marketplaceStore),
    5 => AdminMarketplaceOrdersPage(store: widget.marketplaceStore),
    6 => AdminSmartBinsPage(store: widget.smartBinStore),
    7 => AdminSmartBinDisposalsPage(store: widget.smartBinStore),
    8 => const AdminRewardsPage(),
    9 => AdminUsersPage(store: widget.adminStore),
    10 => AdminReportsPage(
      store: widget.adminStore,
      documents: widget.documentStore,
    ),
    11 => AdminNotificationsPage(store: widget.notificationStore),
    12 => AdminSecurityPage(store: widget.adminStore),
    13 => const BuybackPayoutsPage(),
    _ => _AdminDesignPage(spec: _moduleSpecs[index]!),
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final desktop = constraints.maxWidth >= 880;
      final content = Column(
        children: [
          if (desktop)
            _AdminTopBar(
              section: navItems[index].label,
              onLogout: _logout,
              notificationStore: widget.notificationStore,
            ),
          Expanded(
            child: TabSwitchTransition(
              index: index,
              child: KeyedSubtree(key: ValueKey(index), child: _page()),
            ),
          ),
        ],
      );
      if (desktop) {
        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                AdminSideNav(
                  selectedIndex: index,
                  items: navItems,
                  onSelected: (value) => setState(() => index = value),
                  onLogout: _logout,
                ),
                Expanded(child: content),
              ],
            ),
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(
            navItems[index].label,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          actions: [
            const ThemeToggleButton(),
            NotificationBell(store: widget.notificationStore, admin: true),
            IconButton(
              tooltip: 'Log out',
              onPressed: _logout,
              icon: const Icon(AppIcons.logOut),
            ),
          ],
        ),
        drawer: Drawer(
          width: 250,
          child: SafeArea(
            child: AdminSideNav(
              selectedIndex: index,
              items: navItems,
              onSelected: (value) {
                Navigator.of(context).pop();
                setState(() => index = value);
              },
              onLogout: _logout,
            ),
          ),
        ),
        body: content,
      );
    },
  );
}

class AdminSideNav extends StatelessWidget {
  const AdminSideNav({
    super.key,
    required this.selectedIndex,
    required this.items,
    required this.onSelected,
    required this.onLogout,
  });

  final int selectedIndex;
  final List<AdminNavData> items;
  final ValueChanged<int> onSelected;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) => Container(
    width: 236,
    color: const Color(0xFF152A2E),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 16, 20),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.green2, AppColors.greenDeep],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: const Icon(AppIcons.recycle, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EcoCycle',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'OPERATIONS PORTAL',
                      style: TextStyle(
                        color: context.colors.tone(Color(0xFF9EB2B4)),
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(color: Color(0xFF365052), height: 1),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(11, 13, 11, 12),
            itemCount: items.length,
            itemBuilder: (context, position) {
              // Keep stable page indices while grouping payouts with collection.
              final order = items.length == 14
                  ? const [0, 1, 13, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
                  : List.generate(items.length, (i) => i);
              final i = order[position];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (i == 0) const _NavSection('OVERVIEW'),
                  if (i == 1) const _NavSection('COLLECTION & MARKETPLACE'),
                  if (i == 6) const _NavSection('SMART BIN & REWARD'),
                  if (i == 9) const _NavSection('SYSTEM'),
                  Material(
                    color: i == selectedIndex
                        ? const Color(0xFF214E45)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: InkWell(
                      onTap: () => onSelected(i),
                      hoverColor: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      child: SizedBox(
                        height: 42,
                        child: Row(
                          children: [
                            AnimatedContainer(
                              duration: AppMotion.of(context, AppMotion.medium),
                              width: 3,
                              height: i == selectedIndex ? 26 : 0,
                              decoration: BoxDecoration(
                                color: AppColors.green2,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Icon(
                              items[i].icon,
                              size: 19,
                              color: context.colors.tone(
                                i == selectedIndex
                                    ? Colors.white
                                    : const Color(0xFFAFBEC0),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Text(
                                items[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.colors.tone(
                                    i == selectedIndex
                                        ? Colors.white
                                        : const Color(0xFFCFDADB),
                                  ),
                                  fontSize: 13,
                                  fontWeight: i == selectedIndex
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (!items[i].live) const _SoonTag(),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                ],
              );
            },
          ),
        ),
        const Divider(color: Color(0xFF365052), height: 1),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: const CircleAvatar(
            radius: 17,
            backgroundColor: Color(0xFF305852),
            child: Icon(AppIcons.user, color: Colors.white, size: 20),
          ),
          title: const Text(
            'Administrator',
            style: TextStyle(color: Colors.white, fontSize: 12),
          ),
          subtitle: Text(
            'Signed in',
            style: TextStyle(
              color: context.colors.tone(Color(0xFF9EB2B4)),
              fontSize: 10,
            ),
          ),
          trailing: IconButton(
            tooltip: 'Log out',
            onPressed: onLogout,
            icon: Icon(
              AppIcons.logOut,
              color: context.colors.tone(Color(0xFFCFDADB)),
              size: 19,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SoonTag extends StatelessWidget {
  const _SoonTag();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppRadii.pill),
    ),
    child: Text(
      'Soon',
      style: TextStyle(
        color: context.colors.tone(Color(0xFF91A9AA)),
        fontSize: 9.5,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _NavSection extends StatelessWidget {
  const _NavSection(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 13, 0, 7),
    child: Text(
      title,
      style: TextStyle(
        color: context.colors.tone(Color(0xFF91A9AA)),
        fontSize: 10,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _AdminTopBar extends StatelessWidget {
  const _AdminTopBar({
    required this.section,
    required this.onLogout,
    this.notificationStore,
  });
  final String section;
  final VoidCallback onLogout;
  final NotificationStore? notificationStore;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        color: context.colors.panel,
        border: Border(bottom: BorderSide(color: context.colors.line)),
      ),
      child: Row(
        children: [
          Icon(AppIcons.home, size: 18, color: context.colors.muted),
          const SizedBox(width: 8),
          Icon(AppIcons.chevronRight, size: 16, color: context.colors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              section,
              style: TextStyle(
                color: context.colors.ink,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(width: 12),
          NotificationBell(
            store: notificationStore,
            color: context.colors.muted,
          ),
          const ThemeToggleButton(),
          const SizedBox(width: 8),
          Container(width: 1, height: 22, color: context.colors.line),
          const SizedBox(width: 14),
          Icon(AppIcons.shield, color: context.colors.green, size: 19),
          const SizedBox(width: 6),
          const Text('Admin', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Log out',
            onPressed: onLogout,
            icon: const Icon(AppIcons.logOut, size: 20),
          ),
        ],
      ),
    );
  }
}

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({
    super.key,
    required this.store,
    required this.onOpenCollection,
  });
  final HomeCollectionStore store;
  final VoidCallback onOpenCollection;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  late final _feed = CollectionJobsController(widget.store)
    ..addListener(_updated);

  void _updated() {
    if (mounted) setState(() {});
  }

  void _refresh() => _feed.refresh();

  @override
  void dispose() {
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
              subtitle: 'Collection activity and EcoCycle workspace',
              owner: 'Admin',
            ),
          ),
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: _feed.loading ? null : _refresh,
            icon: _feed.loading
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
      Builder(
        builder: (context) {
          final jobs = _feed.jobs;
          if (jobs == null) return const SizedBox.shrink();
          // Soonest pickups first; the feed itself is newest-date first.
          final upcoming =
              jobs
                  .where(
                    (j) =>
                        j.bookingStatus == 'pending' ||
                        j.bookingStatus == 'confirmed' ||
                        j.isActive,
                  )
                  .toList()
                ..sort(CollectionJob.bySchedule);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                  final schedule = _DashboardSchedule(
                    jobs: upcoming.take(5).toList(),
                    onOpen: widget.onOpenCollection,
                  );
                  const workspace = _DashboardWorkspace();
                  if (constraints.maxWidth < 770) {
                    return Column(
                      children: [
                        schedule,
                        const SizedBox(height: 16),
                        workspace,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: schedule),
                      const SizedBox(width: 16),
                      const Expanded(flex: 2, child: workspace),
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

class _DashboardSchedule extends StatelessWidget {
  const _DashboardSchedule({required this.jobs, required this.onOpen});
  final List<CollectionJob> jobs;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Collection schedule',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
            ),
            TextButton.icon(
              onPressed: onOpen,
              icon: const Icon(AppIcons.arrowRight, size: 17),
              label: const Text('Open dispatch'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (jobs.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                'No active collection requests',
                style: TextStyle(color: context.colors.muted),
              ),
            ),
          )
        else
          for (final job in jobs) ...[
            Divider(height: 1, color: context.colors.line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: context.colors.greenSoft,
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
                        Text(
                          job.deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.colors.muted,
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
                        '${job.pickupDate.day}/${job.pickupDate.month} · ${job.pickupTime}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        collectionStatusLabel(job.bookingStatus),
                        style: TextStyle(
                          color: context.colors.green,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
      ],
    ),
  );
}

class _DashboardWorkspace extends StatelessWidget {
  const _DashboardWorkspace();

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Workspace',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 13),
        _line(context, AppIcons.truck, 'Home collection', 'Live'),
        _line(context, AppIcons.store, 'Marketplace', 'Live'),
        _line(context, AppIcons.trash, 'Smart bins', 'Coming soon'),
        _line(context, AppIcons.chart, 'Reports', 'Live'),
      ],
    ),
  );

  Widget _line(
    BuildContext context,
    IconData icon,
    String name,
    String state,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(
      children: [
        Icon(icon, size: 19, color: context.colors.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Text(
          state,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: state == 'Live'
                ? context.colors.green
                : context.colors.muted,
          ),
        ),
      ],
    ),
  );
}

class _AdminCollectorsPage extends StatefulWidget {
  const _AdminCollectorsPage({
    required this.store,
    this.scheduleStore,
    this.onOpenCollection,
    this.accountStore,
  });
  final HomeCollectionStore store;
  final CollectorScheduleStore? scheduleStore;
  final VoidCallback? onOpenCollection;
  final CollectorAccountStore? accountStore;

  @override
  State<_AdminCollectorsPage> createState() => _AdminCollectorsPageState();
}

class _AdminCollectorsPageState extends State<_AdminCollectorsPage> {
  bool _timetable = false;
  String? _selectedCollector;
  late Future<List<CollectorAccount>> _collectors = widget.store
      .loadCollectors();
  String _query = '';

  void _refresh() => setState(() {
    _collectors = widget.store.loadCollectors();
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Team')),
              ButtonSegment(value: true, label: Text('Timetable')),
            ],
            selected: {_timetable},
            onSelectionChanged: (value) => setState(() {
              _timetable = value.single;
              _selectedCollector = null;
            }),
          ),
        ),
      ),
      Expanded(
        child: _timetable
            ? CollectorTimetablePage(
                admin: true,
                store: widget.scheduleStore,
                initialCollectorId: _selectedCollector,
                onOpenTasks: widget.onOpenCollection,
              )
            : _team(context),
      ),
    ],
  );

  Widget _team(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Collector Team',
              subtitle: 'Availability, vehicles and assigned areas',
              owner: 'Live',
            ),
          ),
          IconButton(
            tooltip: 'Refresh collectors',
            onPressed: _refresh,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      CollectorInvitationPanel(store: widget.accountStore, onChanged: _refresh),
      const SizedBox(height: 18),
      FutureBuilder<List<CollectorAccount>>(
        future: _collectors,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return SurfaceCard(
              child: Row(
                children: [
                  Icon(AppIcons.offline, color: context.colors.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(collectionErrorMessage(snapshot.error!)),
                  ),
                  IconButton(
                    tooltip: 'Retry',
                    onPressed: _refresh,
                    icon: const Icon(AppIcons.refresh),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final collectors = snapshot.data!;
          final visible = collectors
              .where(
                (collector) =>
                    _query.isEmpty ||
                    collector.name.toLowerCase().contains(_query) ||
                    (collector.assignedArea?.toLowerCase().contains(_query) ??
                        false) ||
                    (collector.vehicleNo?.toLowerCase().contains(_query) ??
                        false),
              )
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatsRow(
                stats: [
                  StatData(
                    '${collectors.length}',
                    'Team members',
                    AppIcons.group,
                  ),
                  StatData(
                    '${collectors.where((c) => c.readyForAssignment).length}',
                    'Available',
                    AppIcons.taskDone,
                  ),
                  StatData(
                    '${collectors.where((c) => !c.readyForAssignment).length}',
                    'Unavailable',
                    AppIcons.time,
                    color: AppColors.amber,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 350),
                child: TextField(
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppIcons.search),
                    hintText: 'Search collector, vehicle or area',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(18),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Collector availability',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: context.colors.line),
                    if (visible.isEmpty)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 52),
                        child: Text(
                          'No collectors found',
                          style: TextStyle(color: context.colors.muted),
                        ),
                      )
                    else
                      for (final collector in visible)
                        _CollectorDirectoryRow(
                          collector: collector,
                          onTimetable: () => setState(() {
                            _selectedCollector = collector.collectorId;
                            _timetable = true;
                          }),
                        ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _CollectorDirectoryRow extends StatelessWidget {
  const _CollectorDirectoryRow({
    required this.collector,
    required this.onTimetable,
  });
  final CollectorAccount collector;
  final VoidCallback onTimetable;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: context.colors.line)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final identity = Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: context.colors.greenSoft,
              child: Text(
                collector.name.isEmpty ? 'C' : collector.name[0].toUpperCase(),
                style: TextStyle(
                  color: context.colors.green,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                collector.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        );
        final status = StatusBadge(
          collector.readyForAssignment
              ? 'Available'
              : ((collector.vehicleNo ?? '').trim().isEmpty ||
                    (collector.assignedArea ?? '').trim().isEmpty)
              ? 'Needs setup'
              : 'Unavailable',
          color: collector.readyForAssignment
              ? AppColors.green
              : AppColors.amber,
        );
        if (constraints.maxWidth < 580) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              identity,
              const SizedBox(height: 11),
              Text(
                'Vehicle  ${collector.vehicleNo ?? 'Not set'}',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              const SizedBox(height: 3),
              Text(
                'Area  ${collector.assignedArea ?? 'Not set'}',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              status,
              TextButton.icon(
                onPressed: onTimetable,
                icon: const Icon(Icons.calendar_month),
                label: const Text('View timetable'),
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 3, child: identity),
            Expanded(
              flex: 2,
              child: Text(
                collector.vehicleNo ?? 'Not set',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                collector.assignedArea ?? 'Not set',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            status,
            IconButton(
              tooltip: 'View timetable',
              onPressed: onTimetable,
              icon: const Icon(Icons.calendar_month),
            ),
          ],
        );
      },
    ),
  );
}

class _ModuleSpec {
  const _ModuleSpec(this.title, this.subtitle, this.icon, this.columns);
  final String title;
  final String subtitle;
  final IconData icon;
  final List<String> columns;
}

const _moduleSpecs = <int, _ModuleSpec>{
  8: _ModuleSpec('Rewards', 'Points and transaction history', AppIcons.gift, [
    'ACCOUNT',
    'SOURCE',
    'POINTS',
    'DATE',
  ]),
  6: _ModuleSpec('Smart Bins', 'Locations and fill levels', AppIcons.trash, [
    'BIN',
    'LOCATION NAME',
    'FILL LEVEL',
    'STATUS',
  ]),
  7: _ModuleSpec('Disposal AI', 'Recognition and review queue', AppIcons.chip, [
    'RECORD',
    'ITEM',
    'CONFIDENCE',
    'STATUS',
  ]),
};

class _AdminDesignPage extends StatelessWidget {
  const _AdminDesignPage({required this.spec});
  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      AdminHeader(
        title: spec.title,
        subtitle: spec.subtitle,
        owner: 'Coming soon',
      ),
      const SizedBox(height: 22),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Icon(spec.icon, color: context.colors.green, size: 21),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      spec.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Icon(AppIcons.tune, size: 19, color: context.colors.muted),
                ],
              ),
            ),
            Divider(height: 1, color: context.colors.line),
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 630) {
                  return Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        Wrap(
                          spacing: 9,
                          runSpacing: 8,
                          children: [
                            for (final column in spec.columns)
                              Text(
                                column,
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 52),
                        _ModuleEmpty(spec.icon),
                      ],
                    ),
                  );
                }
                return Column(
                  children: [
                    Container(
                      color: context.colors.field,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          for (final column in spec.columns)
                            Expanded(
                              child: Text(
                                column,
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 56),
                    _ModuleEmpty(spec.icon),
                    const SizedBox(height: 62),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ],
  );
}

class _ModuleEmpty extends StatelessWidget {
  const _ModuleEmpty(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      children: [
        Icon(icon, size: 34, color: context.colors.muted),
        const SizedBox(height: 12),
        const Text(
          'No records yet',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'This workspace is not connected yet.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}
