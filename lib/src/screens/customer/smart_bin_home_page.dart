import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/account_data.dart';
import '../../models/app_models.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/reward_controller.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../services/smart_bin_disposal_controller.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../../services/smart_bin_distance.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/realtime_sections.dart'
    show SmartBinLocationCard, showSmartBinMapDetails;
import 'dispose_page.dart' show DisposalDetailPage;
import 'redeem_rewards_page.dart';

class SmartBinHomePage extends StatefulWidget {
  const SmartBinHomePage({
    super.key,
    required this.onNavigate,
    required this.account,
    this.onDispose,
    this.active = true,
    this.disposalStore,
    this.rewardStore,
    this.voucherStore,
  });

  final ValueChanged<int> onNavigate;
  final ValueChanged<String>? onDispose;
  final Future<AccountDetails> account;
  final bool active;
  final SmartBinDisposalStore? disposalStore;
  final RewardStore? rewardStore;
  final RewardVoucherStore? voucherStore;

  @override
  State<SmartBinHomePage> createState() => _SmartBinHomePageState();
}

class _SmartBinHomePageState extends State<SmartBinHomePage>
    with WidgetsBindingObserver {
  SmartBinDisposalController? _disposals;
  RewardController? _rewards;
  late final Listenable _updates;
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposals?.dispose();
    _rewards?.dispose();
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
      final records =
          owner == null
                ? <SmartBinDisposal>[]
                : List<SmartBinDisposal>.of(_disposals?.records ?? [])
            ..sort((a, b) => b.disposedAt.compareTo(a.disposedAt));
      final loading = _disposals?.loading == true || _rewards?.loading == true;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: AppPage(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: AppGradients.brand,
                borderRadius: BorderRadius.circular(AppRadii.lg),
              ),
              child: FutureBuilder<AccountDetails>(
                future: widget.account,
                builder: (context, snapshot) {
                  final details =
                      snapshot.data?.user.userId == owner && owner != null
                      ? snapshot.data
                      : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'ecoCycle',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh home',
                            onPressed: loading ? null : _refresh,
                            icon: loading
                                ? const AppLoadingIndicator(
                                    size: 22,
                                    color: Colors.white,
                                  )
                                : const Icon(
                                    Icons.refresh,
                                    color: Colors.white,
                                  ),
                          ),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: 'Open profile',
                            child: AccountAvatar(
                              name: details?.user.fullName ?? '',
                              imageUrl: details?.avatarUrl,
                              light: true,
                              size: 38,
                              onTap: () => widget.onNavigate(4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        details == null
                            ? 'Welcome back'
                            : 'Hi, ${details.user.fullName}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'A small drop. A better tomorrow.',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Available points',
                    style: TextStyle(color: context.colors.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: wallet != null
                            ? FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '${wallet.totalPoints} points',
                                  key: const ValueKey('home-reward-points'),
                                  style: TextStyle(
                                    color: context.colors.green,
                                    fontSize: 28,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              )
                            : _rewards?.loading == true
                            ? const AppLoadingIndicator(size: 22)
                            : const Text('Points unavailable'),
                      ),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 128),
                        child: FilledButton(
                          key: const ValueKey('home-redeem-rewards'),
                          onPressed: wallet == null ? null : _openRedemption,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: const Text(
                            'Redeem rewards',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_rewards?.error != null && wallet != null) ...[
                    const SizedBox(height: 6),
                    const Text(
                      'Could not refresh points. Showing the last loaded balance.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => widget.onNavigate(3),
                      child: const Text('View wallet'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ShortcutStrip(
              items: [
                ActionData(
                  title: 'Find bins',
                  subtitle: 'Locations',
                  icon: AppIcons.map,
                  color: AppColors.green,
                  onTap: () => widget.onNavigate(1),
                ),
                ActionData(
                  title: 'Dispose',
                  subtitle: 'QR session',
                  icon: AppIcons.qrScan,
                  color: AppColors.amber,
                  onTap: () => widget.onNavigate(2),
                ),
                ActionData(
                  title: 'Rewards',
                  subtitle: 'Wallet',
                  icon: AppIcons.gift,
                  color: AppColors.purple,
                  onTap: () => widget.onNavigate(3),
                ),
              ],
            ),
            const SizedBox(height: 22),
            SectionTitle(
              title: 'Nearby Smart Bins',
              action: TextButton(
                onPressed: () => widget.onNavigate(1),
                child: const Text('View bins'),
              ),
            ),
            const SizedBox(height: 10),
            _NearbySmartBins(
              account: widget.account,
              owner: owner,
              bins: bins,
              loading: _disposals?.loading == true,
              binsUnavailable:
                  _disposals == null || _disposals?.readError != null,
              onProfile: () => widget.onNavigate(4),
              onRetry: () => widget.onNavigate(0),
              onDispose: widget.onDispose,
            ),
            const SizedBox(height: 22),
            SectionTitle(
              title: 'Recent disposals',
              action: TextButton(
                onPressed: () => widget.onNavigate(2),
                child: const Text('View all'),
              ),
            ),
            const SizedBox(height: 10),
            if (_disposals == null ||
                _disposals?.readError != null ||
                owner == null)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('Disposal activity could not be refreshed.'),
              ),
            SurfaceCard(
              child: records.isEmpty
                  ? _disposals?.loading == true
                        ? const Center(child: AppLoadingIndicator(size: 22))
                        : Text(
                            owner != null &&
                                    _disposals != null &&
                                    _disposals?.readError == null
                                ? 'No disposal records yet.'
                                : 'Disposal history is unavailable.',
                          )
                  : Column(
                      children: [
                        for (final record in records.take(3)) ...[
                          if (record != records.first)
                            Divider(height: 22, color: context.colors.lineSoft),
                          InkWell(
                            key: ValueKey('home-disposal-${record.disposalId}'),
                            onTap: () => _openRecord(record),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          record.itemLabel,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const Icon(Icons.chevron_right, size: 20),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    _date(record.disposedAt),
                                    style: TextStyle(
                                      color: context.colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  StatusBadge(
                                    record.statusLabel,
                                    color: record.disposalStatus == 'accepted'
                                        ? AppColors.green
                                        : AppColors.amber,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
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
    this.onDispose,
  });
  final Future<AccountDetails> account;
  final String? owner;
  final List<DisposalBin> bins;
  final bool loading, binsUnavailable;
  final VoidCallback onProfile, onRetry;
  final ValueChanged<String>? onDispose;

  Widget _message(String message, {String? action, VoidCallback? onTap}) =>
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            if (action != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: onTap, child: Text(action)),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountDetails>(
    future: account,
    builder: (context, snapshot) {
      if (owner == null) return _message('Sign in to find nearby Smart Bins.');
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
          'Could not load your pickup address. Please refresh Home.',
          action: 'Retry',
          onTap: onRetry,
        );
      }
      final customer = details!.customer;
      if (!validMapCoordinates(customer.pickupLat, customer.pickupLng)) {
        return _message(
          'Save a pickup address with a map pin to find nearby Smart Bins.',
          action: 'Set pickup address',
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
          binsUnavailable
              ? 'Bin information is unavailable. Try refreshing.'
              : 'No Smart Bins registered yet.',
        );
      }
      final origin = LatLng(customer.pickupLat!, customer.pickupLng!);
      final ranked = <({DisposalBin bin, double distance})>[];
      for (final bin in bins) {
        final distance = smartBinDistanceKm(
          origin,
          bin.location.latitude,
          bin.location.longitude,
        );
        if (distance != null) ranked.add((bin: bin, distance: distance));
      }
      ranked.sort((a, b) {
        final distance = a.distance.compareTo(b.distance);
        if (distance != 0) return distance;
        final code = a.bin.binCode.compareTo(b.bin.binCode);
        return code != 0 ? code : a.bin.binId.compareTo(b.bin.binId);
      });
      if (ranked.isEmpty) {
        return _message(
          'No Smart Bins with a valid map location are available.',
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Nearest bins to your saved pickup address. Distances are straight-line estimates.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          for (final result in ranked.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _HomeBinCard(
                key: ValueKey('home-nearby-bin-${result.bin.binId}'),
                bin: result.bin,
                distanceKm: result.distance,
                onDispose: onDispose == null
                    ? null
                    : () => onDispose!(result.bin.binId),
              ),
            ),
        ],
      );
    },
  );
}

class _HomeBinCard extends StatelessWidget {
  const _HomeBinCard({
    super.key,
    required this.bin,
    required this.distanceKm,
    this.onDispose,
  });
  final DisposalBin bin;
  final double distanceKm;
  final VoidCallback? onDispose;

  @override
  Widget build(BuildContext context) {
    // Adapt the existing snapshot for the same presentation used on Bins.
    // Battery data is not supplied here or displayed by this card.
    final record = SmartBinRecord(
      id: bin.binId,
      binCode: bin.binCode,
      name: bin.binCode,
      locationName: bin.location.locationName,
      address: bin.location.address,
      latitude: bin.location.latitude,
      longitude: bin.location.longitude,
      fillLevel: bin.fillLevel.toInt(),
      status: bin.location.operatingStatus == 'active' ? bin.status : 'offline',
      sensorBattery: 0,
    );
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () =>
              showSmartBinMapDetails(context, record, onDispose: onDispose),
          child: SmartBinLocationCard(
            bin: record,
            showDistance: true,
            distanceKm: distanceKm,
          ),
        ),
      ),
    );
  }
}

String _date(DateTime value) {
  final date = value.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}
