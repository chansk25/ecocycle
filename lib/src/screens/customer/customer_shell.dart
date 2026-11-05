import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../models/appraisal_data.dart';
import '../../models/marketplace_data.dart';
import '../../services/account_store.dart';
import '../../services/marketplace_store.dart';
import '../../services/notification_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import '../../widgets/realtime_sections.dart';
import '../shared/notification_center.dart';
import 'activity_page.dart';
import 'booking_page.dart';
import 'marketplace_page.dart';
import 'profile_page.dart';
import '../../services/eco_repository.dart';

class CustomerShell extends StatefulWidget {
  const CustomerShell({
    super.key,
    required this.subsystem,
    this.accountStore,
    this.marketplaceStore,
    this.notificationStore,
  });

  final Subsystem subsystem;
  final AccountStore? accountStore;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  int index = 0;
  AppraisalRecord? _quoteForBooking;
  int _quoteRequestVersion = 0;
  String? _marketProductId;
  int _marketRequestVersion = 0;
  int _homeVisits = 0;
  late Future<AccountDetails> _account;
  final _marketNavigator = GlobalKey<NavigatorState>();
  bool _marketHandlesBack = false;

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
          icon: AppIcons.home,
          activeIcon: AppIcons.homeSolid,
          label: 'Home',
        ),
        EcoNavItem(
          icon: AppIcons.store,
          activeIcon: AppIcons.storeSolid,
          label: 'Market',
        ),
        EcoNavItem(
          icon: AppIcons.calendar,
          activeIcon: AppIcons.calendarSolid,
          label: 'Book',
        ),
        EcoNavItem(
          icon: AppIcons.history,
          activeIcon: AppIcons.history,
          label: 'Activity',
        ),
        EcoNavItem(
          icon: AppIcons.user,
          activeIcon: AppIcons.userSolid,
          label: 'Me',
        ),
      ];
    }

    return const [
      EcoNavItem(
        icon: AppIcons.home,
        activeIcon: AppIcons.homeSolid,
        label: 'Home',
      ),
      EcoNavItem(
        icon: AppIcons.map,
        activeIcon: AppIcons.mapSolid,
        label: 'Bins',
      ),
      EcoNavItem(
        icon: AppIcons.qrScan,
        activeIcon: AppIcons.qrScan,
        label: 'Dispose',
      ),
      EcoNavItem(
        icon: AppIcons.gift,
        activeIcon: AppIcons.giftSolid,
        label: 'Rewards',
      ),
      EcoNavItem(
        icon: AppIcons.user,
        activeIcon: AppIcons.userSolid,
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
          notificationStore: widget.notificationStore,
          refreshKey: _homeVisits,
        ),
        NotificationListener<NavigationNotification>(
          onNotification: (notification) {
            // This value is read only when Back is pressed. Rebuilding the
            // Navigator here can dispatch more navigation notifications and
            // keep frames scheduled while an inner PopScope blocks popping.
            _marketHandlesBack = notification.canHandlePop;
            return true;
          },
          child: Navigator(
            key: _marketNavigator,
            pages: [
              MaterialPage<void>(
                child: MarketplacePage(
                  active: index == 1,
                  requestedProductId: _marketProductId,
                  requestVersion: _marketRequestVersion,
                  store: widget.marketplaceStore,
                ),
              ),
            ],
            onDidRemovePage: (_) {},
          ),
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
          marketplaceStore: widget.marketplaceStore,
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
        marketplaceStore: widget.marketplaceStore,
      ),
    ];
  }

  void _setIndex(int value) {
    setState(() {
      index = value;
      if (value == 0) {
        _account = _loadAccount();
        _homeVisits++;
      }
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

  void _chooseService() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.maybePop();
    } else {
      // Also support a shell opened directly, without a selector underneath.
      navigator.pushNamedAndRemoveUntil(AppRoutes.subsystem, (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = isHomeCollection ? AppColors.green : AppColors.blue;

    return PopScope<void>(
      canPop: index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (index == 1 && _marketHandlesBack) {
          // Give details/cart/orders their own back action before leaving Market.
          _marketNavigator.currentState?.maybePop();
        } else if (index != 0) {
          _setIndex(0);
        }
      },
      child: Scaffold(
        appBar: index == 0
            ? AppBar(
                leading: IconButton(
                  tooltip: 'Choose service',
                  onPressed: _chooseService,
                  icon: const Icon(AppIcons.arrowLeft),
                ),
                title: const Text('Choose service'),
                actions: const [ThemeToggleButton()],
              )
            : null,
        body: SafeArea(
          bottom: false,
          child: TabSwitchTransition(
            index: index,
            child: IndexedStack(index: index, children: pages),
          ),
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
    this.notificationStore,
    this.refreshKey = 0,
  });

  final ValueChanged<int> onNavigate;
  final Future<AccountDetails> account;
  final ValueChanged<MarketplaceProduct>? onOpenProduct;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;
  final int refreshKey;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
        ScreenTitle(
          title: 'EcoCycle',
          subtitle: 'Home collection and marketplace',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NotificationBell(store: notificationStore),
              const SizedBox(width: 4),
              _HomeProfileButton(account: account, onTap: () => onNavigate(4)),
            ],
          ),
        ),
        const ModuleHero(
          title: 'Sell your device\nfrom home',
          subtitle: 'Get an indicative buyback price, then request collection.',
          icon: AppIcons.truck,
          color: AppColors.green,
          badge: 'Home collection',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => onNavigate(2),
          icon: const Icon(AppIcons.quote),
          label: const Text('Estimate & book pickup'),
        ),
        const SizedBox(height: 20),
        const SectionTitle(title: 'How it works'),
        const SizedBox(height: 10),
        const _HowItWorks(),
        const SizedBox(height: 22),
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
          refreshKey: refreshKey,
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
          icon: AppIcons.search,
        ),
        const SizedBox(height: 14),
        const ModuleHero(
          title: 'Dispose Low-Value\nE-Waste',
          subtitle: 'Find Smart Bins, scan QR, earn reward points.',
          icon: AppIcons.recycle,
          color: AppColors.blue,
          badge: 'Smart Bin rewards',
        ),
        const SizedBox(height: 18),
        ShortcutStrip(
          items: [
            ActionData(
              title: 'Bin Map',
              subtitle: 'Nearby',
              icon: AppIcons.map,
              color: AppColors.green,
              onTap: () => onNavigate(1),
            ),
            ActionData(
              title: 'QR Code',
              subtitle: 'Session',
              icon: AppIcons.qrScan,
              color: AppColors.amber,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'AI Result',
              subtitle: 'Recognise',
              icon: AppIcons.transfer,
              color: AppColors.blue,
              onTap: () => onNavigate(2),
            ),
            ActionData(
              title: 'Rewards',
              subtitle: 'Points',
              icon: AppIcons.gift,
              color: AppColors.purple,
              onTap: () => onNavigate(3),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nearest Smart Bin',
                      style: TextStyle(
                        color: context.colors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Available', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: context.colors.line),
              InfoRow(label: 'Segamat Community Hall', value: '0.8 km'),
              InfoRow(label: 'Fill level', value: '56%'),
              SizedBox(height: 6),
              FillMeter(value: 0.56, height: 12),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SurfaceCard(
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
                        color: context.colors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    '6 categories',
                    style: TextStyle(
                      color: context.colors.ink,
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
                  StatusBadge('Earphone', color: context.colors.muted),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}


class _LiveBinStats extends StatefulWidget {
  const _LiveBinStats();

  @override
  State<_LiveBinStats> createState() => _LiveBinStatsState();
}

class _LiveBinStatsState extends State<_LiveBinStats> {
  late final Stream<List<SmartBinRecord>> _bins =
  EcoRepository.instance.smartBinsStream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        final bins = snapshot.data ?? <SmartBinRecord>[];

        final available = bins.where((bin) =>
        bin.status == 'normal' ||
            bin.status == 'almost_full'
        ).length;

        final countText = snapshot.hasError
            ? '—'
            : snapshot.hasData
            ? '${bins.length}'
            : '…';

        final availableText = snapshot.hasError
            ? '—'
            : snapshot.hasData
            ? '$available'
            : '…';

        return Row(
          children: [
            Expanded(
              child: _MiniStat(
                value: countText,
                label: 'Registered bins',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MiniStat(
                value: availableText,
                label: 'Available bins',
              ),
            ),
          ],
        );
      },
    );
  }
}

class SmartBinsPage extends StatelessWidget {
  const SmartBinsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      children: [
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
              const _LiveBinStats(),
              SizedBox(height: 14),
              Divider(height: 1, color: context.colors.line),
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
      children: [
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
                        color: context.colors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Waiting', color: AppColors.amber),
                ],
              ),
              Divider(height: 24, color: context.colors.line),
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
                        color: context.colors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  StatusBadge('Recognised', color: AppColors.green),
                ],
              ),
              Divider(height: 24, color: context.colors.line),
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
      children: [
        ScreenTitle(
          title: 'Reward Wallet',
          subtitle: 'Earn points from successful Smart Bin disposal',
          trailing: StatusBadge('1,860 pts', color: context.colors.muted),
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
                        color: context.colors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    'View All',
                    style: TextStyle(
                      color: context.colors.ink,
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

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  static const _steps = [
    (AppIcons.quote, 'Estimate', 'Answer a few questions'),
    (AppIcons.truck, 'Pickup', 'Pick a date and slot'),
    (AppIcons.wallet, 'Final offer', 'Confirm after inspection'),
  ];

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _steps.length; i++) ...[
            if (i > 0)
              Padding(
                padding: EdgeInsets.only(top: 14),
                child: Icon(
                  AppIcons.chevronRight,
                  color: context.colors.line,
                  size: 18,
                ),
              ),
            Expanded(
              child: Column(
                children: [
                  SoftIcon(
                    icon: _steps[i].$1,
                    color: AppColors.green,
                    size: 44,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${i + 1}. ${_steps[i].$2}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: context.colors.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _steps[i].$3,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: context.colors.muted,
                      fontSize: 11,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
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
            style: TextStyle(
              color: context.colors.ink,
              fontSize: 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(color: context.colors.muted, fontSize: 12),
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
        gradient: AppGradients.brand,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        boxShadow: AppShadows.glow(AppColors.green),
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
