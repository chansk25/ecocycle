import 'dart:async';
import 'package:ecocycle/src/models/smart_bin_demo_data.dart';
import 'package:ecocycle/src/services/smart_bin_demo_store.dart';
import 'smart_bin_fixtures.dart';

Map<String, dynamic> demoResponse({
  bool admin = false,
  bool enabled = true,
  bool allowed = true,
  int phase = 0,
  bool connected = true,
}) {
  final now = DateTime.now().toUtc();
  final active = phase == 1, scanned = phase >= 2;
  final record = {
    ...disposalRow(now),
    'is_demo': true,
    'recorded_by_device_id': null,
    'device_event_id': null,
    if (phase >= 4) ...{
      'item_type': 'usb_cable',
      'disposal_status': phase == 4 ? 'accepted' : 'rejected',
      'demo_points': phase == 4 ? 10 : 0,
      'verified_at': phase == 4 ? now.toIso8601String() : null,
    },
  };
  return {
    'storage_mode': connected ? 'normal' : 'sandbox',
    'reward_basis': 'item_type',
    'enabled': enabled,
    'allowed': allowed,
    'is_admin': admin,
    'customer_id': customerId,
    'server_time': now.toIso8601String(),
    'accounts': admin
        ? [
            {
              'customer_id': customerId,
              'name': 'Demo Customer',
              'email': 'test@example.com',
              'enabled': true,
            },
          ]
        : [],
    'bins': [
      {
        'bin_code': binCode,
        'location_name': 'Community Hall',
        'status': 'normal',
        'fill_level': 40,
      },
    ],
    'rules': [
      {
        'rule_id': 'ffffffff-ffff-ffff-ffff-ffffffffffff',
        'rule_key': 'active-usb',
        'version': 1,
        'item_category': 'usb_cable',
        'is_active': true,
        'base_points': 10,
        'weight_points_per_kg': 0,
      },
    ],
    'state': phase == 0
        ? null
        : {
            'session': {
              ...sessionRow(now, status: active ? 'active' : 'used'),
              'is_demo': true,
              'verified_device_id': null,
              if (scanned) ...{
                'verified_at': now.toIso8601String(),
                'evidence_deadline': now
                    .add(const Duration(minutes: 5))
                    .toIso8601String(),
                'closed_at': phase >= 3 ? now.toIso8601String() : null,
              },
            },
            'records': phase >= 3 ? [record] : [],
            'transactions': [],
            'wallet': {
              'reward_account_id': 'demo-wallet',
              'customer_id': customerId,
              'total_points': phase == 4 ? 10 : 0,
              'tier_level': 'basic',
              'updated_at': now.toIso8601String(),
            },
          },
    if (phase == 1)
      'qr_payload': 'ecocycle:demo-disposal:v1:$sessionId:${'a' * 64}',
  };
}

class MemorySmartBinDemoStore implements SmartBinDemoStore {
  @override
  String? userId = 'demo-user';
  final auth = StreamController<String?>.broadcast(sync: true);
  @override
  Stream<String?> get accountChanges => auth.stream;
  Map<String, dynamic> response = demoResponse();
  final calls = <Map<String, dynamic>>[];
  Completer<SmartBinDemoData>? pendingLoad, pendingStep;
  Object? error;
  @override
  Future<SmartBinDemoData> load({String? customerId}) async {
    if (userId == null) throw const SmartBinDemoException('Please sign in.');
    if (error != null) throw error!;
    return pendingLoad?.future ?? SmartBinDemoData.fromMap(response);
  }

  @override
  Future<SmartBinDemoData> access(String email, bool enabled) async {
    calls.add({'email': email, 'enabled': enabled});
    if (error != null) throw error!;
    response = demoResponse(admin: true, phase: 4);
    return SmartBinDemoData.fromMap(response);
  }

  @override
  Future<SmartBinDemoData> step(
    String action,
    Map<String, dynamic> parameters,
  ) async {
    calls.add({'action': action, ...parameters});
    if (error != null) throw error!;
    if (pendingStep != null) return pendingStep!.future;
    response = demoResponse(
      phase: switch (action) {
        'create' => 1,
        'scan' => 2,
        'deposit' => 3,
        'result' => parameters['p_result'] == 'accepted' ? 4 : 5,
        'reset' => 5,
        _ => 0,
      },
    );
    return SmartBinDemoData.fromMap(response);
  }

  void signOut() {
    userId = null;
    auth.add(null);
  }

  Future<void> close() => auth.close();
}
