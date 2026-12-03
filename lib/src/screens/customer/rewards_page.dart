import '../../widgets/history_preview.dart';
import '../../widgets/motion.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/service_flow_data.dart'
    show formatDayTime, formatDay, orderRef;
import 'order_detail_page.dart';
import '../../services/marketplace_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/reward_data.dart';
import '../../models/smart_bin_disposal_data.dart' show disposalItemTypeTitle;
import '../../services/reward_controller.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import 'redeem_rewards_page.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/reward_tier_journey.dart';
import '../../widgets/reward_tier_benefits.dart';

class RewardsPage extends StatefulWidget {
  const RewardsPage({
    super.key,
    this.store,
    this.active = true,
    this.historyOnly = false,
    this.marketplaceStore,
    this.voucherStore,
  });
  final RewardStore? store;
  final MarketplaceStore? marketplaceStore;
  final RewardVoucherStore? voucherStore;
  final bool active;
  final bool historyOnly;
  @override
  State<RewardsPage> createState() => _RewardsPageState();
}

class _RewardsPageState extends State<RewardsPage> with WidgetsBindingObserver {
  late final RewardController controller;
  bool _childRouteOpen = false;
  bool get _canRefresh =>
      widget.active &&
      !_childRouteOpen &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = RewardController(
      widget.store ?? SupabaseRewardStore(Supabase.instance.client),
    );
    controller.setActive(_canRefresh);
    controller.refresh();
  }

  @override
  void didUpdateWidget(RewardsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    controller.setActive(_canRefresh);
    if (_canRefresh && !oldWidget.active) controller.refresh(silent: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    controller.setActive(_canRefresh);
    if (_canRefresh && state == AppLifecycleState.resumed) {
      controller.refresh(silent: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  Future<void> _viewHistory() async {
    _childRouteOpen = true;
    controller.setActive(false);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Reward History')),
          body: RewardsPage(store: controller.store, historyOnly: true),
        ),
      ),
    );
    if (mounted) {
      _childRouteOpen = false;
      controller.setActive(_canRefresh);
      if (_canRefresh) controller.refresh(silent: true);
    }
  }

  Future<void> _viewVouchers() async {
    _childRouteOpen = true;
    controller.setActive(false);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Redeem rewards')),
          body: RedeemRewardsPage(
            rewards: controller.store,
            vouchers:
                widget.voucherStore ??
                (controller.store is SupabaseRewardStore
                    ? SupabaseRewardVoucherStore(
                        (controller.store as SupabaseRewardStore).client,
                      )
                    : null),
          ),
        ),
      ),
    );
    if (mounted) {
      _childRouteOpen = false;
      controller.setActive(_canRefresh);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => AppPage(
      onRefresh: () => controller.refresh(),
      children: [
        ScreenTitle(
          title: widget.historyOnly ? 'Reward History' : 'Reward Wallet',
          subtitle: widget.historyOnly
              ? 'Points earned, redeemed and adjusted'
              : 'Your points, membership level and vouchers',
          trailing: IconButton(
            tooltip: 'Refresh rewards',
            onPressed: controller.loading ? null : () => controller.refresh(),
            icon: controller.loading
                ? const AppLoadingIndicator()
                : const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 16),
        if (controller.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              controller.error!,
              style: TextStyle(color: context.colors.red),
            ),
          ),
        if (controller.account case final account?) ...[
          if (!widget.historyOnly) ...[
            _WalletSummary(
              account: account,
              store: controller.store,
              onRedeem: _viewVouchers,
            ),
            if (account.pendingPurchases.isNotEmpty) ...[
              const SizedBox(height: 12),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: PlainExpansion(
                  card: true,
                  child: ExpansionTile(
                    childrenPadding: EdgeInsets.zero,
                    leading: const SoftIcon(
                      icon: Icons.schedule,
                      color: AppColors.amber,
                      size: 40,
                    ),
                    title: Text(
                      '${account.pendingPurchases.fold<int>(0, (sum, p) => sum + p.points)} pending points',
                      style: TextStyle(
                        fontSize: 15.5,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        color: context.colors.ink,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        account.pendingPurchases.every((p) => p.held)
                            ? 'On hold during return review'
                            : switch (account.pendingPurchases
                                  .where((p) => !p.held && p.eligibleAt != null)
                                  .firstOrNull) {
                                final p? =>
                                  'Next release after ${formatDay(p.eligibleAt!)}',
                                null => 'View purchase details',
                              },
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: context.colors.muted,
                        ),
                      ),
                    ),
                    children: [
                      for (final p in account.pendingPurchases) ...[
                        Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: context.colors.lineSoft,
                        ),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 2,
                          ),
                          title: Text(
                            '${orderRef(p.orderId)} · ${p.points} points',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: context.colors.ink,
                            ),
                          ),
                          subtitle: Text(
                            p.held
                                ? 'On hold during return review'
                                : p.eligibleAt == null
                                ? 'Waiting for delivery'
                                : 'Eligible after ${formatDayTime(p.eligibleAt!)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              color: context.colors.muted,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right,
                            color: context.colors.muted,
                          ),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => CustomerOrderByIdPage(
                                orderId: p.orderId,
                                store: widget.marketplaceStore,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionTitle(
                    title: 'Reward History',
                    action: IconButton(
                      tooltip: 'Filter reward history',
                      icon: const Icon(Icons.filter_list),
                      onPressed: _viewHistory,
                    ),
                  ),
                  if (controller.transactions.isEmpty && !controller.loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        'No reward transactions yet. Points will appear here after eligible activities are verified.',
                      ),
                    ),
                  if (controller.newActivityAvailable)
                    OutlinedButton(
                      style: ecoActionOutline(context),
                      onPressed: controller.loading
                          ? null
                          : () => controller.refresh(),
                      child: const Text(
                        'New activity available · Refresh history',
                      ),
                    ),
                  HistoryPreview(
                    key: ValueKey(account.rewardAccountId),
                    items: controller.transactions,
                    itemBuilder: (transaction) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Divider(height: 1),
                        RewardTransactionCard(
                          transaction: transaction,
                          store: controller.store,
                          compact: true,
                        ),
                      ],
                    ),
                    moreButton: controller.hasMore
                        ? OutlinedButton(
                            style: ecoActionOutline(context),
                            onPressed: controller.loading
                                ? null
                                : controller.more,
                            child: const Text('Load more'),
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in const <String?, String>{
                  null: 'All',
                  'earn': 'Points earned',
                  'redeem': 'Points used',
                }.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: controller.type == entry.key,
                    onSelected: controller.loading
                        ? null
                        : (_) => controller.filter(
                            source: controller.source,
                            type: entry.key,
                            from: controller.from,
                            to: controller.to,
                          ),
                  ),
                ActionChip(
                  label: Text(
                    controller.from == null ? 'Date range' : 'Clear dates',
                  ),
                  avatar: const Icon(Icons.date_range, size: 18),
                  onPressed: controller.loading
                      ? null
                      : () async {
                          if (controller.from != null) {
                            await controller.filter(
                              source: controller.source,
                              type: controller.type,
                            );
                            return;
                          }
                          final range = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2020),
                            lastDate: DateTime.now(),
                          );
                          if (range != null && mounted) {
                            await controller.filter(
                              source: controller.source,
                              type: controller.type,
                              from: range.start,
                              to: DateTime(
                                range.end.year,
                                range.end.month,
                                range.end.day + 1,
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (controller.newActivityAvailable)
              OutlinedButton(
                style: ecoActionOutline(context),
                onPressed: controller.loading
                    ? null
                    : () => controller.refresh(),
                child: const Text('New activity available · Refresh history'),
              ),
            if (controller.transactions.isEmpty && !controller.loading)
              SurfaceCard(
                child: Text(
                  controller.source != null ||
                          controller.type != null ||
                          controller.from != null
                      ? 'No transactions match these filters.'
                      : 'No reward transactions yet. Points will appear here after eligible activities are verified.',
                ),
              ),
            for (final transaction in controller.transactions)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: RewardTransactionCard(
                  transaction: transaction,
                  store: controller.store,
                ),
              ),
            if (controller.hasMore)
              OutlinedButton(
                style: ecoActionOutline(context),
                onPressed: controller.loading ? null : controller.more,
                child: const Text('Load more'),
              ),
          ],
        ],
      ],
    ),
  );
}

class RewardTransactionCard extends StatelessWidget {
  const RewardTransactionCard({
    super.key,
    required this.transaction,
    required this.store,
    this.compact = false,
    this.showAdminDetails = false,
  });
  final bool compact;
  final bool showAdminDetails;
  final RewardTransaction transaction;
  final RewardStore store;
  @override
  Widget build(BuildContext context) {
    final t = transaction;
    final earnedPoints = t.points > 0;
    final pointsColor = earnedPoints
        ? context.colors.green
        : context.colors.red;
    final signedPoints = '${earnedPoints ? '+' : ''}${t.points}';
    final source = rewardSourceLabel(t.sourceType);
    final itemType = t.disposalItemType?.trim();
    final item =
        !showAdminDetails &&
            t.sourceType == 'smart_bin_disposal' &&
            itemType != null &&
            itemType.isNotEmpty &&
            itemType != 'unclassified'
        ? disposalItemTypeTitle(itemType)
        : null;
    final marketplaceOrder =
        !showAdminDetails && t.sourceType == 'marketplace_order';
    final purchaseItems = marketplaceOrder
        ? t.marketplaceItems
        : const <String>[];
    final purchaseRef = marketplaceOrder && t.sourceId != null
        ? orderRef(t.sourceId!)
        : null;
    final purchaseSummary = switch (purchaseItems.length) {
      0 => purchaseRef,
      1 => purchaseItems.first,
      final count => '${purchaseItems.first} +${count - 1} more',
    };
    final title = t.activityLabel;
    final voucherTitle =
        !showAdminDetails && t.sourceType == 'reward_redemption'
        ? t.voucherTitle
        : null;
    final owner = store.userId;
    void openTransaction() {
      showEcoDialog<void>(
        context: context,
        builder: (context) => EcoDialog(
          constraints: const BoxConstraints.tightFor(width: 560),
          title: const Text('Reward transaction'),
          content: _RewardSessionContent(
            store: store,
            owner: owner,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.activityLabel),
                  if (t.activityLabel != source)
                    InfoRow(label: 'Source', value: source),
                  if (item != null)
                    InfoRow(label: 'Item disposed', value: item),
                  if (purchaseItems.isNotEmpty)
                    InfoRow(
                      label: 'Items purchased',
                      value: purchaseItems.join('\n'),
                    ),
                  if (purchaseRef != null)
                    InfoRow(label: 'Order', value: purchaseRef),
                  if (voucherTitle != null)
                    InfoRow(label: 'Voucher', value: voucherTitle),
                  const SizedBox(height: 12),
                  InfoRow(label: 'Points', value: signedPoints),
                  InfoRow(
                    label: 'Balance afterwards',
                    value: '${t.balanceAfter} points',
                  ),
                  InfoRow(label: 'Recorded', value: formatDayTime(t.createdAt)),
                  if (showAdminDetails) ...[
                    InfoRow(label: 'Type', value: t.transactionType),
                    const SizedBox(height: 12),
                    InfoRow(
                      label: 'Reference',
                      value: t.rewardTransactionId,
                      selectable: true,
                    ),
                    if (t.sourceType == 'smart_bin_disposal' &&
                        t.sourceId != null)
                      InfoRow(
                        label: 'Disposal ID',
                        value: t.sourceId!,
                        selectable: true,
                      ),
                    if (t.reversesTransactionId != null)
                      const Text(
                        'This transaction reverses an earlier movement.',
                      ),
                  ],
                  if (t.reason != null)
                    InfoRow(label: 'Reason', value: t.reason!),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }

    final content = Row(
      children: [
        Icon(
          earnedPoints ? Icons.add_circle_outline : Icons.remove_circle_outline,
          color: pointsColor,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                [
                  if (title != source) source,
                  ?item,
                  ?purchaseSummary,
                  ?voucherTitle,
                  formatDayTime(t.createdAt),
                ].join(' · '),
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          signedPoints,
          style: TextStyle(color: pointsColor, fontWeight: FontWeight.w800),
        ),
      ],
    );
    if (compact) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: openTransaction,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: content,
          ),
        ),
      );
    }
    return SurfaceCard(onTap: openTransaction, child: content);
  }
}

// A modal outlives the underlying page rebuild. Clear its contents as well when
// authentication changes, including an already-open administrator detail view.
class _RewardSessionContent extends StatefulWidget {
  const _RewardSessionContent({
    required this.store,
    required this.owner,
    required this.child,
  });
  final RewardStore store;
  final String? owner;
  final Widget child;
  @override
  State<_RewardSessionContent> createState() => _RewardSessionContentState();
}

class _RewardSessionContentState extends State<_RewardSessionContent> {
  late final StreamSubscription<String?> auth;
  late bool changed;
  @override
  void initState() {
    super.initState();
    changed = widget.owner == null || widget.owner != widget.store.userId;
    auth = widget.store.accountChanges.listen((id) {
      if (id != widget.owner && mounted) setState(() => changed = true);
    });
  }

  @override
  void dispose() {
    auth.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => changed
      ? const Text('Your account changed. Close this window.')
      : widget.child;
}

class _WalletSummary extends StatelessWidget {
  const _WalletSummary({
    required this.account,
    required this.store,
    required this.onRedeem,
  });
  final RewardAccount account;
  final RewardStore store;
  final VoidCallback onRedeem;
  @override
  Widget build(BuildContext context) {
    final tier = account.tierLevel;
    final owner = store.userId;
    final level = tier.isEmpty
        ? 'Basic'
        : '${tier[0].toUpperCase()}${tier.substring(1)}';
    final medal = tier == 'gold'
        ? (Theme.of(context).brightness == Brightness.dark
              ? context.colors.amber
              : const Color(0xFF8C630C))
        : tier == 'silver'
        ? context.colors.muted
        : context.accent;
    final words = account.displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2);
    final initials = words.map((w) => w.substring(0, 1).toUpperCase()).join();
    final earnedExplanation = account.lifetimeEarnedPoints == null
        ? 'This total is not available from the reward service yet.'
        : 'Lifetime verified earnings, after reversals. Redeeming points does not reduce this total.';
    final balance = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: ValueReveal(
        key: ValueKey(account.totalPoints),
        child: Text.rich(
          TextSpan(
            text: '${account.totalPoints}',
            children: const [
              TextSpan(
                text: ' points',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          key: const ValueKey('wallet-available-points'),
          style: TextStyle(
            fontSize: 30,
            height: 1.1,
            fontWeight: FontWeight.w800,
            color: context.colors.greenDeep,
          ),
        ),
      ),
    );
    final redeem = FilledButton(
      key: const ValueKey('wallet-redeem-rewards'),
      onPressed: onRedeem,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      child: const Text('Redeem rewards', textAlign: TextAlign.center),
    );
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: context.accentSoft,
                child: Text(
                  initials.isEmpty ? '?' : initials,
                  style: TextStyle(
                    color: context.accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.displayName,
                      style: TextStyle(
                        color: context.colors.ink,
                        fontSize: 18,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Tooltip(
                      message: 'View tier details',
                      child: TextButton(
                        onPressed: () => showEcoDialog<void>(
                          context: context,
                          builder: (_) => _TierDetailsDialog(
                            currentTier: tier,
                            lifetimeEarnedPoints: account.lifetimeEarnedPoints,
                            store: store,
                            owner: owner,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: medal,
                          backgroundColor: medal.withValues(alpha: 0.08),
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          textStyle: const TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.workspace_premium_outlined,
                              size: 16,
                              color: medal,
                            ),
                            const SizedBox(width: 5),
                            Flexible(child: Text('Level: $level')),
                            const SizedBox(width: 8),
                            Icon(Icons.info_outline, size: 15, color: medal),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Available points',
                      style: TextStyle(
                        color: context.colors.greenDeep,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.panel,
                              border: Border.all(
                                color: context.colors.green.withValues(
                                  alpha: .30,
                                ),
                              ),
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                            ),
                            child: balance,
                          ),
                        ),
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * .52,
                          ),
                          child: redeem,
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Tooltip(
                  message: earnedExplanation,
                  child: TextButton(
                    key: const ValueKey('earned-points-info'),
                    onPressed: () => showEcoDialog<void>(
                      context: context,
                      builder: (context) => EcoDialog(
                        constraints: const BoxConstraints.tightFor(width: 560),
                        title: const Text('Total earned points'),
                        content: _RewardSessionContent(
                          store: store,
                          owner: owner,
                          child: SingleChildScrollView(
                            child: Text(earnedExplanation),
                          ),
                        ),
                        actions: [
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Got it'),
                          ),
                        ],
                      ),
                    ),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: EdgeInsets.zero,
                      alignment: Alignment.centerLeft,
                      foregroundColor: context.colors.ink,
                      textStyle: const TextStyle(
                        fontFamily: 'Roboto',
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Flexible(
                          child: Text(
                            'Total earned points',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: context.colors.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  account.lifetimeEarnedPoints == null
                      ? 'Not available yet'
                      : '${account.lifetimeEarnedPoints} points',
                  key: const ValueKey('lifetime-earned-points'),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Informational copy for the approved thresholds in reward_tiers_20261105.sql.
/// The actual current level always comes from the server, never this display.
class _TierDetailsDialog extends StatelessWidget {
  const _TierDetailsDialog({
    required this.currentTier,
    required this.lifetimeEarnedPoints,
    required this.store,
    required this.owner,
  });
  final String currentTier;
  final int? lifetimeEarnedPoints;
  final RewardStore store;
  final String? owner;

  @override
  Widget build(BuildContext context) => EcoDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: const Text('How reward levels work'),
    content: _RewardSessionContent(
      store: store,
      owner: owner,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RewardTierJourney(
              currentTier: currentTier,
              lifetimeEarnedPoints: lifetimeEarnedPoints,
            ),
            const SizedBox(height: 18),
            RewardTierBenefitsDetails(store: store),
            const SizedBox(height: 18),
            const Text(
              'Your level reflects the points you have earned from verified, '
              'eligible activities across EcoCycle over time. Each customer '
              'progresses individually; this is not a leaderboard.',
            ),
            const SizedBox(height: 18),
            const Divider(),
            const Text(
              'What counts?',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Verified eligible activity earnings count towards your level. '
              'Earn through accepted Smart Bin disposals and eligible Marketplace purchases. '
              'Purchase points become available after the seven-day return window.',
            ),
            const SizedBox(height: 14),
            const Text(
              'When you use points',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Redeeming a voucher reduces your available points but does not '
              'lower your level. Reversed earnings are removed from the qualifying '
              'total and may lower your level.',
            ),
            const SizedBox(height: 14),
            const Text(
              'Example: earn 150 points to reach Silver. Redeeming vouchers '
              'reduces your available balance, while you remain Silver.',
            ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Got it'),
      ),
    ],
  );
}
