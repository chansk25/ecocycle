import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../models/appraisal_data.dart';
import '../../models/marketplace_data.dart';
import '../../services/account_store.dart';
import '../../services/marketplace_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/realtime_sections.dart';
import 'activity_page.dart';
import 'booking_page.dart';
import 'marketplace_page.dart';
import 'profile_page.dart';

class CustomerShell extends StatefulWidget {
  const CustomerShell({
    super.key,
    required this.subsystem,
    this.accountStore,
    this.marketplaceStore,
  });

  final Subsystem subsystem;
  final AccountStore? accountStore;
  final MarketplaceStore? marketplaceStore;

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  int index = 0;
  AppraisalRecord? _quoteForBooking;
  int _quoteRequestVersion = 0;
  String? _marketProductId;
  int _marketRequestVersion = 0;
  late Future<AccountDetails> _account;

  @override
  void initState() {
    super.initState();
    _account = _loadAccount();
  }

  Future<AccountDetails> _loadAccount() => Future.sync(
    () =>
        (widget.accountStore ?? SupabaseAccountStore(Supabase.instance.client))
            .load(),
  );

  void _accountUpdated(AccountDetails details) {
    if (mounted) {
      setState(() {
        _account = Future.value(details);
      });
    }
  }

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
          icon: Icons.storefront_outlined,
          activeIcon: Icons.storefront,
          label: 'Market',
        ),
        EcoNavItem(
          icon: Icons.calendar_month_outlined,
          activeIcon: Icons.calendar_month,
          label: 'Book',
        ),
        EcoNavItem(
          icon: Icons.history_outlined,
          activeIcon: Icons.history,
          label: 'Activity',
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
        CollectionHomePage(
          onNavigate: _setIndex,
          onOpenProduct: _openMarketProduct,
          account: _account,
          marketplaceStore: widget.marketplaceStore,
        ),
        MarketplacePage(
          active: index == 1,
          requestedProductId: _marketProductId,
          requestVersion: _marketRequestVersion,
          store: widget.marketplaceStore,
        ),
        BookingPage(
          active: index == 2,
          accountStore: widget.accountStore,
          requestedQuote: _quoteForBooking,
          requestVersion: _quoteRequestVersion,
          onOpenProfile: () => _setIndex(4),
          onBooked: (_) => _setIndex(3),
        ),
        ActivityPage(active: index == 3, onBook: _startBooking),
        ProfilePage(
          subsystem: widget.subsystem,
          active: index == 4,
          store: widget.accountStore,
          onAccountUpdated: _accountUpdated,
        ),
      ];
    }

    return [
      SmartBinHomePage(onNavigate: _setIndex, account: _account),
      const SmartBinsPage(),
      const DisposePage(),
      const RewardsPage(),
      ProfilePage(
        subsystem: widget.subsystem,
        active: index == 4,
        store: widget.accountStore,
        onAccountUpdated: _accountUpdated,
      ),
    ];
  }

  void _setIndex(int value) {
    setState(() {
      index = value;
      if (value == 0) _account = _loadAccount();
    });
  }

  void _startBooking(AppraisalRecord? quote) {
    setState(() {
      _quoteForBooking = quote;
      _quoteRequestVersion++;
      index = 2;
    });
  }

  void _openMarketProduct(MarketplaceProduct product) {
    setState(() {
      _marketProductId = product.productId;
      _marketRequestVersion++;
      index = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final color = isHomeCollection ? AppColors.green : AppColors.blue;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: index, children: pages),
      ),
      bottomNavigationBar: isHomeCollection
          ? EcoPrimaryBottomNav(
              selectedIndex: index,
              onSelected: _setIndex,
              items: destinations,
            )
          : EcoBottomNav(
              selectedIndex: index,
              onSelected: _setIndex,
              items: destinations,
              activeColor: color,
            ),
    );
  }
}

class _HomeProfileButton extends StatelessWidget {
  const _HomeProfileButton({required this.account, required this.onTap});

  final Future<AccountDetails> account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountDetails>(
    future: account,
    builder: (context, snapshot) {
      final details = snapshot.data;
      return Tooltip(
        message: 'Open profile',
        child: AccountAvatar(
          name: details?.user.fullName ?? '',
          imageUrl: details?.avatarUrl,
          size: 44,
          onTap: onTap,
        ),
      );
    },
  );
}

class CollectionHomePage extends StatelessWidget {
  const CollectionHomePage({
    super.key,
    required this.onNavigate,
    required this.account,
    this.onOpenProduct,
    this.marketplaceStore,
  });

  final ValueChanged<int> onNavigate;
  final Future<AccountDetails> account;
  final ValueChanged<MarketplaceProduct>? onOpenProduct;
  final MarketplaceStore? marketplaceStore;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        ScreenTitle(
          title: 'EcoCycle',
          subtitle: 'Home collection and marketplace',
          trailing: _HomeProfileButton(
            account: account,
            onTap: () => onNavigate(4),
          ),
        ),
        ModuleHero(
          title: 'Sell your device\nfrom home',
          subtitle: 'Get an indicative buyback price, then request collection.',
          icon: Icons.calendar_month_outlined,
          color: AppColors.green,
          badge: 'Home collection',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => onNavigate(2),
          icon: const Icon(Icons.calendar_month_outlined),
          label: const Text('Book a home pickup'),
        ),
        const SizedBox(height: 18),
        ShortcutStrip(
          items: [
            ActionData(
              title: 'Book',
              subtitle: 'Pickup',
              icon: Icons.calendar_month_outlined,
              color: AppColors.green,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'Market',
              subtitle: 'Store',
              icon: Icons.shopping_bag_outlined,
              color: AppColors.purple,
              onTap: () => onNavigate(1),
            ),
            ActionData(
              title: 'Activity',
              subtitle: 'History',
              icon: Icons.history_outlined,
              color: AppColors.blue,
              onTap: () => onNavigate(3),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SectionTitle(
          title: 'Certified Refurbished Picks',
          action: TextButton(
            onPressed: () => onNavigate(1),
            child: const Text('View all'),
          ),
        ),
        const SizedBox(height: 10),
        MarketplacePreview(
          store: marketplaceStore,
          onOpen: onOpenProduct ?? (_) => onNavigate(1),
        ),
      ],
    );
  }
}

class SmartBinHomePage extends StatelessWidget {
  const SmartBinHomePage({
    super.key,
    required this.onNavigate,
    required this.account,
  });

  final ValueChanged<int> onNavigate;
  final Future<AccountDetails> account;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        ScreenTitle(
          title: 'EcoCycle Bin',
          subtitle: 'Smart bins and rewards',
          trailing: _HomeProfileButton(
            account: account,
            onTap: () => onNavigate(4),
          ),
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
