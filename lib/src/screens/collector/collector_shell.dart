import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../data/mock_data.dart';
import '../../models/app_models.dart';
import '../../services/eco_repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/eco_map.dart';

class CollectorShell extends StatefulWidget {
  const CollectorShell({super.key});

  @override
  State<CollectorShell> createState() => _CollectorShellState();
}

class _CollectorShellState extends State<CollectorShell> {
  int index = 0;

  static const pages = [
    CollectorTasksPage(),
    CollectorRoutePage(),
    CollectorScanPage(),
    CollectorHistoryPage(),
    CollectorProfilePage(),
  ];

  static const navItems = [
    EcoNavItem(
      icon: Icons.task_alt_outlined,
      activeIcon: Icons.task_alt,
      label: 'Tasks',
    ),
    EcoNavItem(icon: Icons.map_outlined, activeIcon: Icons.map, label: 'Map'),
    EcoNavItem(
      icon: Icons.qr_code_scanner_outlined,
      activeIcon: Icons.qr_code_scanner,
      label: 'Scan',
    ),
    EcoNavItem(
      icon: Icons.history_outlined,
      activeIcon: Icons.history,
      label: 'History',
    ),
    EcoNavItem(
      icon: Icons.person_outline,
      activeIcon: Icons.person,
      label: 'Me',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: index, children: pages),
      ),
      bottomNavigationBar: EcoBottomNav(
        selectedIndex: index,
        onSelected: (value) => setState(() => index = value),
        items: navItems,
      ),
    );
  }
}

class CollectorTasksPage extends StatelessWidget {
  const CollectorTasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: "Today's Pickups",
          subtitle: 'Route A - Segamat Area',
          trailing: StatusBadge('6 jobs', color: AppColors.muted),
        ),
        const SizedBox(height: 22),
        const CollectorTaskCard(
          code: '#EC-1042',
          item: 'iPhone 12',
          address: 'Jalan Sia Her Yam',
          quote: 'RM 870',
          time: '2-4 PM',
          progress: 0.50,
        ),
        const SizedBox(height: 18),
        const CollectorTaskCard(
          code: '#EC-1048',
          item: 'iPad Air 4',
          address: 'Taman Yayasan',
          quote: 'RM 1,080',
          time: '4-6 PM',
          progress: 0.25,
        ),
        const SizedBox(height: 28),
        FilledButton(onPressed: () {}, child: const Text('Optimize Route')),
      ],
    );
  }
}

class CollectorRoutePage extends StatelessWidget {
  const CollectorRoutePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppPage(
      children: [
        ScreenTitle(
          title: 'Task Detail',
          subtitle: 'Appointment #EC-1042',
          trailing: StatusBadge('En route', color: AppColors.blue),
        ),
        SizedBox(height: 18),
        SurfaceCard(
          padding: EdgeInsets.all(14),
          child: EcoMap(
            center: MockData.segamatCenter,
            pins: MockData.pickupPins,
            route: MockData.pickupRoute,
            height: 230,
          ),
        ),
        SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _CollectorMiniStat(value: '4.2 km', label: 'To customer'),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _CollectorMiniStat(value: '18 min', label: 'ETA shared'),
            ),
          ],
        ),
        SizedBox(height: 16),
        SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Customer',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Verified', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Name', value: 'Chan S.'),
              InfoRow(label: 'Device', value: 'iPhone 12 128GB'),
              InfoRow(label: 'Action', value: 'Call / Message'),
            ],
          ),
        ),
      ],
    );
  }
}

class CollectorScanPage extends StatelessWidget {
  const CollectorScanPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'Pickup Verification',
          subtitle: 'Confirm customer before handover',
          trailing: StatusBadge('OTP', color: AppColors.muted),
        ),
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          height: 150,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: AppColors.green.withValues(alpha: 0.35),
              width: 1.5,
            ),
          ),
          child: const Center(
            child: Text(
              'Scan QR / Enter OTP',
              style: TextStyle(
                color: AppColors.green,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Checklist',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Required', color: AppColors.amber),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Customer OTP matched', value: 'Yes'),
              InfoRow(label: 'Device serial recorded', value: 'Pending'),
              InfoRow(label: 'Photos uploaded', value: 'Pending'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Condition Check',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  StatusBadge('No crack', color: AppColors.green),
                  StatusBadge('Minor scratch', color: AppColors.muted),
                  StatusBadge('Camera OK', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Original estimate', value: 'RM 870'),
              InfoRow(label: 'Final accepted value', value: 'RM 850'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.check),
          label: const Text('Complete Pickup & Upload Proof'),
        ),
      ],
    );
  }
}

class CollectorHistoryPage extends StatelessWidget {
  const CollectorHistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppPage(
      children: [
        ScreenTitle(
          title: 'Pickup History',
          subtitle: 'Completed, failed, and disputed pickup records',
          trailing: StatusBadge('This Week', color: AppColors.muted),
        ),
        SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: _CollectorMiniStat(value: '18', label: 'Completed'),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _CollectorMiniStat(value: '2', label: 'Exceptions'),
            ),
          ],
        ),
        SizedBox(height: 16),
        _HistoryCard(
          code: '#EC-1042 - Chan S.',
          status: 'Completed',
          device: 'iPhone 12',
          value: 'RM 850',
          proof: 'Receipt + photos',
          color: AppColors.green,
        ),
        SizedBox(height: 12),
        _HistoryCard(
          code: '#EC-1039 - Ravi K.',
          status: 'Paid',
          device: 'Galaxy Tab',
          value: 'RM 620',
          proof: 'Refurbish queue',
          color: AppColors.blue,
        ),
        SizedBox(height: 12),
        _HistoryCard(
          code: '#EC-1035 - Nora A.',
          status: 'Exception',
          device: 'Laptop',
          value: 'Pending',
          proof: 'Customer not home',
          color: AppColors.amber,
        ),
      ],
    );
  }
}

class CollectorProfilePage extends StatelessWidget {
  const CollectorProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'Collector Profile',
          subtitle: 'Shift summary, hub assignment, and support',
          trailing: StatusBadge('On Shift', color: AppColors.green),
        ),
        const SizedBox(height: 18),
        const _CollectorProfileBanner(),
        const SizedBox(height: 14),
        const Row(
          children: [
            Expanded(
              child: _CollectorMiniStat(value: '6', label: 'Jobs today'),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _CollectorMiniStat(value: '92%', label: 'Proof quality'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Shift Details',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              SizedBox(height: 12),
              InfoRow(label: 'Vehicle', value: 'Van EC-22'),
              InfoRow(label: 'Supervisor', value: 'Admin Lee'),
              InfoRow(label: 'Support channel', value: 'Dispatch chat'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.description_outlined),
          label: const Text('End Shift Report'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _logout(context),
          icon: const Icon(Icons.logout),
          label: const Text('Log out'),
        ),
      ],
    );
  }

  static Future<void> _logout(BuildContext context) async {
    await EcoRepository.instance.signOut();
    if (!context.mounted) return;
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
  }
}

class CollectorTaskCard extends StatelessWidget {
  const CollectorTaskCard({
    super.key,
    required this.code,
    required this.item,
    required this.address,
    required this.quote,
    required this.time,
    required this.progress,
  });

  final String code;
  final String item;
  final String address;
  final String quote;
  final String time;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$code - $item',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              StatusBadge(time, color: AppColors.amber),
            ],
          ),
          const SizedBox(height: 16),
          _SegmentedProgress(value: progress),
          const Divider(height: 24, color: AppColors.line),
          InfoRow(label: 'Address', value: address),
          InfoRow(label: 'Quote', value: quote),
        ],
      ),
    );
  }
}

class _SegmentedProgress extends StatelessWidget {
  const _SegmentedProgress({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final activeSegments = (value * 4).ceil().clamp(1, 4);
    return Row(
      children: List.generate(
        4,
        (index) => Expanded(
          child: Container(
            height: 8,
            margin: EdgeInsets.only(right: index == 3 ? 0 : 8),
            decoration: BoxDecoration(
              color: index < activeSegments
                  ? AppColors.green
                  : const Color(0xFFE2EBE9),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }
}

class _CollectorMiniStat extends StatelessWidget {
  const _CollectorMiniStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.code,
    required this.status,
    required this.device,
    required this.value,
    required this.proof,
    required this.color,
  });

  final String code;
  final String status;
  final String device;
  final String value;
  final String proof;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
        boxShadow: [
          BoxShadow(
            color: AppColors.ink.withValues(alpha: 0.05),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(
              width: 4,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(8),
                  bottomLeft: Radius.circular(8),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            code,
                            style: const TextStyle(
                              color: AppColors.ink,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        StatusBadge(status, color: color),
                      ],
                    ),
                    const Divider(height: 22, color: AppColors.line),
                    InfoRow(label: 'Device', value: device),
                    InfoRow(label: 'Final value', value: value),
                    InfoRow(label: 'Proof', value: proof),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectorProfileBanner extends StatelessWidget {
  const _CollectorProfileBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.green2,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: AppColors.green.withValues(alpha: 0.18),
            blurRadius: 22,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: const Row(
        children: [
          CircleAvatar(
            radius: 25,
            backgroundColor: Color(0x55FFFFFF),
            child: Text(
              'AH',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Amir H.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Collector ID COL-008 - Route A',
                  style: TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
