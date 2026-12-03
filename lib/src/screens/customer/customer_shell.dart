import 'dart:async';
import '../../services/customer_nav_updates.dart';
import '../../models/notification_data.dart';
import '../../widgets/app_loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../../app_routes.dart';
import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../models/appraisal_data.dart';
import '../../models/marketplace_data.dart';
import '../../services/account_store.dart';
import '../../services/marketplace_store.dart';
import '../../services/notification_store.dart';
import '../../services/reward_store.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../../services/smart_bin_distance.dart';
import '../../services/smart_bin_road_distances.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../theme/customer_theme_observer.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../../widgets/smart_bin_refresh_controller.dart';
import '../../widgets/smart_bin_explorer.dart';
import '../shared/notification_center.dart';
import 'activity_page.dart';
import 'booking_page.dart';
import 'dispose_page.dart';
import 'smart_bin_home_page.dart';
export 'smart_bin_home_page.dart' show SmartBinHomePage;
export 'dispose_page.dart' show DisposePage;
import 'marketplace_page.dart';
import 'profile_page.dart';
import 'rewards_page.dart';
export 'rewards_page.dart' show RewardsPage;

class CustomerShell extends StatefulWidget {
  const CustomerShell({
    super.key,
    required this.subsystem,
    this.accountStore,
    this.marketplaceStore,
    this.notificationStore,
    this.disposalStore,
    this.rewardStore,
    this.roadDistances,
  });

  final Subsystem subsystem;
  final AccountStore? accountStore;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;
  final SmartBinDisposalStore? disposalStore;
  final RewardStore? rewardStore;
  final SmartBinRoadDistances? roadDistances;

  @override
  State<CustomerShell> createState() => _CustomerShellState();
}

class _CustomerShellState extends State<CustomerShell> {
  late CustomerNavUpdates _navUpdates;
  StreamSubscription<String?>? _navAccountChanges;
  final _ownedRoadDistances = SmartBinRoadDistances();
  SmartBinRoadDistances get _roads =>
      widget.roadDistances ?? _ownedRoadDistances;
  @override
  void dispose() {
    _navAccountChanges?.cancel();
    _navUpdates.dispose();
    _ownedRoadDistances.clear();
    super.dispose();
  }

  int index = 0;
  AppraisalRecord? _quoteForBooking;
  int _quoteRequestVersion = 0;
  String? _marketProductId;
  int _marketRequestVersion = 0;
  int _homeVisits = 0;
  int _disposalHistoryRequestVersion = 0;
  String? _disposalBinCode;
  int _disposalBinRequestVersion = 0;
  String? _mapBinId;
  int _mapRequestVersion = 0;
  bool _mapNearby = false;
  late Future<AccountDetails> _account;
  final _marketObserver = RouteObserver<PageRoute<dynamic>>();
  final _marketNavigator = GlobalKey<NavigatorState>();
  bool _marketHandlesBack = false;
  bool _marketDetailVisible = false;

  @override
  void initState() {
    super.initState();
    _account = _loadAccount();
    _navUpdates = CustomerNavUpdates(widget.subsystem);
    _bindNavUpdates();
  }

  void _bindNavUpdates() {
    _navAccountChanges?.cancel();
    final updates = _navUpdates;
    NotificationStore? source = widget.notificationStore;
    if (source == null) {
      try {
        source = SupabaseNotificationStore(Supabase.instance.client);
      } catch (_) {
        // Local widget previews can run without a configured Supabase client.
      }
    }
    if (source case NotificationAccountSource account) {
      _navUpdates.bind(account.notificationUserId);
      _navAccountChanges = account.notificationAccountChanges.listen(
        _navUpdates.bind,
      );
    } else {
      _account.then((details) {
        if (mounted && identical(updates, _navUpdates)) {
          updates.bind(details.user.userId);
        }
      }).ignore();
    }
  }

  @override
  void didUpdateWidget(CustomerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.subsystem != oldWidget.subsystem) {
      _navUpdates.dispose();
      _navUpdates = CustomerNavUpdates(widget.subsystem);
      index = 0;
      _disposalBinCode = null;
      _marketDetailVisible = false;
    }
    if (widget.subsystem != oldWidget.subsystem ||
        widget.notificationStore != oldWidget.notificationStore) {
      _bindNavUpdates();
    }
  }

  Future<AccountDetails> _loadAccount() => Future.sync(
    () =>
        (widget.accountStore ?? SupabaseAccountStore(Supabase.instance.client))
            .load(),
  );

  Future<void> _refreshAccount() {
    setState(() => _account = _loadAccount());
    return waitForPageRead(_account);
  }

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
        activeIcon: AppIcons.qr,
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
          refreshAccount: _refreshAccount,
          onNavigate: _setIndex,
          onOpenProduct: _openMarketProduct,
          account: _account,
          marketplaceStore: widget.marketplaceStore,
          onListings: _navUpdates.products,
          onNotifications: _navUpdates.notifications,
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
            observers: [_marketObserver],
            pages: [
              MaterialPage<void>(
                child: MarketplacePage(
                  active: index == 1,
                  rewardStore: widget.rewardStore,
                  onDetailChanged: (visible) {
                    if (mounted && visible != _marketDetailVisible) {
                      setState(() => _marketDetailVisible = visible);
                    }
                  },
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
          rewardStore: widget.rewardStore,
        ),
      ];
    }

    return [
      SmartBinHomePage(
        refreshAccount: _refreshAccount,
        notificationStore: widget.notificationStore,
        onNotifications: _navUpdates.notifications,
        roadDistances: _roads,
        onNavigate: _setIndex,
        onOpenBin: _showBinOnMap,
        onViewNearbyBins: _showNearbyBins,
        onViewDisposalHistory: _showDisposalHistory,
        account: _account,
        active: index == 0,
        disposalStore: widget.disposalStore,
        rewardStore: widget.rewardStore,
      ),
      SmartBinsPage(
        onBins: _navUpdates.bins,
        roadDistances: _roads,
        onDispose: _startDisposalAtBin,
        requestedBinId: _mapBinId,
        requestVersion: _mapRequestVersion,
        nearbyRequested: _mapNearby,
        account: _account,
        identityStore: widget.disposalStore,
      ),
      DisposePage(
        active: index == 2,
        store: widget.disposalStore,
        historyRequestVersion: _disposalHistoryRequestVersion,
        requestedBinCode: _disposalBinCode,
        binRequestVersion: _disposalBinRequestVersion,
        onViewRewards: () => _setIndex(3),
      ),
      RewardsPage(active: index == 3, store: widget.rewardStore),
      ProfilePage(
        subsystem: widget.subsystem,
        active: index == 4,
        store: widget.accountStore,
        onAccountUpdated: _accountUpdated,
        marketplaceStore: widget.marketplaceStore,
        onViewRewards: () => _setIndex(3),
      ),
    ];
  }

  void _setIndex(int value) {
    if (!isHomeCollection && (index == 4 || value == 4)) {
      final route = ModalRoute.of(context);
      if (route != null) {
        final observers = Navigator.of(
          context,
        ).widget.observers.whereType<CustomerThemeObserver>();
        for (final observer in observers) {
          observer.selectTab(route, useBlue: value != 4);
        }
      }
    }
    _navUpdates.visit(value);
    setState(() {
      index = value;
      if (value == 0) {
        _account = _loadAccount();
        _homeVisits++;
      }
    });
  }

  void _startDisposalAtBin(String binCode) {
    _disposalBinCode = binCode;
    _disposalBinRequestVersion++;
    _setIndex(2);
  }

  void _showDisposalHistory() {
    _disposalHistoryRequestVersion++;
    _setIndex(2);
  }

  void _showBinOnMap(String binId) {
    _navUpdates.visit(1);
    setState(() {
      _mapNearby = false;
      _mapBinId = binId;
      _mapRequestVersion++;
      index = 1;
    });
  }

  void _showNearbyBins() {
    _navUpdates.visit(1);
    setState(() {
      _mapBinId = null;
      _mapNearby = true;
      _mapRequestVersion++;
      index = 1;
    });
  }

  void _startBooking(AppraisalRecord? quote) {
    _navUpdates.visit(2);
    setState(() {
      _quoteForBooking = quote;
      _quoteRequestVersion++;
      index = 2;
    });
  }

  void _openMarketProduct(MarketplaceProduct product) {
    _navUpdates.visit(1);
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
    final hideNavigation =
        isHomeCollection && index == 1 && _marketDetailVisible;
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
      // One backdrop behind every tab and both frosted bars.
      child: Theme(
        data: AppTheme.customer(Theme.of(context)),
        child: EcoBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: !hideNavigation,
            // Home runs behind a frosted top bar, so the page backdrop is one
            // continuous field from the status bar down.
            extendBodyBehindAppBar: index == 0,
            appBar: index == 0
                ? AppBar(
                    backgroundColor: Colors.transparent,
                    flexibleSpace: ClipRect(
                      child: GlassBlur(
                        child: ColoredBox(
                          color: context.colors.bg.withValues(alpha: .70),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                    leading: IconButton(
                      tooltip: 'Switch service',
                      onPressed: _chooseService,
                      icon: const Icon(AppIcons.arrowLeft),
                    ),
                    title: Text(
                      isHomeCollection ? 'Home Collection' : 'Smart Bin',
                    ),
                    actions: const [ThemeToggleButton()],
                  )
                : null,
            body: Builder(
              builder: (context) {
                // Scaffold supplies the measured bar (including the system inset).
                // Only the raised circle overlaps the scrollable viewport.
                final media = MediaQuery.of(context);
                final bottom = hideNavigation
                    ? media.padding.bottom
                    : (media.padding.bottom - EcoPrimaryBottomNav.rise).clamp(
                        0.0,
                        double.infinity,
                      );
                return MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(bottom: bottom),
                  ),
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    child: TabSwitchTransition(
                      index: index,
                      child: IndexedStack(
                        index: index,
                        children: [
                          for (var i = 0; i < pages.length; i++)
                            // Home scrolls beneath both frosted bars. Every
                            // other tab starts below the status bar and also
                            // scrolls beneath the floating bar; each page pads
                            // its own list by the inset it is given here.
                            i == 0
                                ? pages[i]
                                : SafeArea(
                                    left: false,
                                    right: false,
                                    // Without the bar the system inset still
                                    // has to be kept clear.
                                    bottom: hideNavigation,
                                    child: pages[i],
                                  ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            bottomNavigationBar: hideNavigation
                ? null
                : ValueListenableBuilder<Set<int>>(
                    valueListenable: _navUpdates,
                    builder: (context, updated, _) => EcoPrimaryBottomNav(
                      updatedTabs: updated,
                      selectedIndex: index,
                      onSelected: _setIndex,
                      items: destinations,
                      centerHint: isHomeCollection
                          ? 'Book home pickup'
                          : 'Open disposal QR',
                      centerKey: isHomeCollection
                          ? const Key('primary-book-nav')
                          : const Key('primary-dispose-nav'),
                    ),
                  ),
          ),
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

class CollectionHomePage extends StatefulWidget {
  const CollectionHomePage({
    super.key,
    required this.onNavigate,
    required this.account,
    this.onOpenProduct,
    this.onListings,
    this.onNotifications,
    this.marketplaceStore,
    this.notificationStore,
    this.refreshKey = 0,
    this.refreshAccount,
  });

  final ValueChanged<int> onNavigate;
  final Future<AccountDetails> account;
  final ValueChanged<MarketplaceProduct>? onOpenProduct;
  final ValueChanged<List<MarketplaceProduct>>? onListings;
  final ValueChanged<List<AppNotification>>? onNotifications;
  final MarketplaceStore? marketplaceStore;
  final NotificationStore? notificationStore;
  final int refreshKey;
  final RefreshCallback? refreshAccount;

  @override
  State<CollectionHomePage> createState() => _CollectionHomePageState();
}

class _CollectionHomePageState extends State<CollectionHomePage>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _request = 0;
  bool _backgroundRead = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.onListings != null) {
      _timer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => _checkListings(),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkListings();
  }

  Future<void> _checkListings() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_backgroundRead ||
        widget.onListings == null ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    _backgroundRead = true;
    final request = _request + 1;
    try {
      final rows = await _loadListings();
      if (mounted && request == _request) {
        setState(() => listings = Future.value(rows));
      }
    } catch (_) {
      // Keep the previous preview and navigation state during a network failure.
    } finally {
      _backgroundRead = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  late Future<List<MarketplaceProduct>> listings = _loadListings()..ignore();
  Future<List<MarketplaceProduct>> _loadListings() async {
    final request = ++_request;
    final rows =
        await (widget.marketplaceStore ??
                SupabaseMarketplaceStore(Supabase.instance.client))
            .loadProducts();
    if (mounted && request == _request) widget.onListings?.call(rows);
    return rows;
  }

  @override
  void didUpdateWidget(CollectionHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshKey != oldWidget.refreshKey ||
        widget.marketplaceStore != oldWidget.marketplaceStore) {
      listings = _loadListings()..ignore();
    }
  }

  Future<void> _refresh() async {
    setState(() => listings = _loadListings());
    await Future.wait([
      waitForPageRead(listings),
      if (widget.refreshAccount != null) widget.refreshAccount!(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      onRefresh: _refresh,
      ambient: true,
      children: [
        CustomerHomeHeader(
          subtitle: 'Home collection',
          actions: [
            NotificationBell(
              store: widget.notificationStore,
              onNotifications: widget.onNotifications,
            ),
            const SizedBox(width: 4),
            _HomeProfileButton(
              account: widget.account,
              onTap: () => widget.onNavigate(4),
            ),
          ],
        ),
        const ModuleHero(
          title: 'Sell your device\nfrom home',
          subtitle: 'Get an indicative buyback price, then request collection.',
          icon: AppIcons.truck,
          color: AppColors.green,
          badge: 'Home collection',
        ),
        const SizedBox(height: 16),
        GlowAction(
          child: FilledButton.icon(
            onPressed: () => widget.onNavigate(2),
            style: GlowAction.style(context),
            icon: const Icon(AppIcons.quote),
            label: const Text('Estimate & book pickup'),
          ),
        ),
        const SizedBox(height: 26),
        const SectionTitle(title: 'How it works', display: true),
        const SizedBox(height: 10),
        const _HowItWorks(),
        const SizedBox(height: 26),
        SectionTitle(
          display: true,
          title: 'Certified Refurbished Picks',
          action: TextButton(
            onPressed: () => widget.onNavigate(1),
            child: const Text('View all'),
          ),
        ),
        const SizedBox(height: 10),
        MarketplacePreview(
          glass: true,
          listings: listings,
          onOpen: widget.onOpenProduct ?? (_) => widget.onNavigate(1),
        ),
      ],
    );
  }
}

class SmartBinsPage extends StatefulWidget {
  const SmartBinsPage({
    super.key,
    this.onDispose,
    this.onBins,
    this.account,
    this.identityStore,
    this.requestedBinId,
    this.requestVersion = 0,
    this.nearbyRequested = false,
    this.roadDistances,
  });
  final ValueChanged<String>? onDispose;
  final ValueChanged<List<SmartBinRecord>>? onBins;
  final Future<AccountDetails>? account;
  final SmartBinDisposalStore? identityStore;
  final String? requestedBinId;
  final int requestVersion;
  final bool nearbyRequested;
  final SmartBinRoadDistances? roadDistances;

  @override
  State<SmartBinsPage> createState() => _SmartBinsPageState();
}

class _SmartBinsPageState extends State<SmartBinsPage> {
  final _refresh = SmartBinRefreshController();
  SmartBinDisposalStore? _identity;
  Stream<String?>? _accountChanges;

  @override
  void initState() {
    super.initState();
    _setIdentity();
  }

  void _setIdentity() {
    _identity = null;
    try {
      _identity =
          widget.identityStore ??
          SupabaseSmartBinDisposalStore(Supabase.instance.client);
    } catch (_) {
      // Missing local configuration must not expose a cached account's location.
    }
    _accountChanges = _identity?.accountChanges;
  }

  @override
  void didUpdateWidget(SmartBinsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identityStore != widget.identityStore) _setIdentity();
  }

  Widget _explorer() => StreamBuilder<String?>(
    stream: _accountChanges,
    initialData: _identity?.userId,
    builder: (context, _) => FutureBuilder<AccountDetails>(
      future: widget.account,
      builder: (context, snapshot) {
        final details = snapshot.data;
        final owner = _identity?.userId;
        final ownProfile =
            owner != null &&
            details?.user.userId == owner &&
            details?.customer.userId == owner &&
            details?.user.userType == 'customer' &&
            details?.user.status == 'active' &&
            details?.customer.customerStatus == 'active';
        final customer = ownProfile ? details!.customer : null;
        final point =
            validMapCoordinates(customer?.pickupLat, customer?.pickupLng)
            ? LatLng(customer!.pickupLat!, customer.pickupLng!)
            : null;
        return SmartBinExplorer(
          onBins: widget.onBins,
          roadDistances: widget.roadDistances,
          refreshController: _refresh,
          onDispose: widget.onDispose,
          pickupPoint: point,
          requestedBinId: widget.requestedBinId,
          requestVersion: widget.requestVersion,
          nearbyRequested: widget.nearbyRequested,
        );
      },
    ),
  );

  @override
  void dispose() {
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      onRefresh: _refresh.refresh,
      children: [
        ScreenTitle(
          title: 'Find a Smart Bin',
          subtitle: 'Search for a bin, then choose a map pin or result.',
          trailing: ListenableBuilder(
            listenable: _refresh,
            builder: (context, _) => IconButton(
              tooltip: _refresh.refreshing
                  ? 'Refreshing Smart Bins'
                  : 'Refresh Smart Bins',
              onPressed: _refresh.refreshing ? null : _refresh.refresh,
              icon: _refresh.refreshing
                  ? const AppLoadingIndicator(
                      semanticsLabel: 'Refreshing Smart Bins',
                    )
                  : const Icon(Icons.refresh),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _explorer(),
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
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(8, 18, 8, 16),
      child: LayoutBuilder(
        builder: (context, box) {
          // Three columns suit an ordinary phone, including a modestly
          // enlarged system font. Give each step a full line only when the
          // columns would break up words.
          final stack =
              box.maxWidth <
              MediaQuery.textScalerOf(context).scale(78) * 3 + 28;
          Widget step(int index) {
            final (icon, title, description) = _steps[index];
            final symbol = SoftIcon(
              icon: icon,
              color: AppColors.green,
              size: 46,
            );
            final copy = Column(
              crossAxisAlignment: stack
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                // A step title never breaks mid-phrase in a narrow column.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${index + 1}. $title',
                    textAlign: stack ? TextAlign.start : TextAlign.center,
                    style: TextStyle(
                      color: context.colors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  textAlign: stack ? TextAlign.start : TextAlign.center,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ],
            );
            return stack
                ? Row(
                    children: [
                      symbol,
                      const SizedBox(width: 12),
                      Expanded(child: copy),
                    ],
                  )
                : Column(children: [symbol, const SizedBox(height: 8), copy]);
          }

          if (stack) {
            return Column(
              children: [
                for (var i = 0; i < _steps.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  step(i),
                ],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < _steps.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Icon(
                      AppIcons.chevronRight,
                      color: context.colors.line,
                      size: 14,
                    ),
                  ),
                Expanded(child: step(i)),
              ],
            ],
          );
        },
      ),
    );
  }
}
