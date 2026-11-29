import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/reward_data.dart';
import '../../models/reward_voucher_data.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/owned_voucher_card.dart';

class RedeemRewardsPage extends StatefulWidget {
  const RedeemRewardsPage({
    super.key,
    required this.rewards,
    required this.vouchers,
    this.ownedOnly = false,
  });
  final RewardStore rewards;
  final RewardVoucherStore? vouchers;
  final bool ownedOnly;
  @override
  State<RedeemRewardsPage> createState() => _RedeemRewardsPageState();
}

class _RedeemRewardsPageState extends State<RedeemRewardsPage> {
  RewardAccount? account;
  List<RewardOffer> offers = [];
  List<RewardVoucher> owned = [];
  String? selected, error, owner;
  bool loading = false, busy = false, moreOffers = false, moreVouchers = false;
  int epoch = 0;
  late final StreamSubscription<String?> auth;
  @override
  void initState() {
    super.initState();
    owner = widget.rewards.userId;
    auth = widget.rewards.accountChanges.listen((id) {
      if (id == owner) return;
      owner = id;
      epoch++;
      setState(() {
        account = null;
        offers = [];
        owned = [];
        selected = null;
        loading = false;
        busy = false;
      });
      load();
    });
    load();
  }

  @override
  void dispose() {
    epoch++;
    auth.cancel();
    super.dispose();
  }

  Future<void> load({
    bool nextOffers = false,
    bool nextVouchers = false,
  }) async {
    if (loading || busy) return;
    if (widget.vouchers == null) {
      setState(
        () => error =
            'Voucher options are being configured. Redemption is not available yet.',
      );
      return;
    }
    final request = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final wallet = await widget.rewards.wallet().timeout(
        const Duration(seconds: 15),
      );
      final catalogue = nextVouchers
          ? null
          : await widget.vouchers!.offers(
              after: nextOffers ? offers.last.offerId : null,
            );
      final vouchers = nextOffers
          ? null
          : await widget.vouchers!.vouchers(
              after: nextVouchers ? owned.last.redemptionId : null,
            );
      if (!mounted || request != epoch) return;
      setState(() {
        account = wallet;
        if (catalogue != null) {
          offers = nextOffers ? [...offers, ...catalogue.rows] : catalogue.rows;
          moreOffers = catalogue.hasMore;
        }
        if (vouchers != null) {
          owned = nextVouchers ? [...owned, ...vouchers.rows] : vouchers.rows;
          moreVouchers = vouchers.hasMore;
        }
        if (!offers.any((o) => o.offerId == selected)) selected = null;
      });
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() => error = rewardErrorMessage(e));
      }
    }
    if (mounted && request == epoch) setState(() => loading = false);
  }

  Future<void> redeem(RewardOffer offer) async {
    final request = epoch, requestOwner = owner;
    final yes = await showEcoConfirmation(
      context: context,
      title: 'Redeem voucher?',
      target: offer.title,
      subtitle: '${offer.customerPointsCost} points',
      message:
          '${offer.customerPointsCost} points will be deducted.${offer.pointsSaved > 0 ? '\nLevel benefit: ${offer.pointsSaved} fewer points.' : ''}\nValid for ${offer.validityDays} days.\n${offer.terms}',
      confirmLabel: 'Confirm redemption',
      canConfirm: () =>
          mounted &&
          request == epoch &&
          owner == requestOwner &&
          !busy &&
          !loading,
    );
    if (yes != true ||
        !mounted ||
        request != epoch ||
        owner != requestOwner ||
        busy ||
        loading) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.vouchers!.redeem(offer.offerId, quote: offer.benefitQuote);
      if (!mounted || request != epoch) return;
      setState(() {
        selected = null;
        busy = false;
      });
      await load();
    } catch (e) {
      if (mounted && request == epoch) {
        setState(() {
          busy = false;
          error = rewardErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selection = offers.where((o) => o.offerId == selected).firstOrNull;
    final affordable =
        selection != null &&
        account != null &&
        account!.totalPoints >= selection.customerPointsCost &&
        selection.inStock;
    return AppPage(
      onRefresh: load,
      children: [
        ScreenTitle(
          title: widget.ownedOnly ? 'My vouchers' : 'Redeem rewards',
          subtitle: widget.ownedOnly
              ? 'Your redeemed vouchers and their status'
              : 'Choose a voucher for your next order',
          trailing: IconButton(
            tooltip: 'Refresh vouchers',
            onPressed: loading || busy ? null : load,
            icon: loading || busy
                ? const AppLoadingIndicator()
                : const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 16),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(error!, style: TextStyle(color: context.colors.red)),
          ),
        if (account != null) ...[
          if (!widget.ownedOnly) ...[
            SurfaceCard(
              color: context.colors.greenSoft,
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: context.colors.panel,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: Icon(
                      AppIcons.wallet,
                      color: context.colors.greenDeep,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Available to redeem',
                          style: TextStyle(
                            color: context.colors.greenDeep,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${account!.totalPoints} points',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            color: context.colors.greenDeep,
                            height: 1.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'Voucher options',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            if (offers.isEmpty && !loading)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('No vouchers are currently available.'),
              ),
            for (final offer in offers)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _VoucherOption(
                  offer: offer,
                  selected: selected == offer.offerId,
                  onPressed: busy || loading || !offer.inStock
                      ? null
                      : () => setState(() => selected = offer.offerId),
                ),
              ),
            if (moreOffers)
              OutlinedButton(
                style: ecoActionOutline(context),
                onPressed: loading || busy
                    ? null
                    : () => load(nextOffers: true),
                child: const Text('More options'),
              ),
            if (selection != null) ...[
              SurfaceCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (selection.pointsSaved > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          '${selection.benefitQuote!.tierLabel} benefit: ${selection.pointsSaved} fewer points (${selection.benefitQuote!.discountPercent}%).',
                          style: TextStyle(
                            color: context.colors.greenDeep,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    Text(
                      'Minimum order: RM ${(selection.minimumSpendCents / 100).toStringAsFixed(2)} · Valid ${selection.validityDays} days',
                    ),
                    Text(
                      selection.terms,
                      style: TextStyle(color: context.colors.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              onPressed: !affordable || busy || loading
                  ? null
                  : () => redeem(selection),
              icon: const Icon(Icons.redeem),
              label: Text(busy ? 'Redeeming…' : 'Redeem voucher'),
            ),
            if (selection != null && !affordable && selection.inStock)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('You do not have enough points for this voucher.'),
              ),
            const SizedBox(height: 20),
          ],
          if (!widget.ownedOnly)
            const Text(
              'My vouchers',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          if (owned.isEmpty && !loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('Your redeemed vouchers will appear here.'),
            ),
          for (final voucher in owned)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: OwnedVoucherCard(voucher: voucher),
            ),
          if (moreVouchers)
            OutlinedButton(
              style: ecoActionOutline(context),
              onPressed: loading || busy
                  ? null
                  : () => load(nextVouchers: true),
              child: const Text('More vouchers'),
            ),
        ],
      ],
    );
  }
}

class _VoucherOption extends StatelessWidget {
  const _VoucherOption({
    required this.offer,
    required this.selected,
    required this.onPressed,
  });

  final RewardOffer offer;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final accent = onPressed == null ? colors.muted : colors.greenDeep;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? colors.greenSoft : colors.panel,
          foregroundColor: colors.ink,
          disabledBackgroundColor: colors.panel,
          side: BorderSide(
            color: selected ? colors.green : colors.lineSoft,
            width: selected ? 1.5 : 1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: selected ? colors.green : colors.greenSoft,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Icon(
                selected ? Icons.check : Icons.confirmation_number_outlined,
                color: selected && onPressed != null ? colors.bg : accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(offer.title, style: const TextStyle(height: 1.25)),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 104),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: selected ? colors.panel : colors.rewardBalance,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: colors.green.withValues(alpha: .24),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${offer.customerPointsCost} pts',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        height: 1.15,
                      ),
                    ),
                    if (offer.pointsSaved > 0)
                      Text(
                        '${offer.pointsCost} pts',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          decoration: TextDecoration.lineThrough,
                          fontSize: 12,
                          color: colors.muted,
                        ),
                      ),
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
