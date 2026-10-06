import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../data/mock_data.dart';
import '../../models/app_models.dart';
import '../../services/eco_repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/realtime_sections.dart';

class CustomerShell extends StatefulWidget {
  const CustomerShell({super.key, required this.subsystem});

  final Subsystem subsystem;

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  int index = 0;

  bool get isHomeCollection => widget.subsystem == Subsystem.homeCollection;

  List<EcoNavItem> get destinations {
    if (isHomeCollection) {
      return const [
        EcoNavItem(
          icon: Icons.home_outlined,
          activeIcon: Icons.home,
          label: 'Home',
        ),
        EcoNavItem(
          icon: Icons.calculate_outlined,
          activeIcon: Icons.calculate,
          label: 'Appraise',
        ),
        EcoNavItem(
          icon: Icons.calendar_month_outlined,
          activeIcon: Icons.calendar_month,
          label: 'Book',
        ),
        EcoNavItem(
          icon: Icons.storefront_outlined,
          activeIcon: Icons.storefront,
          label: 'Market',
        ),
        EcoNavItem(
          icon: Icons.person_outline,
          activeIcon: Icons.person,
          label: 'Me',
        ),
      ];
    }

    return const [
      EcoNavItem(
        icon: Icons.home_outlined,
        activeIcon: Icons.home,
        label: 'Home',
      ),
      EcoNavItem(
        icon: Icons.map_outlined,
        activeIcon: Icons.map,
        label: 'Bins',
      ),
      EcoNavItem(
        icon: Icons.qr_code_scanner_outlined,
        activeIcon: Icons.qr_code_scanner,
        label: 'Dispose',
      ),
      EcoNavItem(
        icon: Icons.card_giftcard_outlined,
        activeIcon: Icons.card_giftcard,
        label: 'Rewards',
      ),
      EcoNavItem(
        icon: Icons.person_outline,
        activeIcon: Icons.person,
        label: 'Me',
      ),
    ];
  }

  List<Widget> get pages {
    if (isHomeCollection) {
      return [
        CollectionHomePage(onNavigate: _setIndex),
        const AppraisalPage(),
        const BookingPage(),
        const MarketplacePage(),
        ProfilePage(subsystem: widget.subsystem),
      ];
    }

    return [
      SmartBinHomePage(onNavigate: _setIndex),
      const SmartBinsPage(),
      const DisposePage(),
      const RewardsPage(),
      ProfilePage(subsystem: widget.subsystem),
    ];
  }

  void _setIndex(int value) {
    setState(() => index = value);
  }

  @override
  Widget build(BuildContext context) {
    final color = isHomeCollection ? AppColors.green : AppColors.blue;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: index, children: pages),
      ),
      bottomNavigationBar: EcoBottomNav(
        selectedIndex: index,
        onSelected: _setIndex,
        items: destinations,
        activeColor: color,
      ),
    );
  }
}

class CollectionHomePage extends StatelessWidget {
  const CollectionHomePage({super.key, required this.onNavigate});

  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'EcoCycle',
          subtitle: '',
          trailing: StatusBadge('Segamat', color: AppColors.green),
        ),
        const SearchPill(
          text: 'Search iPhone, iPad, MacBook, refurbished devices',
        ),
        const SizedBox(height: 14),
        ModuleHero(
          title: 'Smart Appraisal,\nHome Pickup',
          subtitle: 'View a transparent quote before choosing a pickup slot.',
          icon: Icons.calculate_outlined,
          color: AppColors.green,
          badge: 'Your Part',
        ),
        const SizedBox(height: 18),
        ShortcutStrip(
          items: [
            ActionData(
              title: 'Appraisal',
              subtitle: 'Quote',
              icon: Icons.calculate_outlined,
              color: AppColors.green,
              onTap: () => onNavigate(1),
            ),
            ActionData(
              title: 'Booking',
              subtitle: 'Pickup',
              icon: Icons.calendar_month_outlined,
              color: AppColors.amber,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'Tracking',
              subtitle: 'Route',
              icon: Icons.local_shipping_outlined,
              color: AppColors.blue,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'Market',
              subtitle: 'Store',
              icon: Icons.shopping_bag_outlined,
              color: AppColors.purple,
              onTap: () => onNavigate(3),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'In Progress',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('ETA 18 min', color: AppColors.blue),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Appointment #EC-1042', value: 'iPhone 12'),
              InfoRow(label: 'Collector', value: 'Amir H.'),
              InfoRow(label: 'Estimated value', value: 'RM 820'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionTitle(
          title: 'Certified Refurbished Picks',
          action: Text(
            'View All',
            style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w900),
          ),
        ),
        const SizedBox(height: 10),
        const _ProductGrid(limit: 2),
      ],
    );
  }
}

class AppraisalPage extends StatelessWidget {
  const AppraisalPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'AI Device\nAppraisal',
          subtitle: 'Rule-Based AI Decision Engine',
          trailing: StatusBadge('Step 2/4', color: AppColors.muted),
        ),
        const SizedBox(height: 22),
        const _ChoiceCard(
          title: 'Device Type',
          choices: ['Smartphone', 'Tablet'],
          selected: ['Smartphone'],
        ),
        const SizedBox(height: 18),
        const _ValuePanel(
          title: 'Brand & Model',
          value: 'Apple iPhone 12 128GB',
        ),
        const SizedBox(height: 18),
        const _ChoiceCard(
          title: 'Physical Condition',
          choices: ['Like New', 'Good', 'Cracked'],
          selected: ['Good'],
        ),
        const SizedBox(height: 18),
        const _ChoiceCard(
          title: 'Functional Status',
          choices: ['Power On', 'Face ID OK', 'Battery Weak'],
          selected: ['Power On', 'Face ID OK'],
        ),
        const SizedBox(height: 18),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Estimated Value',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Transparent', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Base price', value: 'RM 1,050'),
              InfoRow(label: 'Battery adjustment', value: '- RM 120'),
              InfoRow(label: 'Screen condition', value: '- RM 60'),
              InfoRow(label: 'App estimate', value: 'RM 870'),
            ],
          ),
        ),
      ],
    );
  }
}

class BookingPage extends StatelessWidget {
  const BookingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'Book Home Pickup',
          subtitle: 'Choose address, date, and time slot',
          trailing: StatusBadge('RM 870', color: AppColors.muted),
        ),
        const SizedBox(height: 22),
        const _ValuePanel(
          title: 'Pickup Address',
          value: 'No. 18, Jalan Sia Her Yam',
        ),
        const SizedBox(height: 16),
        const Row(
          children: [
            Expanded(
              child: _ValuePanel(title: 'Date', value: '21 Aug'),
            ),
            SizedBox(width: 16),
            Expanded(
              child: _ValuePanel(title: 'Slot', value: '2-4 PM'),
            ),
          ],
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
                      'Booking Summary',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Pending', color: AppColors.amber),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Device', value: 'iPhone 12'),
              InfoRow(label: 'Quote valid until', value: '23 Aug'),
              InfoRow(label: 'Payment method', value: 'Bank Transfer'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const CreateBookingButton(label: 'Confirm Booking', icon: Icons.check),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: () {}, child: const Text('Save as Draft')),
        const SizedBox(height: 18),
        const BookingRealtimePanel(),
      ],
    );
  }
}

class MarketplacePage extends StatelessWidget {
  const MarketplacePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: const [
        ScreenTitle(
          title: 'Refurbished Market',
          subtitle: '',
          trailing: SoftIcon(
            icon: Icons.shopping_cart_outlined,
            color: AppColors.green,
            size: 50,
          ),
        ),
        SearchPill(
          text: 'Search certified refurbished phone / tablet',
          icon: Icons.search,
        ),
        SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            StatusBadge('Recommended', color: AppColors.green),
            StatusBadge('Apple', color: AppColors.muted),
            StatusBadge('Android', color: AppColors.muted),
            StatusBadge('Tablet', color: AppColors.muted),
          ],
        ),
        SizedBox(height: 18),
        _ProductGrid(),
      ],
    );
  }
}

class SmartBinHomePage extends StatelessWidget {
  const SmartBinHomePage({super.key, required this.onNavigate});

  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        const ScreenTitle(
          title: 'EcoCycle Bin',
          subtitle: '',
          trailing: StatusBadge('Teammate', color: AppColors.muted),
        ),
        const SearchPill(
          text: 'Search Smart Bin, cable, charger, mouse',
          icon: Icons.search,
        ),
        const SizedBox(height: 14),
        ModuleHero(
          title: 'Dispose Low-Value\nE-Waste',
          subtitle: 'Find Smart Bins, scan QR, earn reward points.',
          icon: Icons.delete_outline,
          color: AppColors.blue,
          badge: 'Teammate',
        ),
        const SizedBox(height: 18),
        ShortcutStrip(
          items: [
            ActionData(
              title: 'Bin Map',
              subtitle: 'Nearby',
              icon: Icons.map_outlined,
              color: AppColors.green,
              onTap: () => onNavigate(1),
            ),
            ActionData(
              title: 'QR Code',
              subtitle: 'Session',
              icon: Icons.qr_code_scanner_outlined,
              color: AppColors.amber,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'AI Result',
              subtitle: 'Recognise',
              icon: Icons.sync_alt,
              color: AppColors.blue,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'Rewards',
              subtitle: 'Points',
              icon: Icons.card_giftcard_outlined,
              color: AppColors.purple,
              onTap: () => onNavigate(3),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nearest Smart Bin',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Available', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Segamat Community Hall', value: '0.8 km'),
              InfoRow(label: 'Fill level', value: '56%'),
              SizedBox(height: 6),
              _FillMeter(value: 0.56),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Supported Items',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    '6 categories',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  StatusBadge('USB Cable', color: AppColors.green),
                  StatusBadge('Charger', color: AppColors.green),
                  StatusBadge('Mouse', color: AppColors.green),
                  StatusBadge('Earphone', color: AppColors.muted),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SmartBinsPage extends StatelessWidget {
  const SmartBinsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: const [
        ScreenTitle(
          title: 'Smart Bin Map',
          subtitle: 'Find nearby disposal points before travelling',
          trailing: StatusBadge('OpenStreetMap', color: AppColors.blue),
        ),
        SizedBox(height: 18),
        SmartBinRealtimeMap(height: 260),
        SizedBox(height: 16),
        SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _MiniStat(value: '3', label: 'Nearby bins'),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: _MiniStat(value: '0.8 km', label: 'Nearest'),
                  ),
                ],
              ),
              SizedBox(height: 14),
              Divider(height: 1, color: AppColors.line),
              SizedBox(height: 12),
              InfoRow(label: 'Available', value: '0-70%'),
              InfoRow(label: 'Near Full', value: '70-90%'),
              InfoRow(label: 'Full', value: '90-100%'),
            ],
          ),
        ),
        SizedBox(height: 16),
        SmartBinRealtimeList(),
      ],
    );
  }
}

class DisposePage extends StatelessWidget {
  const DisposePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: const [
        ScreenTitle(
          title: 'Disposal QR',
          subtitle: 'Show this QR code to the Smart Bin scanner',
          trailing: StatusBadge('Valid 02:00', color: AppColors.green),
        ),
        SizedBox(height: 18),
        SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: Column(
            children: [
              Center(child: QrPreview()),
              SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Disposal Session',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Waiting', color: AppColors.amber),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'User ID', value: 'USR-10215'),
              InfoRow(label: 'Selected bin', value: 'SB-018'),
              InfoRow(label: 'Session type', value: 'QR Verification'),
            ],
          ),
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
                      'AI Recognition Result',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Recognised', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: AppColors.line),
              InfoRow(label: 'Detected Item', value: 'USB Cable'),
              InfoRow(label: 'Confidence', value: '94%'),
              InfoRow(label: 'Reward points', value: '+20 pts'),
              InfoRow(label: 'Record status', value: 'Saved'),
            ],
          ),
        ),
      ],
    );
  }
}

class RewardsPage extends StatelessWidget {
  const RewardsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: const [
        ScreenTitle(
          title: 'Reward Wallet',
          subtitle: 'Earn points from successful Smart Bin disposal',
          trailing: StatusBadge('1,860 pts', color: AppColors.muted),
        ),
        SizedBox(height: 18),
        _ProfileBanner(
          initials: 'GJ',
          title: 'Goh Jia Zhe',
          subtitle: 'Smart Bin recycler - Level Silver',
        ),
        SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _MiniStat(value: '12', label: 'Disposals'),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _MiniStat(value: '1,860', label: 'Total points'),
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
                      'Reward History',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    'View All',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12),
              InfoRow(label: 'USB Cable - SB-018', value: '+20'),
              InfoRow(label: 'Phone Charger - SB-011', value: '+35'),
              InfoRow(label: 'Computer Mouse - SB-018', value: '+30'),
            ],
          ),
        ),
        SizedBox(height: 16),
        VoucherCard(title: 'RM 5 Marketplace Voucher', points: '500 pts'),
      ],
    );
  }
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.subsystem});

  final Subsystem subsystem;

  @override
  Widget build(BuildContext context) {
    final current = subsystem == Subsystem.homeCollection
        ? 'EcoCycle member - 1,240 points'
        : 'Smart Bin recycler - 1,860 points';

    return AppPage(
      children: [
        const ScreenTitle(
          title: 'Profile',
          subtitle: 'Account, rewards, orders, and saved addresses',
          trailing: SoftIcon(
            icon: Icons.qr_code_scanner_outlined,
            color: AppColors.green,
            size: 42,
          ),
        ),
        const SizedBox(height: 16),
        _ProfileBanner(
          initials: 'CS',
          title: 'Chan Soon Kit',
          subtitle: current,
        ),
        const SizedBox(height: 16),
        ShortcutStrip(
          items: [
            ActionData(
              title: 'Rewards',
              subtitle: '',
              icon: Icons.card_giftcard_outlined,
              color: AppColors.green,
              onTap: () {},
            ),
            ActionData(
              title: 'Orders',
              subtitle: '',
              icon: Icons.inventory_2_outlined,
              color: AppColors.amber,
              onTap: () {},
            ),
            ActionData(
              title: 'Bookings',
              subtitle: '',
              icon: Icons.calendar_month_outlined,
              color: AppColors.blue,
              onTap: () {},
            ),
            ActionData(
              title: 'Settings',
              subtitle: '',
              icon: Icons.tune_outlined,
              color: AppColors.purple,
              onTap: () {},
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Recent Activity',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    'View All',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12),
              InfoRow(label: 'Pickup completed', value: 'iPhone 12'),
              InfoRow(label: 'Order shipping', value: 'iPhone 13'),
              InfoRow(label: 'Voucher redeemed', value: 'RM 5 off'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(
            context,
          ).pushNamedAndRemoveUntil(AppRoutes.subsystem, (_) => false),
          icon: const Icon(Icons.swap_horiz),
          label: const Text('Switch subsystem'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            await EcoRepository.instance.signOut();
            if (!context.mounted) return;
            Navigator.of(
              context,
            ).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
          },
          icon: const Icon(Icons.logout),
          label: const Text('Log out'),
        ),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.title,
    required this.choices,
    required this.selected,
  });

  final String title;
  final List<String> choices;
  final List<String> selected;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: choices
                .map(
                  (choice) => StatusBadge(
                    choice,
                    color: selected.contains(choice)
                        ? AppColors.green
                        : AppColors.muted,
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}

class _ValuePanel extends StatelessWidget {
  const _ValuePanel({required this.title, required this.value});

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 18,
              height: 1.15,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _FillMeter extends StatelessWidget {
  const _FillMeter({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 12,
        child: LinearProgressIndicator(
          value: value,
          backgroundColor: const Color(0xFFE5EFEC),
          valueColor: const AlwaysStoppedAnimation<Color>(AppColors.green),
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label});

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

class _ProductGrid extends StatelessWidget {
  const _ProductGrid({this.limit});

  final int? limit;

  @override
  Widget build(BuildContext context) {
    final products = limit == null
        ? MockData.products
        : MockData.products.take(limit!).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final width = (constraints.maxWidth - gap) / 2;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: products
              .map(
                (product) => SizedBox(
                  width: width,
                  child: ProductTile(data: product),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class _ProfileBanner extends StatelessWidget {
  const _ProfileBanner({
    required this.initials,
    required this.title,
    required this.subtitle,
  });

  final String initials;
  final String title;
  final String subtitle;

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
      child: Row(
        children: [
          CircleAvatar(
            radius: 25,
            backgroundColor: Colors.white.withValues(alpha: 0.22),
            child: Text(
              initials,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
