import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/reward_data.dart';
import '../models/reward_voucher_data.dart';
import '../models/reward_tier_benefits.dart';
import 'reward_store.dart';

abstract class RewardVoucherStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<RewardPage<RewardOffer>> offers({String? after});
  Future<RewardPage<RewardVoucher>> vouchers({String? after});
  Future<String> redeem(String offerId, {RewardBenefitQuote? quote});
}

abstract class AdminRewardOfferStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<RewardPage<RewardOffer>> offers({String? after});

  /// Creates an offer and publishes it for customer redemption.
  Future<void> createOffer(Map<String, dynamic> offer);
  Future<void> editOffer(RewardOffer offer, Map<String, dynamic> data);
  Future<void> publishOffer(RewardOffer offer, bool active);
  Future<void> deleteOffer(RewardOffer offer);
}

class SupabaseRewardVoucherStore
    implements RewardVoucherStore, AdminRewardOfferStore {
  SupabaseRewardVoucherStore(this.client);
  final SupabaseClient client;
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((_) => userId).distinct();
  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null) {
      throw const RewardException('Please sign in to view rewards.');
    }
    final result = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 15));
    if (client.auth.currentUser?.id != owner) {
      throw const RewardException('Your account changed. Please reload.');
    }
    return result;
  }

  RewardPage<T> _page<T>(dynamic data, T Function(Map<String, dynamic>) parse) {
    final rows = data as List;
    return RewardPage(
      rows
          .take(20)
          .map((m) => parse(Map<String, dynamic>.from(m as Map)))
          .toList(),
      rows.length > 20,
    );
  }

  @override
  Future<RewardPage<RewardOffer>> offers({String? after}) async => _page(
    await _rpc('get_reward_catalogue', {'p_after': after}),
    RewardOffer.fromMap,
  );
  @override
  Future<RewardPage<RewardVoucher>> vouchers({String? after}) async => _page(
    await _rpc('get_my_reward_vouchers', {'p_after': after}),
    RewardVoucher.fromMap,
  );
  @override
  Future<String> redeem(String offerId, {RewardBenefitQuote? quote}) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null) {
      throw const RewardException('Please sign in to redeem rewards.');
    }
    final preferences = await SharedPreferences.getInstance();
    final storageKey = 'ecocycle.reward-redemption.v1.$owner.$offerId';
    final key = preferences.getString(storageKey) ?? const Uuid().v4();
    if (!await preferences.setString(storageKey, key)) {
      throw const RewardException(
        'Could not save the redemption request. Please try again.',
      );
    }
    if (client.auth.currentUser?.id != owner) {
      throw const RewardException('Your account changed. Please reload.');
    }
    final id =
        await _rpc(
              quote == null
                  ? 'redeem_reward_offer'
                  : 'redeem_reward_offer_with_benefit',
              {
                'p_offer_id': offerId,
                'p_key': key,
                if (quote != null) ...{
                  'p_expected_points': quote.pointsCost,
                  'p_expected_revision': quote.policyRevision,
                  'p_expected_tier': quote.tierLevel,
                },
              },
            )
            as String;
    // A lost/timed-out response preserves the same request key across restarts.
    await preferences.remove(storageKey);
    return id;
  }

  @override
  Future<void> createOffer(Map<String, dynamic> offer) async {
    final owner = userId;
    final id =
        await _rpc('admin_save_reward_offer', {'p_offer': offer}) as String;
    try {
      if (userId != owner) {
        throw const RewardException('Your account changed. Please reload.');
      }
      await _rpc('admin_publish_reward_offer', {
        'p_offer_id': id,
        'p_active': true,
      });
    } catch (_) {
      throw const RewardException(
        'Voucher saved, but publishing could not be confirmed. Refresh the catalogue and check its status before trying again.',
      );
    }
  }

  @override
  Future<void> publishOffer(RewardOffer offer, bool active) async {
    await _rpc('admin_change_reward_offer_state', {
      'p_offer_id': offer.offerId,
      'p_active': active,
      'p_expected': offer.toMap(),
    });
  }

  @override
  Future<void> editOffer(RewardOffer offer, Map<String, dynamic> data) async {
    await _rpc('admin_save_reward_offer', {
      'p_offer': data,
      'p_offer_id': offer.offerId,
      'p_expected': offer.toMap(),
    });
  }

  @override
  Future<void> deleteOffer(RewardOffer offer) async {
    await _rpc('admin_delete_reward_offer', {
      'p_offer_id': offer.offerId,
      'p_expected': offer.toMap(),
    });
  }
}
