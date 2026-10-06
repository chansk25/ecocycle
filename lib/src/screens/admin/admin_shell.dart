import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/realtime_sections.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int index = 0;

  static const navItems = [
    AdminNavData('Dashboard', Icons.dashboard_outlined),
    AdminNavData('Users', Icons.people_alt_outlined),
    AdminNavData('Appointments', Icons.event_note_outlined),
    AdminNavData('Marketplace', Icons.storefront_outlined),
    AdminNavData('Orders', Icons.payments_outlined),
    AdminNavData('Rewards', Icons.card_giftcard_outlined),
    AdminNavData('Smart Bins', Icons.delete_outline),
    AdminNavData('Disposal AI', Icons.memory_outlined),
    AdminNavData('Reports', Icons.insert_chart_outlined),
    AdminNavData('Notifications', Icons.campaign_outlined),
    AdminNavData('Security', Icons.shield_outlined),
  ];

  static const pages = [
    AdminDashboardPage(),
    AdminUsersPage(),
    AdminAppointmentsPage(),
    AdminMarketplacePage(),
    AdminOrdersPage(),
    AdminRewardsPage(),
    AdminSmartBinsPage(),
    AdminDisposalAiPage(),
    AdminReportsPage(),
    AdminNotificationsPage(),
    AdminSecurityPage(),
  ];

  void _setIndex(int value) {
    setState(() => index = value);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;

        if (wide) {
          return Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  AdminSideNav(
                    selectedIndex: index,
                    items: navItems,
                    onSelected: _setIndex,
                  ),
                  Expanded(child: pages[index]),
                ],
              ),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(
              navItems[index].label,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            actions: [
              IconButton(
                tooltip: 'Log out',
                onPressed: () => _logout(context),
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          drawer: Drawer(
            child: SafeArea(
              child: AdminSideNav(
                selectedIndex: index,
                items: navItems,
                showLogout: false,
                onSelected: (value) {
                  Navigator.of(context).pop();
                  _setIndex(value);
                },
              ),
            ),
          ),
          body: pages[index],
        );
      },
    );
  }
}

class AdminSideNav extends StatelessWidget {
  const AdminSideNav({
    super.key,
    required this.selectedIndex,
    required this.items,
    required this.onSelected,
    this.showLogout = true,
  });

  final int selectedIndex;
  final List<AdminNavData> items;
  final ValueChanged<int> onSelected;
  final bool showLogout;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 186,
      color: const Color(0xFF10222A),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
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
                        'EcoCycle Admin',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Admin Portal',
                        style: TextStyle(
                          color: Color(0xFFB8C8D0),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (i == 0) const _AdminSectionLabel('Overview'),
                    if (i == 1) const _AdminSectionLabel('Shared Management'),
                    if (i == 2) const _AdminSectionLabel('Your Part'),
                    if (i == 6) const _AdminSectionLabel('Teammate Part'),
                    if (i == 8) const _AdminSectionLabel('System Tools'),
                    _AdminNavTile(
                      item: item,
                      selected: selectedIndex == i,
                      onTap: () => onSelected(i),
                    ),
                  ],
                );
              },
            ),
          ),
          if (showLogout)
            Padding(
              padding: const EdgeInsets.all(12),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                ),
                onPressed: () => _logout(context),
                icon: const Icon(Icons.logout),
                label: const Text('Log out'),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> _logout(BuildContext context) async {
  try {
    await AuthScope.of(context).signOut();
    if (context.mounted) {
      Navigator.of(
        context,
      ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(authErrorMessage(error))));
    }
  }
}

class _AdminSectionLabel extends StatelessWidget {
  const _AdminSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 7),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          color: Color(0xFF8FA2AD),
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class _AdminNavTile extends StatelessWidget {
  const _AdminNavTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final AdminNavData item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border(
                left: BorderSide(
                  color: selected ? AppColors.green : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
            child: Row(
              children: [
                Icon(
                  item.icon,
                  size: 17,
                  color: selected ? Colors.white : const Color(0xFFB8C8D0),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? Colors.white : const Color(0xFFB8C8D0),
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: AppColors.green,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AdminDashboardPage extends StatelessWidget {
  const AdminDashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppPage(
      maxWidth: 1180,
      children: [
        AdminHeader(
          title: 'Operations Dashboard',
          subtitle:
              'Monitor collection, marketplace, smart bin, disposal, and reward performance from one admin portal.',
          owner: 'Shared Admin',
        ),
        SizedBox(height: 16),
        StatsRow(
          stats: [
            StatData('42', 'Open bookings', Icons.event_available_outlined),
            StatData(
              '18',
              'Active bins',
              Icons.delete_outline,
              color: AppColors.blue,
            ),
            StatData(
              'RM 8.4k',
              'Marketplace sales',
              Icons.storefront_outlined,
              color: AppColors.amber,
            ),
            StatData(
              '96%',
              'System health',
              Icons.health_and_safety_outlined,
              color: AppColors.green,
            ),
          ],
        ),
        SizedBox(height: 16),
        ResponsiveTwoColumn(
          left: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardHeader(
                  icon: Icons.local_shipping_outlined,
                  title: 'Collection Schedule',
                  subtitle: 'Your Part',
                ),
                SizedBox(height: 12),
                HistoryRow(
                  title: '10:00 AM - Chan Soon Kit',
                  subtitle: 'Collector Amir H. - Laptop and phone',
                  color: AppColors.green,
                ),
                HistoryRow(
                  title: '11:30 AM - Nur Aina',
                  subtitle: 'Pending collector inspection',
                  color: AppColors.amber,
                ),
              ],
            ),
          ),
          right: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardHeader(
                  icon: Icons.delete_outline,
                  title: 'Live Map and Smart Bins',
                  subtitle: 'Teammate Part',
                  color: AppColors.blue,
                ),
                SizedBox(height: 12),
                SmartBinRealtimeMap(height: 240),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class AdminUsersPage extends StatelessWidget {
  const AdminUsersPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'User Account Management',
      subtitle:
          'Search, verify, suspend, and review customer or collector accounts.',
      owner: 'Shared Module',
      icon: Icons.people_alt_outlined,
      primaryTitle: 'User Directory',
      primaryRows: [
        HistoryRow(
          title: 'Chan Soon Kit - USR-10215',
          subtitle: 'Verified customer - Segamat - 1,240 points',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Amir H. - COL-008',
          subtitle: 'Collector - Route A - active shift',
          color: AppColors.blue,
        ),
        HistoryRow(
          title: 'Pending KYC - USR-10402',
          subtitle: 'Document review required',
          color: AppColors.amber,
        ),
      ],
      secondaryTitle: 'Account Actions',
      secondaryRows: [
        InfoRow(label: 'Profile verification', value: 'Enabled'),
        InfoRow(label: 'Suspension workflow', value: 'Admin approval'),
        InfoRow(label: 'Role permission', value: 'Customer, collector, admin'),
      ],
    );
  }
}

class AdminAppointmentsPage extends StatelessWidget {
  const AdminAppointmentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Collection Dispatch Board',
      subtitle:
          'Assign collectors, monitor routes, and handle pickup reschedule requests.',
      owner: 'Your Part',
      icon: Icons.event_note_outlined,
      color: AppColors.amber,
      primaryTitle: 'Pickup Assignment Queue',
      primaryRows: [
        HistoryRow(
          title: 'BK-240825-019',
          subtitle: 'Laptop and phone - assign collector',
          color: AppColors.amber,
        ),
        HistoryRow(
          title: 'BK-240825-020',
          subtitle: 'Tablet pickup - collector Amir H.',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'BK-240825-021',
          subtitle: 'Customer requested reschedule',
          color: AppColors.red,
        ),
      ],
      secondaryTitle: 'Route and Collector Status',
      secondaryRows: [
        InfoRow(label: 'Collectors online', value: '8'),
        InfoRow(label: 'Delayed tasks', value: '2'),
        InfoRow(label: 'Inspection disputes', value: '1'),
      ],
    );
  }
}

class AdminMarketplacePage extends StatelessWidget {
  const AdminMarketplacePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Marketplace Product Editor',
      subtitle:
          'Create or edit refurbished product listing, stock, grade, and publication status.',
      owner: 'Your Part',
      icon: Icons.storefront_outlined,
      color: AppColors.blue,
      primaryTitle: 'Product Management',
      primaryRows: [
        HistoryRow(
          title: 'Certified iPhone 13',
          subtitle: 'Grade A - 4 units - published',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Lenovo ThinkPad T480',
          subtitle: 'Grade B - pending quality checklist',
          color: AppColors.amber,
        ),
        HistoryRow(
          title: 'Samsung Tablet S6',
          subtitle: 'Draft listing - missing photos',
          color: AppColors.red,
        ),
      ],
      secondaryTitle: 'Quality Checklist',
      secondaryRows: [
        InfoRow(label: 'Warranty rule', value: '6 months default'),
        InfoRow(label: 'Required images', value: 'Front, back, defects'),
        InfoRow(label: 'Publication approval', value: 'Admin required'),
      ],
    );
  }
}

class AdminOrdersPage extends StatelessWidget {
  const AdminOrdersPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Orders and Payment Management',
      subtitle:
          'Track marketplace orders, payment status, refund requests, and delivery records.',
      owner: 'Your Part',
      icon: Icons.payments_outlined,
      primaryTitle: 'Marketplace Order Queue',
      primaryRows: [
        HistoryRow(
          title: 'ORD-240825-004',
          subtitle: 'Paid - iPhone 13 - packing',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'ORD-240825-005',
          subtitle: 'Payment pending - ThinkPad T480',
          color: AppColors.amber,
        ),
        HistoryRow(
          title: 'Refund request - ORD-240824-009',
          subtitle: 'Admin review required',
          color: AppColors.red,
        ),
      ],
      secondaryTitle: 'Payment and Refund Detail',
      secondaryRows: [
        InfoRow(label: 'Payment gateway', value: 'Secure redirect'),
        InfoRow(label: 'Refund rule', value: 'Admin approval'),
        InfoRow(label: 'Audit trail', value: 'Enabled'),
      ],
    );
  }
}

class AdminRewardsPage extends StatelessWidget {
  const AdminRewardsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Reward Rules and History',
      subtitle:
          'Manage reward points for disposal, collection, and marketplace voucher redemption.',
      owner: 'Shared Module',
      icon: Icons.card_giftcard_outlined,
      color: AppColors.amber,
      primaryTitle: 'Reward Rule Setup',
      primaryRows: [
        HistoryRow(
          title: 'Phone disposal',
          subtitle: '+ 60 points after AI verification',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Laptop home collection',
          subtitle: '+ 120 points after completed pickup',
          color: AppColors.blue,
        ),
        HistoryRow(
          title: 'RM 5 voucher',
          subtitle: 'Redeem with 500 points',
          color: AppColors.amber,
        ),
      ],
      secondaryTitle: 'Reward Transaction History',
      secondaryRows: [
        InfoRow(label: 'Today issued', value: '4,520 points'),
        InfoRow(label: 'Voucher redeemed', value: '31'),
        InfoRow(label: 'Manual adjustment', value: '2 pending'),
      ],
    );
  }
}

class AdminSmartBinsPage extends StatelessWidget {
  const AdminSmartBinsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      maxWidth: 1180,
      children: [
        const AdminHeader(
          title: 'Smart Bin Operations Dashboard',
          subtitle:
              'Monitor IoT fill level, smart bin availability, sensor health, and maintenance tasks.',
          owner: 'Teammate Part',
        ),
        const SizedBox(height: 16),
        ResponsiveTwoColumn(
          left: const SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardHeader(
                  icon: Icons.delete_outline,
                  title: 'Bin Map and Capacity',
                  subtitle: 'Live smart bin location preview',
                  color: AppColors.blue,
                ),
                SizedBox(height: 12),
                SmartBinRealtimeMap(height: 260),
              ],
            ),
          ),
          right: Column(children: const [SmartBinRealtimeList()]),
        ),
      ],
    );
  }
}

class AdminDisposalAiPage extends StatelessWidget {
  const AdminDisposalAiPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Disposal Records and AI Recognition',
      subtitle:
          'Review QR disposal transactions, captured item images, recognition result, and failed cases.',
      owner: 'Teammate Part',
      icon: Icons.memory_outlined,
      color: AppColors.purple,
      primaryTitle: 'Recent Disposal Transactions',
      primaryRows: [
        HistoryRow(
          title: 'DSP-240825-013',
          subtitle: 'Phone battery - accepted - +60 points',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'DSP-240825-014',
          subtitle: 'Cable bundle - manual review',
          color: AppColors.amber,
        ),
        HistoryRow(
          title: 'DSP-240825-015',
          subtitle: 'Non e-waste item detected',
          color: AppColors.red,
        ),
      ],
      secondaryTitle: 'Manual Review Queue',
      secondaryRows: [
        InfoRow(label: 'Failed confidence cases', value: '5'),
        InfoRow(label: 'Reviewer SLA', value: '24 hours'),
        InfoRow(label: 'Evidence required', value: 'Image and bin sensor log'),
      ],
    );
  }
}

class AdminReportsPage extends StatelessWidget {
  const AdminReportsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Report Export Center',
      subtitle:
          'Separate reports by module ownership for supervisor review and FYP documentation.',
      owner: 'Shared Admin',
      icon: Icons.insert_chart_outlined,
      color: AppColors.blue,
      primaryTitle: 'Report Design',
      primaryRows: [
        HistoryRow(
          title: 'Collection Performance Report',
          subtitle: 'Your Part - booking, pickup, final valuation',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Marketplace Sales Report',
          subtitle: 'Your Part - order, payment, inventory',
          color: AppColors.blue,
        ),
        HistoryRow(
          title: 'Smart Bin Utilization Report',
          subtitle: 'Teammate Part - bin fill level and disposal',
          color: AppColors.amber,
        ),
      ],
      secondaryTitle: 'Export History',
      secondaryRows: [
        InfoRow(label: 'PDF export', value: 'Available'),
        InfoRow(label: 'CSV export', value: 'Available'),
        InfoRow(label: 'Scheduled report', value: 'Monthly'),
      ],
    );
  }
}

class AdminNotificationsPage extends StatelessWidget {
  const AdminNotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Notification Composer',
      subtitle:
          'Send targeted messages for booking status, marketplace orders, rewards, and smart bin alerts.',
      owner: 'Shared Module',
      icon: Icons.campaign_outlined,
      primaryTitle: 'Compose Message',
      primaryRows: [
        HistoryRow(
          title: 'Pickup reminder',
          subtitle: 'Send to customers with tomorrow appointment',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Bin nearly full alert',
          subtitle: 'Send to maintenance admin',
          color: AppColors.amber,
        ),
        HistoryRow(
          title: 'Reward approved',
          subtitle: 'Send after disposal verification',
          color: AppColors.blue,
        ),
      ],
      secondaryTitle: 'Delivery Preview',
      secondaryRows: [
        InfoRow(label: 'Push notification', value: 'Enabled'),
        InfoRow(label: 'Email fallback', value: 'Enabled'),
        InfoRow(label: 'Template approval', value: 'Admin required'),
      ],
    );
  }
}

class AdminSecurityPage extends StatelessWidget {
  const AdminSecurityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AdminModulePage(
      title: 'Security and Audit Log',
      subtitle:
          'Control role permissions, authentication policy, access request, and admin action trace.',
      owner: 'Shared Admin',
      icon: Icons.shield_outlined,
      color: AppColors.red,
      primaryTitle: 'Role Permission Matrix',
      primaryRows: [
        HistoryRow(
          title: 'Customer',
          subtitle: 'Manage own booking, order, disposal, rewards',
          color: AppColors.green,
        ),
        HistoryRow(
          title: 'Collector',
          subtitle: 'View assigned pickup and update task status',
          color: AppColors.blue,
        ),
        HistoryRow(
          title: 'Admin',
          subtitle: 'Manage system records and audit actions',
          color: AppColors.amber,
        ),
      ],
      secondaryTitle: 'Recent Admin Actions',
      secondaryRows: [
        InfoRow(label: 'ADM-001', value: 'Updated reward rule'),
        InfoRow(label: 'ADM-002', value: 'Approved refund request'),
        InfoRow(label: 'ADM-003', value: 'Changed collector assignment'),
      ],
    );
  }
}

class AdminModulePage extends StatelessWidget {
  const AdminModulePage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.owner,
    required this.icon,
    required this.primaryTitle,
    required this.primaryRows,
    required this.secondaryTitle,
    required this.secondaryRows,
    this.color = AppColors.green,
  });

  final String title;
  final String subtitle;
  final String owner;
  final IconData icon;
  final String primaryTitle;
  final List<Widget> primaryRows;
  final String secondaryTitle;
  final List<Widget> secondaryRows;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      maxWidth: 1180,
      children: [
        AdminHeader(title: title, subtitle: subtitle, owner: owner),
        const SizedBox(height: 16),
        ResponsiveTwoColumn(
          left: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardHeader(
                  icon: icon,
                  title: primaryTitle,
                  subtitle: owner,
                  color: color,
                ),
                const SizedBox(height: 12),
                ...primaryRows,
              ],
            ),
          ),
          right: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CardHeader(
                  icon: Icons.tune_outlined,
                  title: 'Admin Controls',
                  subtitle: 'Configuration and review detail',
                ),
                const SizedBox(height: 12),
                Text(
                  secondaryTitle,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                ...secondaryRows,
              ],
            ),
          ),
        ),
      ],
    );
  }
}
