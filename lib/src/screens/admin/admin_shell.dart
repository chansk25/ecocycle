import '../../widgets/collector_work_photo.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../widgets/logout_confirmation.dart';
import '../../widgets/staff_interactions.dart';
import '../../widgets/eco_brand_mark.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../models/home_collection_data.dart';
import '../../services/admin_store.dart';
import '../../services/dashboard_weekly_activity.dart';
import '../../services/dashboard_bin_alerts.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../services/buyback_payment_store.dart';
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
import 'admin_dashboard_page.dart';
export 'admin_dashboard_page.dart' show AdminDashboardPage;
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
    this.payoutStore,
    this.rewardStore,
    this.voucherStore,
    this.loadBinAlerts = DashboardBinAlert.load,
    this.loadWeek = DashboardWeek.load,
  });

  final HomeCollectionStore? collectionStore;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;
  final AdminStore? adminStore;
  final DocumentStore? documentStore;
  final CollectorScheduleStore? scheduleStore;
  final SmartBinAdminStore? smartBinStore;
  final CollectorAccountStore? collectorAccountStore;
  final BuybackPaymentStore? payoutStore;
  final RewardStore? rewardStore;
  final AdminRewardOfferStore? voucherStore;
  final Future<List<DashboardBinAlert>> Function() loadBinAlerts;
  final Future<DashboardWeek> Function() loadWeek;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int index = 0;
  DashboardQueue? _queue;
  String? _assignmentId;

  void _navigate(int next, {DashboardQueue? queue, String? assignmentId}) =>
      setState(() {
        index = next;
        _queue = queue;
        _assignmentId = assignmentId;
      });

  static const navItems = [
    AdminNavData('Dashboard', AppIcons.grid),
    AdminNavData('Home Collection', AppIcons.truck),
    AdminNavData('Collectors', AppIcons.group),
    AdminNavData('AI Pricing', AppIcons.priceCheck),
    AdminNavData('Marketplace', AppIcons.store),
    AdminNavData('Orders & Payments', AppIcons.receipt),
    AdminNavData('Smart Bins', AppIcons.trash),
    AdminNavData('Disposal records', AppIcons.chip),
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

  Future<void> _logout() => confirmEcoLogout(
    context,
    onConfirmed: () async {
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
    },
  );

  Widget _page() => switch (index) {
    0 => AdminDashboardPage(
      store: _store,
      loadBinAlerts: widget.loadBinAlerts,
      loadWeek: widget.loadWeek,
      marketplaceStore: widget.marketplaceStore,
      onOpenCollection: () => _navigate(1),
      onAssign: (id) => _navigate(1, assignmentId: id),
      onOpenQueue: (queue) => _navigate(switch (queue) {
        DashboardQueue.transfers => 13,
        DashboardQueue.certificates => 1,
        DashboardQueue.shipping || DashboardQueue.reviews => 5,
      }, queue: queue),
    ),
    1 => HomeCollectionAdminPage(
      store: _store,
      assignmentId: _assignmentId,
      certificatesOnly: _queue == DashboardQueue.certificates,
    ),
    2 => _AdminCollectorsPage(
      store: _store,
      accountStore: widget.collectorAccountStore,
      scheduleStore: widget.scheduleStore,
      onOpenCollection: () => setState(() => index = 1),
    ),
    3 => AdminPricingPage(store: widget.adminStore),
    4 => AdminMarketplacePage(store: widget.marketplaceStore),
    5 => AdminMarketplaceOrdersPage(
      store: widget.marketplaceStore,
      initialFilter: switch (_queue) {
        DashboardQueue.shipping => 'ship',
        DashboardQueue.reviews => 'review',
        _ => 'all',
      },
    ),
    6 => AdminSmartBinsPage(store: widget.smartBinStore),
    7 => AdminSmartBinDisposalsPage(store: widget.smartBinStore),
    8 => AdminRewardsPage(
      store: widget.rewardStore,
      voucherStore: widget.voucherStore,
    ),
    9 => AdminUsersPage(store: widget.adminStore),
    10 => AdminReportsPage(
      store: widget.adminStore,
      documents: widget.documentStore,
    ),
    11 => AdminNotificationsPage(store: widget.notificationStore),
    12 => AdminSecurityPage(store: widget.adminStore),
    13 => BuybackPayoutsPage(
      store: widget.payoutStore,
      transfersOnly: _queue == DashboardQueue.transfers,
    ),
    _ => _AdminDesignPage(spec: _moduleSpecs[index]!),
  };

  @override
  Widget build(BuildContext context) => StaffAppearance(
    child: LayoutBuilder(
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
                    onSelected: (value) => _navigate(value),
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
              NotificationBell(
                store: widget.notificationStore,
                role: LoginRole.admin,
              ),
              IconButton(
                tooltip: 'Log out',
                onPressed: _logout,
                icon: const Icon(AppIcons.logOut),
              ),
            ],
          ),
          drawer: Drawer(
            width: 244,
            child: SafeArea(
              child: AdminSideNav(
                selectedIndex: index,
                items: navItems,
                onSelected: (value) {
                  Navigator.of(context).pop();
                  _navigate(value);
                },
                onLogout: _logout,
              ),
            ),
          ),
          body: content,
        );
      },
    ),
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

  static const _rule = Color(0xFF2B4447);

  /// The bar is dark in both themes, so its accent does not follow them.
  static const _mint = Color(0xFF7BDDB4);
  static const _quiet = Color(0xFF8FA8A9);

  @override
  Widget build(BuildContext context) => Container(
    width: 244,
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        colors: [Color(0xFF17302F), Color(0xFF10232A)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ),
    ),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 16, 18),
          child: Row(
            children: [
              const EcoBrandMark(size: 38),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EcoCycle',
                      style: AppType.heading(
                        size: 19,
                        weight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'OPERATIONS PORTAL',
                      style: TextStyle(
                        color: context.colors.tone(_quiet),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(color: _rule, height: 1),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            itemCount: items.length,
            itemBuilder: (context, position) {
              // Keep stable page indices while grouping payouts with collection.
              final order = items.length == 14
                  ? const [0, 1, 13, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
                  : List.generate(items.length, (i) => i);
              final i = order[position];
              final selected = i == selectedIndex;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (i == 0) const _NavSection('OVERVIEW'),
                  if (i == 1) const _NavSection('COLLECTION & MARKETPLACE'),
                  if (i == 6) const _NavSection('SMART BIN & REWARD'),
                  if (i == 9) const _NavSection('SYSTEM'),
                  Semantics(
                    selected: selected,
                    child: StaffActionSurface(
                      radius: AppRadii.md,
                      fill: selected ? const Color(0xFF1F4A42) : null,
                      focusColor: const Color(0xFF94E5C3),
                      onTap: () => onSelected(i),
                      child: SizedBox(
                        height: 40,
                        child: Row(
                          children: [
                            AnimatedContainer(
                              duration: AppMotion.of(context, AppMotion.medium),
                              width: 3,
                              height: selected ? 20 : 0,
                              decoration: BoxDecoration(
                                color: _mint,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Icon(
                              items[i].icon,
                              size: 19,
                              color: selected
                                  ? _mint
                                  : context.colors.tone(
                                      const Color(0xFFA9BABC),
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                items[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.colors.tone(
                                    selected
                                        ? Colors.white
                                        : const Color(0xFFCFDADB),
                                  ),
                                  fontSize: 13.5,
                                  fontWeight: selected
                                      ? FontWeight.w700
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
                  const SizedBox(height: 2),
                ],
              );
            },
          ),
        ),
        const Divider(color: _rule, height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF28504A),
                  borderRadius: BorderRadius.circular(AppRadii.sm + 2),
                ),
                child: const Icon(AppIcons.user, color: Colors.white, size: 19),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Administrator',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: _mint,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Signed in',
                          style: TextStyle(
                            color: context.colors.tone(_quiet),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Log out',
                onPressed: onLogout,
                icon: Icon(
                  AppIcons.logOut,
                  color: context.colors.tone(const Color(0xFFCFDADB)),
                  size: 19,
                ),
              ),
            ],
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
    padding: const EdgeInsets.fromLTRB(14, 14, 0, 6),
    child: Text(
      title,
      style: TextStyle(
        color: context.colors.tone(Color(0xFF7F9A9C)),
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
      ),
    ),
  );
}

class _MalaysiaDateLabel extends StatefulWidget {
  const _MalaysiaDateLabel();
  @override
  State<_MalaysiaDateLabel> createState() => _MalaysiaDateLabelState();
}

class _MalaysiaDateLabelState extends State<_MalaysiaDateLabel>
    with WidgetsBindingObserver {
  late DateTime _day;
  Timer? _midnight;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    final utc = DateTime.now().toUtc();
    _day = utc.add(const Duration(hours: 8));
    final next = DateTime.utc(
      _day.year,
      _day.month,
      _day.day + 1,
    ).subtract(const Duration(hours: 8));
    _midnight?.cancel();
    _midnight = Timer(next.difference(utc), () => setState(_schedule));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_schedule);
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = _day;
    return Text(
      '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
      style: TextStyle(
        color: context.colors.muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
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
    final p = context.colors;
    return Container(
      height: 60,
      padding: const EdgeInsets.only(left: 26, right: 16),
      decoration: BoxDecoration(
        color: p.panel,
        border: Border(bottom: BorderSide(color: p.lineSoft)),
      ),
      child: Row(
        children: [
          Icon(AppIcons.home, size: 17, color: p.muted),
          const SizedBox(width: 8),
          Icon(AppIcons.chevronRight, size: 15, color: p.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              section,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.ink,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          // Today's date, set apart as a quiet capsule.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: p.field,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(color: p.lineSoft),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.calendar, size: 14, color: p.muted),
                const SizedBox(width: 6),
                const _MalaysiaDateLabel(),
              ],
            ),
          ),
          const SizedBox(width: 8),
          NotificationBell(
            store: notificationStore,
            role: LoginRole.admin,
            color: p.muted,
          ),
          const ThemeToggleButton(),
          const SizedBox(width: 8),
          Container(width: 1, height: 22, color: p.line),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(9, 6, 12, 6),
            decoration: BoxDecoration(
              color: p.greenSoft,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.shield, color: p.green, size: 17),
                const SizedBox(width: 6),
                Text(
                  'Admin',
                  style: TextStyle(
                    color: context.accentDeep,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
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
  Widget build(BuildContext context) {
    final tabs = Align(
      alignment: AlignmentDirectional.centerStart,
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
    );
    return _timetable
        ? CollectorTimetablePage(
            admin: true,
            store: widget.scheduleStore,
            initialCollectorId: _selectedCollector,
            onOpenTasks: widget.onOpenCollection,
            viewSwitcher: tabs,
          )
        : _team(context, tabs);
  }

  Widget _team(BuildContext context, Widget tabs) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Collector Team',
              subtitle: 'Availability, vehicles and assigned areas',
              owner: 'Roster',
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
      CollectorInvitationPanel(
        store: widget.accountStore,
        onChanged: _refresh,
        leading: tabs,
      ),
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
                          onRefresh: _refresh,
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
    required this.onRefresh,
    required this.onTimetable,
  });
  final CollectorAccount collector;
  final VoidCallback onRefresh;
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
            CollectorWorkAvatar(
              name: collector.name,
              path: collector.approvedPhoto,
              size: 40,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    collector.name,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  if (collector.pendingPhoto != null)
                    TextButton.icon(
                      onPressed: () => reviewCollectorPhoto(
                        context,
                        collector,
                        onChanged: onRefresh,
                      ),
                      icon: const Icon(Icons.portrait_outlined),
                      label: const Text('Review work photo'),
                    )
                  else
                    Text(
                      collector.photoStatus,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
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
