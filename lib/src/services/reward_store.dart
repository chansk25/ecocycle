import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/reward_data.dart';

abstract class RewardStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<RewardAccount> wallet();
  Future<RewardPage<RewardTransaction>> history(
    String accountId, {
    RewardTransaction? before,
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  });
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  });
  Future<RewardPage<RewardRule>> rules({RewardRule? before});
  Future<void> createRule(Map<String, dynamic> rule);
  Future<void> setRuleActive(String ruleId, bool active);
  Future<void> saveRule(Map<String, dynamic> rule, {RewardRule? existing});
  Future<void> changeRuleState(RewardRule rule, bool active);
  Future<void> deleteRule(RewardRule rule);
}

class SupabaseRewardStore implements RewardStore {
  SupabaseRewardStore(this.client);
  final SupabaseClient client;
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((_) => userId).distinct();

  Future<dynamic> _rpc(
    String name, [
    Map<String, dynamic> params = const {},
  ]) async {
    final owner = userId;
    if (owner == null) {
      throw const RewardException('Please sign in to view rewards.');
    }
    final result = await client.rpc(name, params: params);
    if (userId != owner) {
      throw const RewardException('Your account changed. Please reload.');
    }
    return result;
  }

  @override
  Future<RewardAccount> wallet() async => RewardAccount.fromMap(
    Map<String, dynamic>.from(await _rpc('get_reward_wallet') as Map),
  );
  @override
  Future<RewardPage<RewardTransaction>> history(
    String accountId, {
    RewardTransaction? before,
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  }) async {
    final data =
        await _rpc('get_reward_history', {
              'p_account_id': accountId,
              'p_before_at': before?.createdAt.toUtc().toIso8601String(),
              'p_before_id': before?.rewardTransactionId,
              'p_source': source,
              'p_type': type,
              'p_from': from?.toUtc().toIso8601String(),
              'p_to': to?.toUtc().toIso8601String(),
              'p_limit': 20,
            })
            as Map;
    return _page(data['rows'] as List, RewardTransaction.fromMap);
  }

  @override
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  }) async {
    if (limit < 1 || limit > 50 || search.trim().length > 200) {
      throw const RewardException('Check the customer search and try again.');
    }
    final rows =
        await _rpc('admin_search_reward_accounts', {
              'p_search': search.trim(),
              'p_after': after,
              'p_limit': limit,
            }).timeout(const Duration(seconds: 15))
            as List;
    return RewardPage(
      rows
          .take(limit)
          .map(
            (r) => RewardAccount.fromMap(Map<String, dynamic>.from(r as Map)),
          )
          .toList(),
      rows.length > limit,
    );
  }

  @override
  Future<RewardPage<RewardRule>> rules({RewardRule? before}) async => _page(
    await _rpc('admin_list_reward_rules', {
          'p_before': before?.createdAt.toUtc().toIso8601String(),
          'p_before_id': before?.ruleId,
          'p_limit': 20,
        })
        as List,
    RewardRule.fromMap,
  );
  @override
  Future<void> createRule(Map<String, dynamic> rule) async {
    await _rpc('admin_create_reward_rule', {'p_rule': rule});
  }

  @override
  Future<void> setRuleActive(String ruleId, bool active) async {
    await _rpc('admin_set_reward_rule_active', {
      'p_rule_id': ruleId,
      'p_active': active,
    });
  }

  @override
  Future<void> saveRule(
    Map<String, dynamic> rule, {
    RewardRule? existing,
  }) async {
    await _rpc('admin_save_reward_rule', {
      'p_rule': rule,
      'p_rule_id': existing?.ruleId,
      'p_expected': existing?.toMap(),
    });
  }

  @override
  Future<void> changeRuleState(RewardRule rule, bool active) async {
    await _rpc('admin_change_reward_rule_state', {
      'p_rule_id': rule.ruleId,
      'p_active': active,
      'p_expected': rule.toMap(),
    });
  }

  @override
  Future<void> deleteRule(RewardRule rule) async {
    await _rpc('admin_delete_reward_rule', {
      'p_rule_id': rule.ruleId,
      'p_expected': rule.toMap(),
    });
  }

  RewardPage<T> _page<T>(List rows, T Function(Map<String, dynamic>) parse) =>
      RewardPage(
        rows
            .take(20)
            .map((r) => parse(Map<String, dynamic>.from(r as Map)))
            .toList(),
        rows.length > 20,
      );
}

class RewardException implements Exception {
  const RewardException(this.message);
  final String message;
}

String rewardErrorMessage(Object error) {
  if (error is RewardException) return error.message;
  if (error is PostgrestException) {
    if (['PGRST202', 'PGRST205', '42P01', '42883'].contains(error.code)) {
      return 'Rewards are not available yet. Your existing points have not been changed.';
    }
    if (error.message.contains('Not enough reward points')) {
      return 'You do not have enough points for this voucher.';
    }
    if (error.message.contains('Voucher is unavailable')) {
      return 'This voucher is unavailable or expired. Refresh and choose another.';
    }
    if (error.code == '42501') {
      return 'Your account does not have access to these rewards.';
    }
    if (error.message.contains('overlaps')) {
      return 'Another active rule already covers this category and period.';
    }
    if (error.message.contains('Use a new rule key')) {
      return 'This rule was deleted. Use a different rule key for a new rule.';
    }
    if (error.code == '40001') {
      return 'This rule changed. Refresh the page and try again.';
    }
    if (error.message.contains('rule key already exists')) {
      return 'This rule already exists. Use Edit rule to change it.';
    }
    if (error.message.contains('Administrator required')) {
      return 'An active administrator account is required.';
    }
    if (error.message.contains('Active customer')) {
      return 'An active customer account is required.';
    }
    if (error.code == '23514' ||
        error.code == '23502' ||
        error.code == '22007') {
      return 'Check the rule values and dates, then try again.';
    }
  }
  return 'Unable to load or save rewards. Please try again.';
}
