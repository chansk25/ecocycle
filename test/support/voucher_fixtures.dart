import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/models/reward_tier_benefits.dart';
import 'package:ecocycle/src/services/reward_voucher_store.dart';
import 'reward_fixtures.dart';

Map<String, dynamic> offerRow({String id = 'offer-1', int cost = 500}) => {
  'offer_id': id,
  'offer_key': 'rm5',
  'version': 1,
  'title': 'RM5 Marketplace voucher',
  'reward_kind': 'marketplace_discount',
  'points_cost': cost,
  'discount_cents': 500,
  'minimum_spend_cents': 700,
  'validity_days': 30,
  'stock_limit': 10,
  'redeemed_count': 0,
  'is_active': true,
  'available_from': '2026-01-01T00:00:00Z',
  'available_to': null,
  'terms': 'One voucher per order.',
  'created_by': 'admin-fixture',
  'created_at': '2026-01-01T00:00:00Z',
};
Map<String, dynamic> voucherRow() => {
  'redemption_id': 'voucher-1',
  'reward_account_id': 'wallet-a',
  'offer_id': 'offer-1',
  'reward_transaction_id': 'movement-1',
  'idempotency_key': 'request-1',
  'redemption_status': 'issued',
  'issued_at': '2026-01-01T00:00:00Z',
  'expires_at': '2099-01-01T00:00:00Z',
  'used_at': null,
  'display_status': 'issued',
  'offer': offerRow(),
};

class MemoryVoucherStore implements RewardVoucherStore {
  MemoryVoucherStore(this.rewards);
  final MemoryRewardStore rewards;
  @override
  String? get userId => rewards.userId;
  @override
  Stream<String?> get accountChanges => rewards.accountChanges;
  List<RewardOffer> catalogue = [RewardOffer.fromMap(offerRow())];
  List<RewardVoucher> owned = [];
  Completer<void>? pending;
  Object? failure;
  int redemptions = 0;
  RewardBenefitQuote? lastQuote;
  @override
  Future<RewardPage<RewardOffer>> offers({String? after}) async =>
      RewardPage(catalogue, false);
  @override
  Future<RewardPage<RewardVoucher>> vouchers({String? after}) async =>
      RewardPage(owned, false);
  @override
  Future<String> redeem(String offerId, {RewardBenefitQuote? quote}) async {
    redemptions++;
    lastQuote = quote;
    if (pending != null) await pending!.future;
    if (failure != null) throw failure!;
    rewards.account = RewardAccount.fromMap({
      ...walletRow(
        points: rewards.account.totalPoints - (quote?.pointsCost ?? 500),
      ),
      'tier_level': rewards.account.tierLevel,
      'lifetime_earned_points': rewards.account.lifetimeEarnedPoints,
    });
    owned = [RewardVoucher.fromMap(voucherRow())];
    return 'voucher-1';
  }
}

class MemoryAdminOfferStore extends MemoryVoucherStore
    implements AdminRewardOfferStore {
  MemoryAdminOfferStore(super.rewards);
  final createdOffers = <Map<String, dynamic>>[];
  final publicationChanges = <(String, bool)>[];
  final editedOffers = <(RewardOffer, Map<String, dynamic>)>[];
  final deletedOffers = <RewardOffer>[];
  int offerLoads = 0;
  @override
  Future<RewardPage<RewardOffer>> offers({String? after}) async {
    offerLoads++;
    if (failure != null) throw failure!;
    return RewardPage(catalogue, false);
  }

  @override
  Future<void> createOffer(Map<String, dynamic> offer) async {
    if (failure != null) throw failure!;
    createdOffers.add(offer);
    catalogue = [
      ...catalogue,
      RewardOffer.fromMap({
        ...offerRow(id: 'created-${createdOffers.length}'),
        ...offer,
        'is_active': true,
      }),
    ];
  }

  @override
  Future<void> publishOffer(RewardOffer original, bool active) async {
    if (failure != null) throw failure!;
    final id = original.offerId;
    publicationChanges.add((id, active));
    catalogue = catalogue
        .map(
          (offer) => offer.offerId != id
              ? offer
              : RewardOffer.fromMap({...offer.toMap(), 'is_active': active}),
        )
        .toList();
  }

  @override
  Future<void> editOffer(RewardOffer offer, Map<String, dynamic> data) async {
    if (pending != null) await pending!.future;
    if (failure != null) throw failure!;
    editedOffers.add((offer, data));
    catalogue = catalogue
        .map(
          (o) => o.offerId == offer.offerId
              ? RewardOffer.fromMap({
                  ...offer.toMap(),
                  ...data,
                  'version': offer.version + 1,
                })
              : o,
        )
        .toList();
  }

  @override
  Future<void> deleteOffer(RewardOffer offer) async {
    if (failure != null) throw failure!;
    deletedOffers.add(offer);
    catalogue = catalogue.where((o) => o.offerId != offer.offerId).toList();
  }
}
