import '../../widgets/motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/reward_controller.dart';
import '../../services/reward_store.dart';
import '../../services/notification_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../services/smart_bin_disposal_controller.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../../services/smart_bin_distance.dart';
import '../../services/smart_bin_road_distances.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../../widgets/disposal_record_card.dart';
import '../../widgets/realtime_sections.dart' show SmartBinLocationCard;
import 'dispose_page.dart' show DisposalDetailPage;
import 'redeem_rewards_page.dart';
import '../shared/notification_center.dart';
import '../../models/notification_data.dart';

class SmartBinHomePage extends StatefulWidget {
  const SmartBinHomePage({
    super.key,
    required this.onNavigate,
    required this.account,
    this.refreshAccount,
    this.onOpenBin,
    this.onViewNearbyBins,
    this.onViewDisposalHistory,
    this.active = true,
    this.disposalStore,
    this.rewardStore,
    this.voucherStore,
    this.roadDistances,
    this.notificationStore,
    this.onNotifications,
  });

  final ValueChanged<int> onNavigate;
  final ValueChanged<String>? onOpenBin;
  final VoidCallback? onViewNearbyBins;
  final VoidCallback? onViewDisposalHistory;
  final Future<AccountDetails> account;
  final RefreshCallback? refreshAccount;
  final bool active;
  final SmartBinDisposalStore? disposalStore;
  final RewardStore? rewardStore;
  final RewardVoucherStore? voucherStore;
  final SmartBinRoadDistances? roadDistances;
  final NotificationStore? notificationStore;
  final ValueChanged<List<AppNotification>>? onNotifications;

  @override
  State<SmartBinHomePage> createState() => _SmartBinHomePageState();
}

class _SmartBinHomePageState extends State<SmartBinHomePage>
    with WidgetsBindingObserver {
  SmartBinDisposalController? _disposals;
  RewardController? _rewards;
  late final Listenable _updates;
  final _ownedRoadDistances = SmartBinRoadDistances();
  SmartBinRoadDistances get _roads =>
      widget.roadDistances ?? _ownedRoadDistances;
  bool _foreground = true, _routeOpen = false, _active = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A local build may not have Supabase configured. Never substitute fixtures.
    try {
      _disposals = SmartBinDisposalController(
        widget.disposalStore ??
            SupabaseSmartBinDisposalStore(Supabase.instance.client),
      );
    } catch (_) {}
    try {
      _rewards = RewardController(
        widget.rewardStore ?? SupabaseRewardStore(Supabase.instance.client),
      );
    } catch (_) {}
    _updates = Listenable.merge([?_disposals, ?_rewards]);
    _active = widget.active;
    _disposals?.start(active: _active);
    _rewards?.setActive(_active);
    if (_active) unawaited(_rewards?.refresh());
  }

  @override
  void didUpdateWidget(SmartBinHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncActive();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActive();
  }

  void _syncActive() {
    final next = widget.active && _foreground && !_routeOpen;
    if (_active == next) return;
    _active = next;
    _disposals?.setActive(next);
    _rewards?.setActive(next);
    if (next) unawaited(_rewards?.refresh(silent: _rewards?.account != null));
  }

  Future<void> _refresh() async {
    if (!_active) return;
    await Future.wait<void>([
      if (widget.refreshAccount != null) widget.refreshAccount!(),
      if (_disposals != null) _disposals!.refresh(),
      if (_rewards != null) _rewards!.refresh(),
    ]);
  }

  Future<void> _openRedemption() async {
    final rewards = _rewards;
    if (_routeOpen || rewards == null || _owner == null) return;
    final store = rewards.store;
    final vouchers =
        widget.voucherStore ??
        (store is SupabaseRewardStore
            ? SupabaseRewardVoucherStore(store.client)
            : null);
    _routeOpen = true;
    _syncActive();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Redeem rewards')),
            body: RedeemRewardsPage(rewards: store, vouchers: vouchers),
          ),
        ),
      );
    } finally {
      if (mounted) {
        _routeOpen = false;
        _syncActive();
      }
    }
  }

  Future<void> _openRecord(SmartBinDisposal record) async {
    final controller = _disposals;
    if (controller == null) return;
    _routeOpen = true;
    _syncActive();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DisposalDetailPage(
          store: controller.store,
          disposalId: record.disposalId,
        ),
      ),
    );
    if (!mounted) return;
    _routeOpen = false;
    _syncActive();
  }

  List<SmartBinDisposal> get _recentFirst =>
      List<SmartBinDisposal>.of(_disposals?.records ?? [])
        ..sort((a, b) => b.disposedAt.compareTo(a.disposedAt));

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposals?.dispose();
    _rewards?.dispose();
    _ownedRoadDistances.clear();
    super.dispose();
  }

  String? get _owner {
    final disposalOwner = _disposals?.store.userId;
    final rewardOwner = _rewards?.store.userId;
    if (_disposals != null &&
        _rewards != null &&
        disposalOwner != rewardOwner) {
      return null;
    }
    return disposalOwner ?? rewardOwner;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _updates,
    builder: (context, _) {
      final owner = _owner;
      final wallet = owner == null ? null : _rewards?.account;
      final bins =
          owner == null
                ? <DisposalBin>[]
                : List<DisposalBin>.of(_disposals?.bins ?? [])
            ..sort((a, b) => a.binCode.compareTo(b.binCode));
      final records = owner == null ? <SmartBinDisposal>[] : _recentFirst;
      const previewCount = 3;
      return AppPage(
        onRefresh: _refresh,
        children: [
          FutureBuilder<AccountDetails>(
            future: widget.account,
            builder: (context, snapshot) {
              final details =
                  owner != null && snapshot.data?.user.userId == owner
                  ? snapshot.data
                  : null;
              return CustomerHomeHeader(
                subtitle: details == null
                    ? 'Welcome back'
                    : 'Hi, ${details.user.fullName}',
                actions: [
                  NotificationBell(
                    store: widget.notificationStore,
                    onNotifications: widget.onNotifications,
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Open profile',
                    child: AccountAvatar(
                      name: details?.user.fullName ?? '',
                      imageUrl: details?.avatarUrl,
                      size: 44,
                      onTap: () => widget.onNavigate(4),
                    ),
                  ),
                ],
              );
            },
          ),
          const ModuleHero(
            title: 'Recycle at a\nSmart Bin',
            subtitle: 'Choose a nearby bin and show your personal QR code.',
            icon: AppIcons.qrScan,
            color: AppColors.green,
            badge: 'Smart Bin',
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final start = GlowAction(
                radius: AppRadii.md,
                child: FilledButton.icon(
                  onPressed: () => widget.onNavigate(2),
                  style: GlowAction.style(context, radius: AppRadii.md)
                      .copyWith(
                        minimumSize: const WidgetStatePropertyAll(
                          Size.fromHeight(52),
                        ),
                      ),
                  icon: const Icon(AppIcons.qrScan),
                  label: Text(
                    owner != null &&
                            _disposals != null &&
                            (_disposals!.session?.usableAt(_disposals!.now) ==
                                    true ||
                                _disposals!.operationOpen)
                        ? 'Continue disposal'
                        : 'Start disposal',
                  ),
                ),
              );
              final binsButton = OutlinedButton.icon(
                style: ecoActionOutline(context),
                onPressed: () => widget.onNavigate(1),
                icon: const Icon(AppIcons.map),
                label: const Text('Find bins'),
              );
              if (constraints.maxWidth < 330 ||
                  MediaQuery.textScalerOf(context).scale(14) > 16) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [start, const SizedBox(height: 8), binsButton],
                );
              }
              return Row(
                children: [
                  Expanded(flex: 3, child: start),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: binsButton),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          SurfaceCard(
            color: context.colors.greenSoft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final viewWallet = TextButton(
                      onPressed: () => widget.onNavigate(3),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        maximumSize: const Size(170, double.infinity),
                        alignment: Alignment.center,
                        foregroundColor: context.colors.greenDeep,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: Text('View wallet')),
                          SizedBox(width: 4),
                          Icon(AppIcons.chevronRight, size: 18),
                        ],
                      ),
                    );
                    final balance = Container(
                      key: const ValueKey('home-available-points-panel'),
                      decoration: BoxDecoration(
                        color: Color.lerp(
                          context.colors.panel,
                          context.colors.greenSoft,
                          .55,
                        ),
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: context.colors.green.withValues(alpha: .42),
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                AppIcons.wallet,
                                size: 15,
                                color: context.colors.greenDeep,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                // One line, eased down in a narrow panel.
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    'Available points',
                                    style: TextStyle(
                                      color: context.colors.greenDeep,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              if (wallet == null && _rewards?.loading == true)
                                const AppLoadingIndicator(size: 18),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (wallet != null)
                            Container(
                              decoration: BoxDecoration(
                                color: context.colors.panel,
                                border: Border.all(
                                  color: context.colors.green.withValues(
                                    alpha: .30,
                                  ),
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadii.sm,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: ValueReveal(
                                  key: ValueKey(wallet.totalPoints),
                                  child: Text.rich(
                                    key: const ValueKey('home-reward-points'),
                                    TextSpan(
                                      text: '${wallet.totalPoints}',
                                      children: const [
                                        TextSpan(
                                          text: ' points',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0,
                                          ),
                                        ),
                                      ],
                                    ),
                                    style: TextStyle(
                                      color: context.colors.greenDeep,
                                      fontSize: 40,
                                      height: 1.1,
                                      letterSpacing: -1.4,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else if (_rewards?.loading == true)
                            const Text('Loading points…')
                          else
                            const Text('Points unavailable'),
                          viewWallet,
                        ],
                      ),
                    );
                    final redeem = FilledButton(
                      key: const ValueKey('home-redeem-rewards'),
                      onPressed: wallet == null ? null : _openRedemption,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        maximumSize: const Size(185, double.infinity),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      // Ease the label down rather than let the button
                      // take the width the balance needs.
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Redeem rewards',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                    final redemption = ConstrainedBox(
                      constraints: BoxConstraints(
                        // Beside the balance it takes just under half the
                        // card, so the balance keeps a readable width.
                        maxWidth: constraints.maxWidth * .47 < 185
                            ? constraints.maxWidth * .47
                            : 185,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          redeem,
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 136),
                            child: Text(
                              'Turn your points into a voucher and save on your next order.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                    // Side by side on an ordinary phone, including a modestly
                    // enlarged system font; stacked only for large text.
                    if (constraints.maxWidth < 255 ||
                        MediaQuery.textScalerOf(context).scale(15) > 18.5) {
                      // With room for it, the note sits beside the button so
                      // the row reads across the card; very large text keeps
                      // the note under the button.
                      final across =
                          constraints.maxWidth >= 255 &&
                          MediaQuery.textScalerOf(context).scale(15) <= 20.5;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          balance,
                          const SizedBox(height: 10),
                          if (across)
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Turn your points into a voucher and save on your next order.',
                                    style: TextStyle(
                                      color: context.colors.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth * .5,
                                  ),
                                  child: redeem,
                                ),
                              ],
                            )
                          else
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: redemption,
                            ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: balance),
                        const SizedBox(width: 12),
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: redemption,
                        ),
                      ],
                    );
                  },
                ),
                if (_rewards?.error != null && wallet != null) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Could not refresh points. Showing the last loaded balance.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionTitle(
            title: 'Nearby Smart Bins',
            action: Flexible(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed:
                      widget.onViewNearbyBins ?? () => widget.onNavigate(1),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    alignment: AlignmentDirectional.centerEnd,
                  ),
                  child: const Text('View all bins', textAlign: TextAlign.end),
                ),
              ),
            ),
          ),
          _NearbySmartBins(
            roadDistances: _roads,
            account: widget.account,
            owner: owner,
            bins: bins,
            loading: _disposals?.loading == true,
            binsUnavailable:
                _disposals == null || _disposals?.readError != null,
            onProfile: () => widget.onNavigate(4),
            onRetry: () => widget.onNavigate(0),
            onOpenBin: widget.onOpenBin ?? (_) => widget.onNavigate(1),
          ),
          const SizedBox(height: 22),
          const SectionTitle(title: 'Recent disposals'),
          const SizedBox(height: 10),
          if (_disposals == null ||
              _disposals?.readError != null ||
              owner == null)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('Disposal activity could not be refreshed.'),
            ),
          if (records.isEmpty)
            SurfaceCard(
              child: _disposals?.loading == true
                  ? const Center(child: AppLoadingIndicator(size: 22))
                  : Text(
                      owner != null &&
                              _disposals != null &&
                              _disposals?.readError == null
                          ? 'No disposal records yet.'
                          : 'Disposal history is unavailable.',
                    ),
            )
          else ...[
            for (final record in records.take(previewCount)) ...[
              DisposalHistoryCard(
                key: ValueKey('home-disposal-${record.disposalId}'),
                record: record,
                recordedAt: _date(record.disposedAt),
                onTap: () => _openRecord(record),
              ),
              const SizedBox(height: 10),
            ],
            if (records.length > previewCount || _disposals?.hasMore == true)
              TextButton(
                onPressed:
                    widget.onViewDisposalHistory ?? () => widget.onNavigate(2),
                child: const Text('View more'),
              ),
          ],
        ],
      );
    },
  );
}

class _NearbySmartBins extends StatelessWidget {
  const _NearbySmartBins({
    required this.account,
    required this.owner,
    required this.bins,
    required this.loading,
    required this.binsUnavailable,
    required this.onProfile,
    required this.onRetry,
    required this.onOpenBin,
    required this.roadDistances,
  });
  final SmartBinRoadDistances roadDistances;
  final Future<AccountDetails> account;
  final String? owner;
  final List<DisposalBin> bins;
  final bool loading, binsUnavailable;
  final VoidCallback onProfile, onRetry;
  final ValueChanged<String> onOpenBin;

  Widget _message(
    BuildContext context,
    String message, {
    String? action,
    VoidCallback? onTap,
  }) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message),
        if (action != null) const SizedBox(height: 8),
        if (action != null)
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              style: ecoActionOutline(context),
              onPressed: onTap,
              child: Text(action),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountDetails>(
    future: account,
    builder: (context, snapshot) {
      if (owner == null) {
        return _message(context, 'Sign in to find nearby Smart Bins.');
      }
      final details = snapshot.data;
      if (details == null &&
          snapshot.connectionState == ConnectionState.waiting) {
        return const SurfaceCard(
          child: Center(child: AppLoadingIndicator(size: 22)),
        );
      }
      final ownProfile =
          details?.user.userId == owner &&
          details?.customer.userId == owner &&
          details?.user.userType == 'customer' &&
          details?.user.status == 'active' &&
          details?.customer.customerStatus == 'active';
      if (!ownProfile || snapshot.hasError) {
        return _message(
          context,
          'Could not load your home address. Please refresh Home.',
          action: 'Retry',
          onTap: onRetry,
        );
      }
      final customer = details!.customer;
      if (!validMapCoordinates(customer.pickupLat, customer.pickupLng)) {
        return _message(
          context,
          'Save a home address with a map pin to find nearby Smart Bins.',
          action: 'Set home address',
          onTap: onProfile,
        );
      }
      if (bins.isEmpty) {
        if (loading) {
          return const SurfaceCard(
            child: Center(child: AppLoadingIndicator(size: 22)),
          );
        }
        return _message(
          context,
          binsUnavailable
              ? 'Bin information is unavailable. Try refreshing.'
              : 'No Smart Bins registered yet.',
        );
      }
      final origin = LatLng(customer.pickupLat!, customer.pickupLng!);
      return _RoadNearbyBins(
        key: ValueKey(owner),
        origin: origin,
        bins: bins,
        cache: roadDistances,
        onOpenBin: onOpenBin,
      );
    },
  );
}

class _RoadNearbyBins extends StatefulWidget {
  const _RoadNearbyBins({
    super.key,
    required this.origin,
    required this.bins,
    required this.cache,
    required this.onOpenBin,
  });
  final LatLng origin;
  final List<DisposalBin> bins;
  final SmartBinRoadDistances cache;
  final ValueChanged<String> onOpenBin;
  @override
  State<_RoadNearbyBins> createState() => _RoadNearbyBinsState();
}

class _RoadNearbyBinsState extends State<_RoadNearbyBins> {
  late SmartBinRoadDistanceController _roads;
  @override
  void initState() {
    super.initState();
    _create();
    _update();
  }

  void _create() {
    _roads = SmartBinRoadDistanceController(widget.cache)
      ..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _update() => _roads.update(widget.origin, {
    for (final bin in widget.bins)
      bin.binCode: LatLng(bin.location.latitude, bin.location.longitude),
  });
  @override
  void didUpdateWidget(_RoadNearbyBins old) {
    super.didUpdateWidget(old);
    if (old.cache != widget.cache) {
      _roads.dispose();
      _create();
    }
    _update();
  }

  @override
  void dispose() {
    _roads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ranked =
        widget.bins.where((b) => _roads.values[b.binCode] != null).toList()
          ..sort((a, b) {
            final distance = _roads.values[a.binCode]!.compareTo(
              _roads.values[b.binCode]!,
            );
            if (distance != 0) return distance;
            final code = a.binCode.compareTo(b.binCode);
            return code != 0 ? code : a.binCode.compareTo(b.binCode);
          });
    if (ranked.isEmpty) {
      return SurfaceCard(
        child: Text(
          _roads.loading
              ? 'Calculating driving distances from your saved home address...'
              : 'Road routes are unavailable. Select View all bins to browse locations.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Explore Smart Bins near you.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 10),
        for (final bin in ranked.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _HomeBinCard(
              key: ValueKey('home-nearby-bin-${bin.binCode}'),
              bin: bin,
              distanceKm: _roads.values[bin.binCode]!,
              onTap: () => widget.onOpenBin(bin.binCode),
            ),
          ),
      ],
    );
  }
}

class _HomeBinCard extends StatelessWidget {
  const _HomeBinCard({
    super.key,
    required this.bin,
    required this.distanceKm,
    required this.onTap,
  });
  final DisposalBin bin;
  final double distanceKm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Adapt the existing snapshot for the same presentation used on Bins.
    // Battery data is not supplied here or displayed by this card.
    final record = SmartBinRecord(
      id: bin.binCode,
      binCode: bin.binCode,
      name: bin.binCode,
      locationName: bin.location.locationName,
      address: bin.location.address,
      latitude: bin.location.latitude,
      longitude: bin.location.longitude,
      fillLevel: bin.fillLevel.toInt(),
      status: bin.status,
      lastUpdated: bin.lastUpdated,
      sensorBattery: 0,
    );
    return Semantics(
      button: true,
      child: SmartBinLocationCard(
        bin: record,
        compact: true,
        showDistance: true,
        distanceKm: distanceKm,
        onTap: onTap,
      ),
    );
  }
}

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
