/// Admin workspace data: accounts, pricing rules, reports, audit trail and
/// security overview (admin_operations_setup.sql).
library;

import 'service_flow_data.dart';

import 'smart_bin_report_data.dart';

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.parse(value.toString());

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

int _count(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

const accountRoles = <String, String>{
  'customer': 'Customer',
  'collector': 'Collector',
  'admin': 'Admin',
};

class AdminUser {
  const AdminUser({
    required this.id,
    required this.displayName,
    required this.email,
    required this.phone,
    required this.role,
    required this.status,
    required this.createdAt,
    this.lastLoginAt,
    this.deletedAt,
    this.privacyAcceptedAt,
    this.adminId,
    this.adminRole,
    this.permissionLevel,
    this.adminStatus,
  });

  factory AdminUser.fromMap(Map<String, dynamic> row) => AdminUser(
    id: row['id'] as String,
    displayName: (row['display_name'] as String?) ?? 'EcoCycle User',
    email: row['email'] as String?,
    phone: row['phone'] as String?,
    role: (row['role'] as String?) ?? 'customer',
    status: (row['status'] as String?) ?? 'active',
    createdAt: _date(row['created_at']) ?? DateTime.now(),
    lastLoginAt: _date(row['last_login_at']),
    deletedAt: _date(row['deleted_at']),
    privacyAcceptedAt: _date(row['privacy_accepted_at']),
    adminId: (row['admin'] as Map?)?['admin_id'] as String?,
    adminRole: (row['admin'] as Map?)?['admin_role'] as String?,
    permissionLevel: (row['admin'] as Map?)?['permission_level'] as String?,
    adminStatus: (row['admin'] as Map?)?['status'] as String?,
  );

  final String id;
  final String displayName;
  final String? email;
  final String? phone;
  final String role;
  final String status;
  final DateTime createdAt;
  final DateTime? lastLoginAt;
  final DateTime? deletedAt;
  final DateTime? privacyAcceptedAt;
  final String? adminId;
  final String? adminRole;
  final String? permissionLevel;
  final String? adminStatus;

  bool get isOwner =>
      role == 'admin' && adminRole == 'owner' && permissionLevel == 'owner';

  bool canBeManagedBy({required String? actorId, required bool owner}) =>
      actorId != null &&
      id != actorId &&
      !isDeleted &&
      !isOwner &&
      (role != 'admin' || owner);

  bool get isActive => status == 'active';
  bool get isDeleted => deletedAt != null;
  String get roleLabel => isOwner ? 'Owner admin' : accountRoles[role] ?? role;
  String get statusLabel => isDeleted
      ? 'Deleted'
      : status == 'invited'
      ? 'Pending activation'
      : isActive
      ? 'Active'
      : 'Inactive';
}

/// Plain names for the appraisal questions (appraisal_v2.sql).
const conditionQuestions = <String, String>{
  'unlocked': 'Account lock removed',
  'screen_condition': 'Screen',
  'body_condition': 'Body',
  'battery': 'Battery',
  'core_functions_ok': 'Sound, buttons and connectivity work',
  'cameras_ok': 'Cameras work',
  'biometric_ok': 'Fingerprint / face unlock works',
  'issue': 'Known issue',
};

String conditionAnswerLabel(String answer) => switch (answer) {
  'true' => 'Yes',
  'false' => 'No',
  _ =>
    answer.isEmpty
        ? answer
        : '${answer[0].toUpperCase()}${answer.substring(1).replaceAll('_', ' ')}',
};

class PricingRule {
  const PricingRule({
    required this.conditionKey,
    required this.answerKey,
    required this.factor,
  });

  factory PricingRule.fromMap(Map<String, dynamic> row) => PricingRule(
    conditionKey: row['condition_key'] as String,
    answerKey: row['answer_key'] as String,
    factor: _number(row['factor']),
  );

  final String conditionKey;
  final String answerKey;
  final double factor;

  String get question =>
      conditionQuestions[conditionKey] ?? conditionAnswerLabel(conditionKey);
  String get answer => conditionAnswerLabel(answerKey);
  String get key => '$conditionKey=$answerKey';
}

class PriceReference {
  const PriceReference({
    required this.id,
    required this.category,
    required this.brand,
    required this.model,
    required this.capacity,
    required this.tradeInReference,
    required this.active,
    this.sourceMonth,
  });

  factory PriceReference.fromMap(Map<String, dynamic> row) => PriceReference(
    id: _count(row['reference_id']),
    category: (row['category'] as String?) ?? '',
    brand: (row['brand'] as String?) ?? '',
    model: (row['model'] as String?) ?? '',
    capacity: (row['capacity'] as String?) ?? '',
    tradeInReference: _number(row['trade_in_reference_rm']),
    active: row['active'] as bool? ?? true,
    sourceMonth: _date(row['source_month']),
  );

  final int id;
  final String category;
  final String brand;
  final String model;
  final String capacity;
  final double tradeInReference;
  final bool active;
  final DateTime? sourceMonth;

  String get name => deviceDisplayName(brand, model, capacity);
}

/// Devices sold and paid for in the report period: what they sold for, what
/// they were bought for and what refurbishing them cost.
class ResaleMargin {
  const ResaleMargin({
    required this.devices,
    required this.sales,
    required this.buybackCost,
    required this.refurbishmentCost,
    required this.grossMargin,
    required this.withoutBuyback,
  });
  factory ResaleMargin.fromMap(Map<String, dynamic> row) => ResaleMargin(
    devices: _count(row['devices']),
    sales: _number(row['sales']),
    buybackCost: _number(row['buyback_cost']),
    refurbishmentCost: _number(row['refurbishment_cost']),
    grossMargin: _number(row['gross_margin']),
    withoutBuyback: _count(row['without_buyback']),
  );
  final int devices;
  final double sales, buybackCost, refurbishmentCost, grossMargin;

  /// Sold devices with no buyback record (demo listings); their buyback cost
  /// counts as zero.
  final int withoutBuyback;
}

class ReportSummary {
  const ReportSummary({
    required this.bookings,
    required this.bookingsByStatus,
    required this.collectionsCompleted,
    required this.buybackValue,
    required this.payoutsPaidCount,
    required this.payoutsPaidAmount,
    required this.payoutsPendingCount,
    required this.payoutsPendingAmount,
    required this.visitExceptions,
    required this.orders,
    required this.revenue,
    required this.refundsCount,
    required this.refundsAmount,
    required this.newCustomers,
    this.avgProcessRating,
    this.avgCollectorRating,
    this.resale,
  });

  factory ReportSummary.fromMap(Map<String, dynamic> row) => ReportSummary(
    bookings: _count(row['bookings']),
    bookingsByStatus: {
      for (final entry
          in ((row['bookings_by_status'] as Map?) ?? const {}).entries)
        '${entry.key}': _count(entry.value),
    },
    collectionsCompleted: _count(row['collections_completed']),
    buybackValue: _number(row['buyback_value']),
    payoutsPaidCount: _count(row['payouts_paid_count']),
    payoutsPaidAmount: _number(row['payouts_paid_amount']),
    payoutsPendingCount: _count(row['payouts_pending_count']),
    payoutsPendingAmount: _number(row['payouts_pending_amount']),
    visitExceptions: _count(row['visit_exceptions']),
    orders: _count(row['orders']),
    revenue: _number(row['revenue']),
    refundsCount: _count(row['refunds_count']),
    refundsAmount: _number(row['refunds_amount']),
    newCustomers: _count(row['new_customers']),
    avgProcessRating: row['avg_process_rating'] == null
        ? null
        : _number(row['avg_process_rating']),
    avgCollectorRating: row['avg_collector_rating'] == null
        ? null
        : _number(row['avg_collector_rating']),
    resale: row['resale'] is Map
        ? ResaleMargin.fromMap(Map<String, dynamic>.from(row['resale'] as Map))
        : null,
  );

  final int bookings;
  final Map<String, int> bookingsByStatus;
  final int collectionsCompleted;
  final double buybackValue;
  final int payoutsPaidCount;
  final double payoutsPaidAmount;
  final int payoutsPendingCount;
  final double payoutsPendingAmount;
  final int visitExceptions;
  final int orders;
  final double revenue;
  final int refundsCount;
  final double refundsAmount;
  final int newCustomers;
  final double? avgProcessRating;
  final double? avgCollectorRating;

  /// Null until refurbishment_visibility_20261206.sql has been run.
  final ResaleMargin? resale;
}

const reportKinds = <String, String>{
  'bookings': 'Pickup bookings',
  'orders': 'Marketplace orders',
  'payouts': 'Buyback payouts',
  'resale': 'Resale margin',
  ...smartBinReportKinds,
};

/// CSV column order for each report. The server returns JSON objects, whose
/// key order is not preserved, so the order is fixed here.
const reportColumns = <String, List<String>>{
  ...smartBinReportColumns,
  'bookings': [
    'reference',
    'created_at',
    'customer',
    'device',
    'pickup_date',
    'pickup_time',
    'status',
    'collector',
    'estimated_price',
    'final_price',
    'payout_method',
    'payout_status',
  ],
  'orders': [
    'reference',
    'created_at',
    'customer',
    'items',
    'total',
    'status',
    'payment_status',
    'paid_at',
    'courier',
    'tracking_no',
    'refund_status',
    'refund_amount',
    'payment_source',
    'report_scope',
  ],
  'payouts': [
    'reference',
    'created_at',
    'customer',
    'method',
    'amount',
    'status',
    'paid_at',
    'payout_ref',
    'paid_by',
  ],
  'resale': [
    'order',
    'paid_at',
    'product',
    'sale_price',
    'buyback_price',
    'refurbishment_cost',
    'gross_margin',
    'condition_after',
    'repair_note',
    'payment_source',
    'report_scope',
  ],
};

/// RFC 4180 CSV: a header row of [columns], then one line per row.
String toCsv(List<String> columns, List<Map<String, dynamic>> rows) {
  String cell(Object? value) {
    final text = value == null ? '' : '$value';
    // Cells starting with = + - @ are read as formulas by spreadsheets.
    final safe = RegExp(r'^[=+\-@]').hasMatch(text) ? "'$text" : text;
    return RegExp(r'[",\r\n]').hasMatch(safe)
        ? '"${safe.replaceAll('"', '""')}"'
        : safe;
  }

  return [
    columns.map(cell).join(','),
    for (final row in rows) columns.map((key) => cell(row[key])).join(','),
  ].join('\r\n');
}

class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.action,
    required this.targetType,
    required this.summary,
    required this.createdAt,
    this.actorName,
    this.actorRole,
    this.targetId,
  });

  factory AuditEntry.fromMap(Map<String, dynamic> row) => AuditEntry(
    id: _count(row['audit_id']),
    action: row['action'] as String,
    targetType: row['target_type'] as String,
    targetId: row['target_id'] as String?,
    summary: row['summary'] as String,
    createdAt: _date(row['created_at']) ?? DateTime.now(),
    actorRole: row['actor_role'] as String?,
    actorName: (row['actor'] as Map?)?['display_name'] as String?,
  );

  final int id;
  final String action;
  final String targetType;
  final String? targetId;
  final String summary;
  final DateTime createdAt;
  final String? actorName;
  final String? actorRole;

  String get actorLabel =>
      actorName ?? (actorRole == 'system' ? 'System' : '—');
}

const auditFilters = <String, String>{
  'all': 'All activity',
  'user': 'Accounts',
  'booking': 'Collections',
  'order': 'Orders & refunds',
  'product': 'Listings',
  'pricing': 'Pricing',
  'setting': 'Settings & notices',
  'smart_bin': 'Smart Bins',
  'rewards': 'Rewards & vouchers',
};

/// Which audit actions each filter shows.
bool auditMatches(String filter, AuditEntry entry) => switch (filter) {
  'all' => true,
  'pricing' => entry.action.startsWith('pricing.'),
  'setting' =>
    entry.targetType == 'setting' || entry.targetType == 'announcement',
  'smart_bin' =>
    entry.targetType == 'smart_bin' || entry.action.startsWith('smart_bin.'),
  'rewards' =>
    entry.targetType.startsWith('reward_') ||
        entry.action.startsWith('reward.'),
  _ => entry.targetType == filter,
};

class SignInActivity {
  const SignInActivity({
    required this.name,
    required this.role,
    required this.event,
    required this.createdAt,
    this.email,
  });

  factory SignInActivity.fromMap(Map<String, dynamic> row) => SignInActivity(
    name: (row['name'] as String?) ?? 'EcoCycle User',
    email: row['email'] as String?,
    role: (row['role'] as String?) ?? '',
    event: (row['event'] as String?) ?? '',
    createdAt: _date(row['created_at']) ?? DateTime.now(),
  );

  final String name;
  final String? email;
  final String role;
  final String event;
  final DateTime createdAt;

  String get eventLabel => switch (event) {
    'login' => 'Signed in',
    'logout' => 'Signed out',
    'registration_verified' => 'Verified email',
    'password_reset' => 'Reset password',
    _ => event,
  };
}

class SecurityOverview {
  const SecurityOverview({
    required this.demoMode,
    required this.activeUsers,
    required this.inactiveAccounts,
    required this.deletedAccounts,
    required this.withoutPrivacyConsent,
    required this.recentActivity,
  });

  factory SecurityOverview.fromMap(Map<String, dynamic> row) =>
      SecurityOverview(
        demoMode: row['demo_mode'] as bool? ?? false,
        activeUsers: {
          for (final entry
              in ((row['active_users'] as Map?) ?? const {}).entries)
            '${entry.key}': _count(entry.value),
        },
        inactiveAccounts: _count(row['inactive_accounts']),
        deletedAccounts: _count(row['deleted_accounts']),
        withoutPrivacyConsent: _count(row['without_privacy_consent']),
        recentActivity: [
          for (final item in (row['recent_activity'] as List?) ?? const [])
            SignInActivity.fromMap(Map<String, dynamic>.from(item as Map)),
        ],
      );

  final bool demoMode;
  final Map<String, int> activeUsers;
  final int inactiveAccounts;
  final int deletedAccounts;
  final int withoutPrivacyConsent;
  final List<SignInActivity> recentActivity;

  int get totalActive => activeUsers.values.fold(0, (sum, n) => sum + n);
}
