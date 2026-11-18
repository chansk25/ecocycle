import 'package:supabase_flutter/supabase_flutter.dart';

import 'bin_clearance_store.dart';

enum BinAlertReason {
  dispatch('Needs dispatch'),
  offline('Connection lost'),
  almostFull('Almost full'),
  setup('Awaiting first connection');

  const BinAlertReason(this.label);
  final String label;
}

class DashboardBinAlert {
  DashboardBinAlert.fromMap(Map<String, dynamic> row)
    : code = row['bin_code'] as String,
      location = row['location_name'] as String,
      address = row['address'] as String,
      fill = (row['fill_level'] as num).toDouble(),
      updated = DateTime.parse(row['last_updated'] as String),
      lastContact = DateTime.tryParse(row['last_contact_at'] as String? ?? ''),
      connection = row['connection'] as String,
      reason = switch (row['reason']) {
        'dispatch' => BinAlertReason.dispatch,
        'offline' => BinAlertReason.offline,
        'almost_full' => BinAlertReason.almostFull,
        'setup' => BinAlertReason.setup,
        _ => throw const FormatException('Unknown bin alert'),
      },
      task = row['task_id'] == null
          ? null
          : BinClearance({...row, 'status': row['clearance_status']});
  final String code, location, address, connection;
  final double fill;
  final DateTime updated;
  final DateTime? lastContact;
  final BinAlertReason reason;
  final BinClearance? task;
  String get fillLabel =>
      '${fill == fill.truncateToDouble() ? fill.toInt() : fill}%';
  String get connectionLabel => switch (connection) {
    'connected' => 'Connected',
    'lost' => 'Connection lost',
    _ => 'Awaiting first connection',
  };

  static Future<List<DashboardBinAlert>> load() async {
    final client = Supabase.instance.client;
    final owner = client.auth.currentUser?.id;
    if (owner == null) throw const AuthException('Sign in to view bin alerts.');
    final rows = await client
        .rpc<List>('admin_dashboard_bin_alerts')
        .timeout(const Duration(seconds: 20));
    if (client.auth.currentUser?.id != owner) {
      throw const AuthException('Your account changed.');
    }
    return rows
        .cast<Map<String, dynamic>>()
        .map(DashboardBinAlert.fromMap)
        .toList();
  }
}
