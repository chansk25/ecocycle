import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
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
  @override
  Future<RewardPage<RewardOffer>> offers({String? after}) async =>
      RewardPage(catalogue, false);
  @override
  Future<RewardPage<RewardVoucher>> vouchers({String? after}) async =>
      RewardPage(owned, false);
  @override
  Future<String> redeem(String offerId) async {
    redemptions++;
    if (pending != null) await pending!.future;
    if (failure != null) throw failure!;
    rewards.account = RewardAccount.fromMap(
      walletRow(points: rewards.account.totalPoints - 500),
    );
    owned = [RewardVoucher.fromMap(voucherRow())];
    return 'voucher-1';
  }
}
