/// Read-only report projections; no stored entity or dictionary field changes.
class SmartBinReportSummary {
  SmartBinReportSummary.fromMap(Map<String, dynamic> data)
    : bins = _counts(data['bins']),
      disposals = _counts(data['disposals']),
      qrActivity = _counts(data['qr_activity']),
      rewards = _counts(data['rewards']),
      items = [
        for (final row in data['items'] as List)
          ReportItemTotals.fromMap(Map<String, dynamic>.from(row as Map)),
      ];

  final Map<String, int> bins, disposals, qrActivity, rewards;
  final List<ReportItemTotals> items;

  static Map<String, int> _counts(Object? value) => {
    for (final entry in (value as Map).entries)
      entry.key as String: (entry.value as num).toInt(),
  };
}

class ReportItemTotals {
  ReportItemTotals.fromMap(Map<String, dynamic> row)
    : itemType = row['item_type'] as String,
      counts = SmartBinReportSummary._counts(Map.of(row)..remove('item_type'));

  final String itemType;
  final Map<String, int> counts;
}

const smartBinReportKinds = <String, String>{
  'smart_bins': 'Smart Bin inventory (current)',
  'disposals': 'Smart Bin disposals',
  'qr_activity': 'QR activity',
  'reward_transactions': 'Reward transactions',
  'vouchers': 'Customer vouchers',
};

const smartBinReportColumns = <String, List<String>>{
  'smart_bins': [
    'bin_code',
    'location_name',
    'address',
    'latitude',
    'longitude',
    'status',
    'fill_level',
    'last_updated',
    'archived_at',
    'connection',
  ],
  'disposals': [
    'disposal_id',
    'disposed_at',
    'customer',
    'customer_id',
    'bin_code',
    'location_name',
    'item_type',
    'status',
    'source',
    'verified_at',
    'awarded_points',
    'reversed_points',
    'net_points',
  ],
  'qr_activity': [
    'qr_session_id',
    'created_at',
    'customer',
    'customer_id',
    'bin_code',
    'location_name',
    'status',
    'source',
    'expired_at',
    'verified_at',
    'closed_at',
    'failure_reason',
  ],
  'reward_transactions': [
    'reward_transaction_id',
    'created_at',
    'customer',
    'customer_id',
    'source_type',
    'source_id',
    'disposal_source',
    'transaction_type',
    'points',
    'balance_after',
    'reverses_transaction_id',
  ],
  'vouchers': [
    'redemption_id',
    'issued_at',
    'customer',
    'customer_id',
    'title',
    'points_cost',
    'discount_rm',
    'minimum_order_rm',
    'status',
    'expires_at',
    'used_at',
  ],
};
