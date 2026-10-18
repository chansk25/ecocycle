import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../models/home_collection_data.dart';
import '../../services/auth_service.dart';
import '../../services/home_collection_store.dart';
import '../../services/marketplace_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'home_collection_admin_page.dart';
import 'marketplace_admin_page.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, this.collectionStore, this.marketplaceStore});

  final HomeCollectionStore? collectionStore;
  final MarketplaceStore? marketplaceStore;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int index = 0;

  static const navItems = [
    AdminNavData('Dashboard', Icons.grid_view_rounded),
    AdminNavData('Home Collection', Icons.local_shipping_outlined),
    AdminNavData('Collectors', Icons.groups_2_outlined),
    AdminNavData('AI Pricing', Icons.price_check_outlined),
    AdminNavData('Marketplace', Icons.storefront_outlined),
    AdminNavData('Orders & Payments', Icons.receipt_long_outlined),
    AdminNavData('Users & Roles', Icons.people_alt_outlined),
    AdminNavData('Rewards', Icons.card_giftcard_outlined),
    AdminNavData('Smart Bins', Icons.delete_outline),
    AdminNavData('Disposal AI', Icons.memory_outlined),
    AdminNavData('Reports & Audit', Icons.insert_chart_outlined),
    AdminNavData('Notifications', Icons.notifications_none_outlined),
    AdminNavData('Security', Icons.shield_outlined),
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(authErrorMessage(error))));
      }
    }
  }

  Widget _page() => switch (index) {
    0 => AdminDashboardPage(
      store: _store,
      onOpenCollection: () => setState(() => index = 1),
    ),
    1 => HomeCollectionAdminPage(store: _store),
    2 => _AdminCollectorsPage(store: _store),
    4 => AdminMarketplacePage(store: widget.marketplaceStore),
    5 => AdminMarketplaceOrdersPage(store: widget.marketplaceStore),
    _ => _AdminDesignPage(spec: _moduleSpecs[index]!),
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final desktop = constraints.maxWidth >= 880;
      final content = Column(
        children: [
          if (desktop)
            _AdminTopBar(section: navItems[index].label, onLogout: _logout),
          Expanded(child: _page()),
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
            IconButton(
              tooltip: 'Log out',
              onPressed: _logout,
              icon: const Icon(Icons.logout_outlined),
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
                  color: AppColors.green,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.recycling, color: Colors.white),
              ),
              const SizedBox(width: 10),
              const Expanded(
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
                        color: Color(0xFF9EB2B4),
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
            itemBuilder: (context, i) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (i == 0) const _NavSection('OVERVIEW'),
                if (i == 1) const _NavSection('COLLECTION & COMMERCE'),
                if (i == 6) const _NavSection('SHARED OPERATIONS'),
                if (i == 10) const _NavSection('SYSTEM'),
                Material(
                  color: i == selectedIndex
                      ? const Color(0xFF214E45)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  child: InkWell(
                    onTap: () => onSelected(i),
                    borderRadius: BorderRadius.circular(7),
                    child: SizedBox(
                      height: 42,
                      child: Row(
                        children: [
                          Container(
                            width: 3,
                            height: 26,
                            color: i == selectedIndex
                                ? AppColors.green2
                                : Colors.transparent,
                          ),
                          const SizedBox(width: 11),
                          Icon(
                            items[i].icon,
                            size: 19,
                            color: i == selectedIndex
                                ? Colors.white
                                : const Color(0xFFAFBEC0),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              items[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: i == selectedIndex
                                    ? Colors.white
                                    : const Color(0xFFCFDADB),
                                fontSize: 13,
                                fontWeight: i == selectedIndex
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 3),
              ],
            ),
          ),
        ),
        const Divider(color: Color(0xFF365052), height: 1),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: const CircleAvatar(
            radius: 17,
            backgroundColor: Color(0xFF305852),
            child: Icon(Icons.person_outline, color: Colors.white, size: 20),
          ),
          title: const Text(
            'Administrator',
            style: TextStyle(color: Colors.white, fontSize: 12),
          ),
          subtitle: const Text(
            'Signed in',
            style: TextStyle(color: Color(0xFF9EB2B4), fontSize: 10),
          ),
          trailing: IconButton(
            tooltip: 'Log out',
            onPressed: onLogout,
            icon: const Icon(Icons.logout, color: Color(0xFFCFDADB), size: 19),
          ),
        ),
      ],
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
      style: const TextStyle(
        color: Color(0xFF91A9AA),
        fontSize: 10,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _AdminTopBar extends StatelessWidget {
  const _AdminTopBar({required this.section, required this.onLogout});
  final String section;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          const Icon(Icons.home_outlined, size: 18, color: AppColors.muted),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              section,
              style: const TextStyle(
                color: AppColors.ink,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(width: 20),
          Container(width: 1, height: 22, color: AppColors.line),
          const SizedBox(width: 14),
          const Icon(Icons.shield_outlined, color: AppColors.green, size: 19),
          const SizedBox(width: 6),
          const Text('Admin', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Log out',
            onPressed: onLogout,
            icon: const Icon(Icons.logout_outlined, size: 20),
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
  late Stream<List<CollectionJob>> _jobs = widget.store.watchJobs();

  void _refresh() => setState(() => _jobs = widget.store.watchJobs());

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
            onPressed: _refresh,
            icon: const Icon(Icons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      StreamBuilder<List<CollectionJob>>(
        stream: _jobs,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return SurfaceCard(
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_outlined, color: AppColors.amber),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      collectionErrorMessage(snapshot.error!),
                      style: const TextStyle(color: AppColors.muted),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Retry',
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final jobs = snapshot.data!;
          final upcoming = jobs
              .where(
                (j) =>
                    j.bookingStatus == 'pending' ||
                    j.bookingStatus == 'confirmed' ||
                    j.isActive,
              )
              .take(5)
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatsRow(
                stats: [
                  StatData(
                    '${jobs.where((j) => j.bookingStatus == 'pending').length}',
                    'New requests',
                    Icons.inbox_outlined,
                    color: AppColors.amber,
                  ),
                  StatData(
                    '${jobs.where((j) => j.bookingStatus == 'confirmed').length}',
                    'To dispatch',
                    Icons.person_add_alt_outlined,
                    color: AppColors.blue,
                  ),
                  StatData(
                    '${jobs.where((j) => j.isActive).length}',
                    'Active pickups',
                    Icons.local_shipping_outlined,
                  ),
                  StatData(
                    '${jobs.where((j) => j.bookingStatus == 'completed').length}',
                    'Completed',
                    Icons.task_alt_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 22),
              LayoutBuilder(
                builder: (context, constraints) {
                  final schedule = _DashboardSchedule(
                    jobs: upcoming,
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
              icon: const Icon(Icons.arrow_forward, size: 17),
              label: const Text('Open dispatch'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (jobs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                'No active collection requests',
                style: TextStyle(color: AppColors.muted),
              ),
            ),
          )
        else
          for (final job in jobs) ...[
            const Divider(height: 1, color: AppColors.line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.greenSoft,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.devices_outlined,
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
                        '${job.pickupDate.day}/${job.pickupDate.month} · ${job.pickupTime}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        collectionStatusLabel(job.bookingStatus),
                        style: const TextStyle(
                          color: AppColors.green,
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
        _line(Icons.local_shipping_outlined, 'Home collection', 'Live'),
        _line(Icons.storefront_outlined, 'Marketplace', 'Live'),
        _line(Icons.delete_outline, 'Smart bins', 'Design'),
        _line(Icons.insert_chart_outlined, 'Reports', 'Design'),
      ],
    ),
  );

  Widget _line(IconData icon, String name, String state) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(
      children: [
        Icon(icon, size: 19, color: AppColors.muted),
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
            color: state == 'Live' ? AppColors.green : AppColors.muted,
          ),
        ),
      ],
    ),
  );
}

class _AdminCollectorsPage extends StatefulWidget {
  const _AdminCollectorsPage({required this.store});
  final HomeCollectionStore store;

  @override
  State<_AdminCollectorsPage> createState() => _AdminCollectorsPageState();
}

class _AdminCollectorsPageState extends State<_AdminCollectorsPage> {
  late Future<List<CollectorAccount>> _collectors = widget.store
      .loadCollectors();
  String _query = '';

  void _refresh() =>
      setState(() => _collectors = widget.store.loadCollectors());

  @override
  Widget build(BuildContext context) => AppPage(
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
            icon: const Icon(Icons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 22),
      FutureBuilder<List<CollectorAccount>>(
        future: _collectors,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return SurfaceCard(
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_outlined, color: AppColors.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(collectionErrorMessage(snapshot.error!)),
                  ),
                  IconButton(
                    tooltip: 'Retry',
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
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
                    Icons.groups_2_outlined,
                  ),
                  StatData(
                    '${collectors.where((c) => c.readyForAssignment).length}',
                    'Available',
                    Icons.task_alt_outlined,
                  ),
                  StatData(
                    '${collectors.where((c) => !c.readyForAssignment).length}',
                    'Unavailable',
                    Icons.schedule_outlined,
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
                    prefixIcon: Icon(Icons.search),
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
                    const Divider(height: 1, color: AppColors.line),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 52),
                        child: Text(
                          'No collectors found',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      )
                    else
                      for (final collector in visible)
                        _CollectorDirectoryRow(collector: collector),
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
  const _CollectorDirectoryRow({required this.collector});
  final CollectorAccount collector;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.line)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final identity = Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: AppColors.greenSoft,
              child: Text(
                collector.name.isEmpty ? 'C' : collector.name[0].toUpperCase(),
                style: const TextStyle(
                  color: AppColors.green,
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
          collector.readyForAssignment ? 'Available' : 'Unavailable',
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
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 3),
              Text(
                'Area  ${collector.assignedArea ?? 'Not set'}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              status,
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
  3: _ModuleSpec(
    'AI Pricing',
    'Price references and appraisal rules',
    Icons.price_check_outlined,
    ['DEVICE', 'CAPACITY', 'REFERENCE', 'RULE'],
  ),
  4: _ModuleSpec(
    'Marketplace',
    'Refurbished product listings',
    Icons.storefront_outlined,
    ['PRODUCT', 'CONDITION', 'PRICE', 'STATUS'],
  ),
  5: _ModuleSpec(
    'Orders & Payments',
    'Marketplace order activity',
    Icons.receipt_long_outlined,
    ['ORDER', 'CUSTOMER', 'TOTAL', 'STATUS'],
  ),
  6: _ModuleSpec(
    'Users & Roles',
    'Account directory and access',
    Icons.people_alt_outlined,
    ['USER', 'EMAIL', 'ROLE', 'STATUS'],
  ),
  7: _ModuleSpec(
    'Rewards',
    'Points and transaction history',
    Icons.card_giftcard_outlined,
    ['ACCOUNT', 'SOURCE', 'POINTS', 'DATE'],
  ),
  8: _ModuleSpec(
    'Smart Bins',
    'Locations and fill levels',
    Icons.delete_outline,
    ['BIN', 'LOCATION', 'FILL LEVEL', 'STATUS'],
  ),
  9: _ModuleSpec(
    'Disposal AI',
    'Recognition and review queue',
    Icons.memory_outlined,
    ['RECORD', 'ITEM', 'CONFIDENCE', 'STATUS'],
  ),
  10: _ModuleSpec(
    'Reports & Audit',
    'Operational exports and audit trail',
    Icons.insert_chart_outlined,
    ['REPORT', 'PERIOD', 'FORMAT', 'STATUS'],
  ),
  11: _ModuleSpec(
    'Notifications',
    'Customer and staff messages',
    Icons.notifications_none_outlined,
    ['MESSAGE', 'AUDIENCE', 'CHANNEL', 'STATUS'],
  ),
  12: _ModuleSpec(
    'Security',
    'Access policy and audit events',
    Icons.shield_outlined,
    ['EVENT', 'ACTOR', 'DATE', 'STATUS'],
  ),
};

class _AdminDesignPage extends StatelessWidget {
  const _AdminDesignPage({required this.spec});
  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      AdminHeader(title: spec.title, subtitle: spec.subtitle, owner: 'Design'),
      const SizedBox(height: 22),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Icon(spec.icon, color: AppColors.green, size: 21),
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
                  const Icon(
                    Icons.tune_outlined,
                    size: 19,
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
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
                                style: const TextStyle(
                                  color: AppColors.muted,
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
                      color: const Color(0xFFF6F9F8),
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
                                style: const TextStyle(
                                  color: AppColors.muted,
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
        Icon(icon, size: 34, color: AppColors.muted),
        const SizedBox(height: 12),
        const Text(
          'No records yet',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          'This workspace is not connected yet.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}
