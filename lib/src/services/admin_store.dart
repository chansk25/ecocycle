import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/admin_data.dart';
import '../models/smart_bin_report_data.dart';
import 'error_messages.dart';

/// Admin workspace: accounts, pricing, reports, audit trail and security
/// (admin_operations_setup.sql). Every change is checked again by the server.
abstract class AdminStore {
  /// The signed-in admin, who cannot change their own role or status.
  String? get currentUserId;
  Future<bool> isOwnerAdmin();
  Future<List<AdminUser>> loadUsers();
  Future<void> setUserRole(String userId, String role);
  Future<void> setUserStatus(String userId, bool active);

  Future<List<PricingRule>> loadPricingRules();
  Future<void> setConditionFactor(PricingRule rule, double factor);
  Future<List<PriceReference>> searchCatalog(String query);
  Future<void> updatePriceReference(int referenceId, double price, bool active);

  Future<ReportSummary> reportSummary(
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  });
  Future<SmartBinReportSummary> smartBinReportSummary(
    DateTime from,
    DateTime to,
  );
  Future<List<Map<String, dynamic>>> reportRows(
    String kind,
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  });
  Future<List<AuditEntry>> loadAudit();

  Future<SecurityOverview> securityOverview();
  Future<void> setDemoMode(bool enabled);
}

String _day(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

class SupabaseAdminStore implements AdminStore {
  const SupabaseAdminStore(this._client);

  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Future<bool> isOwnerAdmin() async {
    _signedIn();
    return await _client.rpc('is_owner_admin') == true;
  }

  void _signedIn() {
    if (_client.auth.currentUser == null) {
      throw const AdminException('Please log in again.');
    }
  }

  @override
  Future<List<AdminUser>> loadUsers() async {
    _signedIn();
    final rows = await _client
        .from('profiles')
        .select(
          'id,display_name,email,phone,role,status,created_at,last_login_at,'
          'deleted_at,privacy_accepted_at,'
          'admin:admin!admin_user_id_fkey(admin_id,user_id,admin_role,permission_level,status)',
        )
        .order('created_at', ascending: false)
        .limit(500);
    return rows.map(AdminUser.fromMap).toList();
  }

  @override
  Future<void> setUserRole(String userId, String role) async {
    _signedIn();
    await _client.rpc(
      'admin_set_user_role',
      params: {'p_user_id': userId, 'p_role': role},
    );
  }

  @override
  Future<void> setUserStatus(String userId, bool active) async {
    _signedIn();
    await _client.rpc(
      'admin_set_user_status',
      params: {'p_user_id': userId, 'p_active': active},
    );
  }

  @override
  Future<List<PricingRule>> loadPricingRules() async {
    _signedIn();
    final rows = await _client
        .from('appraisal_condition_rule')
        .select('condition_key,answer_key,factor')
        .eq('rule_version', 2)
        .order('condition_key', ascending: true)
        .order('factor', ascending: false);
    return rows.map(PricingRule.fromMap).toList();
  }

  @override
  Future<void> setConditionFactor(PricingRule rule, double factor) async {
    _signedIn();
    await _client.rpc(
      'admin_set_condition_factor',
      params: {
        'p_condition_key': rule.conditionKey,
        'p_answer_key': rule.answerKey,
        'p_factor': factor,
      },
    );
  }

  @override
  Future<List<PriceReference>> searchCatalog(String query) async {
    _signedIn();
    var request = _client
        .from('appraisal_price_reference')
        .select(
          'reference_id,category,brand,model,capacity,trade_in_reference_rm,'
          'active,source_month',
        );
    // Every word must match the brand, model or capacity.
    final words = query
        .trim()
        .replaceAll(RegExp(r'[%_,()*"\\]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(4);
    if (words.isNotEmpty) {
      final groups = [
        for (final word in words)
          'or(brand.ilike."%$word%",model.ilike."%$word%",'
              'capacity.ilike."%$word%")',
      ];
      request = request.or('and(${groups.join(',')})');
    }
    final rows = await request
        .order('brand', ascending: true)
        .order('model', ascending: true)
        .order('capacity', ascending: true)
        .limit(60);
    return rows.map(PriceReference.fromMap).toList();
  }

  @override
  Future<void> updatePriceReference(
    int referenceId,
    double price,
    bool active,
  ) async {
    _signedIn();
    await _client.rpc(
      'admin_update_price_reference',
      params: {
        'p_reference_id': referenceId,
        'p_trade_in_reference_rm': price,
        'p_active': active,
      },
    );
  }

  @override
  Future<SmartBinReportSummary> smartBinReportSummary(
    DateTime from,
    DateTime to,
  ) async {
    _signedIn();
    final owner = currentUserId;
    try {
      final result = await _client.rpc(
        'admin_smart_bin_report_summary',
        params: {'p_from': _day(from), 'p_to': _day(to)},
      );
      if (currentUserId != owner) {
        throw const AdminException('Your account changed. Please refresh.');
      }
      return SmartBinReportSummary.fromMap(
        Map<String, dynamic>.from(result as Map),
      );
    } on PostgrestException catch (error) {
      if (isMissingDatabaseSetup(error)) {
        throw const AdminException(
          'Smart Bin and reward reporting is not available yet. The reporting database update needs to be installed.',
        );
      }
      rethrow;
    }
  }

  @override
  Future<ReportSummary> reportSummary(
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  }) async {
    _signedIn();
    final owner = currentUserId;
    final result = await _client.rpc(
      'admin_scoped_report_summary',
      params: {
        'p_from': _day(from),
        'p_to': _day(to),
        'p_include_demo': includeDemo,
      },
    );
    if (currentUserId != owner) {
      throw const AdminException('Your account changed. Please refresh.');
    }
    return ReportSummary.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<List<Map<String, dynamic>>> reportRows(
    String kind,
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  }) async {
    _signedIn();
    if (smartBinReportKinds.containsKey(kind)) {
      final owner = currentUserId;
      final rows = <Map<String, dynamic>>[];
      String? cursor;
      while (true) {
        final result = await _readSmartBinReport(
          'admin_smart_bin_report_rows',
          params: {
            'p_kind': kind,
            'p_from': _day(from),
            'p_to': _day(to),
            'p_after': cursor,
          },
        );
        if (currentUserId != owner) {
          throw const AdminException('Your account changed. Please try again.');
        }
        final page = (result as List).cast<Map<String, dynamic>>();
        rows.addAll(page.take(500));
        if (page.length <= 500) return rows;
        final next = page[499]['_cursor'] as String;
        if (next == cursor) {
          throw const AdminException(
            'The report could not finish. Please try again.',
          );
        }
        cursor = next;
      }
    }
    final owner = currentUserId;
    // These two follow the "Include Sandbox payments" switch.
    final scoped = kind == 'orders' || kind == 'resale';
    final result = await _client.rpc(
      switch (kind) {
        'orders' => 'admin_scoped_order_rows',
        'resale' => 'admin_resale_margin_rows',
        _ => 'admin_report_rows',
      },
      params: {
        if (!scoped) 'p_kind': kind,
        if (scoped) 'p_include_demo': includeDemo,
        'p_from': _day(from),
        'p_to': _day(to),
      },
    );
    if (currentUserId != owner) {
      throw const AdminException('Your account changed. Please refresh.');
    }
    return [
      for (final row in (result as List?) ?? const [])
        Map<String, dynamic>.from(row as Map),
    ];
  }

  Future<dynamic> _readSmartBinReport(
    String function, {
    required Map<String, dynamic> params,
  }) async {
    try {
      return await _client.rpc(function, params: params);
    } on PostgrestException catch (error) {
      if (isMissingDatabaseSetup(error)) {
        throw const AdminException(
          'Smart Bin and reward reporting is not available yet. The reporting database update needs to be installed.',
        );
      }
      rethrow;
    }
  }

  @override
  Future<List<AuditEntry>> loadAudit() async {
    _signedIn();
    final owner = currentUserId;
    final rows = await _client
        .from('audit_log')
        .select(
          'audit_id,action,target_type,target_id,summary,created_at,actor_role,'
          'actor:profiles(display_name)',
        )
        .order('created_at', ascending: false)
        .limit(300);
    if (currentUserId != owner) {
      throw const AdminException('Your account changed. Please refresh.');
    }
    return rows.map(AuditEntry.fromMap).toList();
  }

  @override
  Future<SecurityOverview> securityOverview() async {
    _signedIn();
    final result = await _client.rpc('admin_security_overview');
    return SecurityOverview.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> setDemoMode(bool enabled) async {
    _signedIn();
    await _client.rpc('admin_set_demo_mode', params: {'p_enabled': enabled});
  }
}

class AdminException implements Exception {
  const AdminException(this.message);
  final String message;
}

bool _missingColumn(Object error) =>
    error is PostgrestException &&
    (error.code == '42703' || error.message.contains('42703'));

String adminErrorMessage(Object error) {
  if (error is AdminException) return error.message;
  if (isMissingDatabaseSetup(error) || _missingColumn(error)) {
    return setupMessage('Admin tools', 'admin_operations_setup.sql');
  }
  return friendlyErrorMessage(error);
}
