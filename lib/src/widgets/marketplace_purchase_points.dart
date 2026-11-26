import 'dart:async';
import 'package:flutter/material.dart';
import '../models/marketplace_purchase_points.dart';
import '../models/service_flow_data.dart' show formatMalaysiaDayTime;
import '../services/reward_store.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'app_confirmation.dart';
import 'app_notice.dart';

class MarketplacePurchasePointsCard extends StatefulWidget {
  const MarketplacePurchasePointsCard({
    super.key,
    required this.orderId,
    required this.store,
    this.onDemoWindowEnded,
    this.refreshVersion = 0,
  });
  final String orderId;
  final RewardStore store;
  final int refreshVersion;
  final VoidCallback? onDemoWindowEnded;
  @override
  State<MarketplacePurchasePointsCard> createState() =>
      _MarketplacePurchasePointsCardState();
}

class _MarketplacePurchasePointsCardState
    extends State<MarketplacePurchasePointsCard> {
  late Future<MarketplacePurchasePoints?> request;
  late StreamSubscription<String?> auth;
  late String? owner;
  final confirmationChanges = ValueNotifier<int>(0);
  int epoch = 0;
  bool busy = false, notifiedSkip = false;

  bool current(int version, String? user, String order) =>
      mounted &&
      version == epoch &&
      user != null &&
      owner == user &&
      widget.store.userId == user &&
      widget.orderId == order;

  void notifySkipped(
    MarketplacePurchasePoints? value,
    int version,
    String? user,
    String order,
  ) {
    if (value?.demoWaitSkippedAt == null ||
        notifiedSkip ||
        !current(version, user, order)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!notifiedSkip && current(version, user, order)) {
        notifiedSkip = true;
        widget.onDemoWindowEnded?.call();
      }
    });
  }

  Future<MarketplacePurchasePoints?> load() async {
    final version = epoch,
        user = owner,
        order = widget.orderId,
        store = widget.store;
    final value = await store.purchasePoints(order);
    notifySkipped(value, version, user, order);
    return value;
  }

  void refresh() => setState(() {
    epoch++;
    request = load();
  });

  Future<void> skipWait(MarketplacePurchasePoints value) async {
    final store = widget.store;
    if (busy ||
        !value.canSkipDemoWait ||
        store is! MarketplacePurchaseDemoStore) {
      return;
    }
    final version = epoch, user = owner, order = widget.orderId;
    setState(() => busy = true);
    try {
      final confirmed = await showEcoConfirmation(
        context: context,
        title: 'Skip the seven-day wait?',
        target: '${value.points} purchase points',
        subtitle: 'Demo purchase',
        message:
            'This demo credits ${value.points} point${value.points == 1 ? '' : 's'} to your normal Rewards wallet now and ends the return window for this order. Its recorded delivery date stays unchanged.',
        confirmLabel: 'Confirm skip',
        canConfirm: () => current(version, user, order),
        changes: confirmationChanges,
      );
      if (confirmed != true || !current(version, user, order)) return;
      final result = await (store as MarketplacePurchaseDemoStore)
          .skipPurchaseWait(order);
      if (!mounted || !current(version, user, order)) return;
      if (result.orderId != order ||
          result.state != 'credited' ||
          result.demoWaitSkippedAt == null) {
        throw const RewardException(
          'The demo result could not be confirmed. Refresh purchase points before trying again.',
        );
      }
      setState(() {
        request = Future.value(result);
      });
      notifySkipped(result, version, user, order);
      await AppNotice.show(
        context,
        '${result.points} point${result.points == 1 ? ' was' : 's were'} added to your Rewards wallet.',
        title: 'Points credited successfully!',
        kind: NoticeKind.success,
      );
    } catch (error) {
      if (mounted && current(version, user, order)) {
        await AppNotice.show(
          context,
          rewardErrorMessage(error),
          title: 'Demo release unsuccessful',
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (current(version, user, order)) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    owner = widget.store.userId;
    request = load();
    bindAccount();
  }

  void bindAccount() {
    auth = widget.store.accountChanges.listen((id) {
      if (mounted && id != owner) {
        setState(() {
          owner = null;
          epoch++;
          busy = false;
        });
        confirmationChanges.value++;
      }
    });
  }

  @override
  void didUpdateWidget(MarketplacePurchasePointsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId ||
        oldWidget.store != widget.store) {
      if (oldWidget.store != widget.store) {
        auth.cancel();
        owner = widget.store.userId;
        bindAccount();
      }
      epoch++;
      busy = false;
      notifiedSkip = false;
      request = load();
      // A parent can change the selected order while the root dialog is open.
      // Notify that separate route after the current build has finished.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          confirmationChanges.value++;
        }
      });
    } else if (!busy && oldWidget.refreshVersion != widget.refreshVersion) {
      epoch++;
      request = load();
    }
  }

  @override
  void dispose() {
    auth.cancel();
    confirmationChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (owner == null || owner != widget.store.userId) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<MarketplacePurchasePoints?>(
      future: request,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        if (snapshot.hasError) {
          return TextButton.icon(
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry purchase points'),
          );
        }
        final value = snapshot.data;
        if (value == null) return const SizedBox.shrink();
        final title = switch (value.state) {
          'credited' =>
            '${value.points} point${value.points == 1 ? '' : 's'} earned',
          'cancelled' => 'Purchase points cancelled',
          'no_points' => 'No purchase points',
          _ => '${value.points} point${value.points == 1 ? '' : 's'} pending',
        };
        final message = switch (value.state) {
          'credited' => 'Added to your Rewards wallet.',
          'cancelled' => 'Cancelled or refunded orders do not earn points.',
          'no_points' => 'This order does not qualify for purchase points.',
          _ when value.holdForReturn =>
            'Points are on hold while your return or refund is being reviewed.',
          _ when value.eligibleAt == null =>
            'Points become available after delivery and the seven-day return window.',
          _ =>
            'Available after ${formatMalaysiaDayTime(value.eligibleAt!.toLocal())}, once any return or refund is resolved.',
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SurfaceCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.stars_outlined, color: context.colors.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh purchase points',
                            onPressed: busy ? null : refresh,
                            icon: const Icon(Icons.refresh, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        message,
                        style: TextStyle(color: context.colors.muted),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${value.pointsPerRm10} ${value.pointsPerRm10 == 1 ? 'point' : 'points'} per RM10 of products after discounts.',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.muted,
                        ),
                      ),
                      if (value.demoWaitSkippedAt != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Demo waiting period skipped.',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.colors.muted,
                          ),
                        ),
                      ],
                      if (value.state == 'pending' &&
                          value.demoSkipAvailable &&
                          widget.store is MarketplacePurchaseDemoStore) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const Key('skip-purchase-wait-demo'),
                          onPressed: !busy && value.canSkipDemoWait
                              ? () => skipWait(value)
                              : null,
                          icon: const Icon(Icons.science_outlined, size: 18),
                          label: Text(
                            busy ? 'Checking demo…' : 'Skip 7 days (demo)',
                          ),
                        ),
                        if (!value.canSkipDemoWait)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              value.holdForReturn
                                  ? 'Resolve the return or refund before trying this demo.'
                                  : value.eligibleAt == null
                                  ? 'Complete delivery first to try this demo.'
                                  : 'Refresh this order to check demo availability.',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.colors.muted,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
