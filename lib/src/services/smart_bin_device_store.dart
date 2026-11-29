import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'smart_bin_admin_store.dart';

/// Administrative projections of existing fields, never device credentials.
class BinDeviceTarget {
  const BinDeviceTarget(this.code, this.name, this.address);
  final String code, name, address;
  factory BinDeviceTarget.fromMap(Map row) => BinDeviceTarget(
    row['bin_code'] as String,
    row['location_name'] as String,
    row['address'] as String,
  );
}

class BinDeviceAssignment {
  const BinDeviceAssignment({
    required this.binCode,
    required this.targets,
    this.deviceId,
    this.label,
    this.lastSeenAt,
    this.intakeRecoverySessionId,
    this.intakeEnabled = false,
    this.hasMore = false,
  });
  final String binCode;
  final String? deviceId, label;
  final String? intakeRecoverySessionId;
  final DateTime? lastSeenAt;
  final bool intakeEnabled, hasMore;
  final List<BinDeviceTarget> targets;
}

abstract class SmartBinDeviceStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<BinDeviceAssignment> load(
    String code, {
    String search = '',
    int offset = 0,
  });
  Future<void> assign({
    required String deviceId,
    required String from,
    required String to,
  });
  Future<void> confirmIntakeInspection(String code, String sessionId);
}

class SupabaseSmartBinDeviceStore implements SmartBinDeviceStore {
  SupabaseSmartBinDeviceStore(this.client);
  final SupabaseClient client;
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((_) => userId).distinct();
  void _owner(String? owner) {
    if (owner == null || owner != userId) {
      throw const SmartBinAdminException(
        'Administrator access changed. Sign in again.',
        accessDenied: true,
      );
    }
  }

  Future<Object?> _rpc(String name, Map<String, dynamic> parameters) async {
    final owner = userId;
    _owner(owner);
    try {
      final result = await client
          .rpc(name, params: parameters)
          .timeout(const Duration(seconds: 25));
      _owner(owner);
      return result;
    } on PostgrestException catch (error) {
      _owner(owner);
      if (const {'55P03', '40P01'}.contains(error.code)) {
        throw const SmartBinAdminException(
          'The station or bin is busy. Reload device details and try again.',
        );
      }
      if (const {'PGRST202', '42883'}.contains(error.code)) {
        throw const SmartBinAdminException(
          'Device management is not available yet. The database update needs to be installed.',
        );
      }
      rethrow;
    } on TimeoutException {
      throw const SmartBinAdminException(
        'The result could not be confirmed. Reload device details before trying again.',
      );
    }
  }

  @override
  Future<BinDeviceAssignment> load(
    String code, {
    String search = '',
    int offset = 0,
  }) async {
    if (search.trim().length > 80 || offset < 0 || offset % 25 != 0) {
      throw const SmartBinAdminException(
        'Use a search of up to 80 characters and a valid page.',
      );
    }
    final result = await _rpc('admin_smart_bin_device', {
      'p_bin_code': code,
      'p_search': search.trim(),
      'p_offset': offset,
    });
    if (result is! Map ||
        result['bin_code'] != code ||
        result['targets'] is! List ||
        !result.containsKey('device')) {
      throw const SmartBinAdminException(
        'Device details could not be confirmed. Reload and try again.',
      );
    }
    const invalid = SmartBinAdminException(
      'Device details could not be confirmed. Reload and try again.',
    );
    final rawDevice = result['device'];
    if (rawDevice != null &&
        (rawDevice is! Map ||
            rawDevice['device_id'] is! String ||
            rawDevice['label'] is! String ||
            rawDevice['intake_enabled'] is! bool ||
            (rawDevice['last_seen_at'] != null &&
                (rawDevice['last_seen_at'] is! String ||
                    DateTime.tryParse(rawDevice['last_seen_at'] as String) ==
                        null)))) {
      throw invalid;
    }
    if ((result['targets'] as List).length > 26 ||
        (result['targets'] as List).any(
          (r) =>
              r is! Map ||
              r['bin_code'] is! String ||
              r['bin_code'] == code ||
              r['location_name'] is! String ||
              r['address'] is! String,
        )) {
      throw invalid;
    }
    final device = rawDevice as Map?;
    final targets = (result['targets'] as List)
        .map((r) => BinDeviceTarget.fromMap(r as Map))
        .toList();
    return BinDeviceAssignment(
      binCode: code,
      deviceId: device?['device_id'] as String?,
      label: device?['label'] as String?,
      lastSeenAt: DateTime.tryParse(device?['last_seen_at'] as String? ?? ''),
      intakeEnabled: device?['intake_enabled'] == true,
      intakeRecoverySessionId: result['intake_recovery_session_id'] as String?,
      targets: targets.take(25).toList(),
      hasMore: targets.length > 25,
    );
  }

  @override
  Future<void> confirmIntakeInspection(String code, String sessionId) async {
    await _rpc('admin_resolve_smart_bin_intake_timeout', {
      'p_bin_code': code,
      'p_qr_session_id': sessionId,
      'p_door_checked': true,
    });
  }

  @override
  Future<void> assign({
    required String deviceId,
    required String from,
    required String to,
  }) async {
    if (from == to) {
      throw const SmartBinAdminException('Choose a different destination bin.');
    }
    final result = await _rpc('admin_assign_smart_bin_device', {
      'p_device_id': deviceId,
      'p_from_bin': from,
      'p_to_bin': to,
      'p_station_stopped': true,
      'p_hardware_checked': true,
    });
    if (result is! Map ||
        result['device_id'] != deviceId ||
        result['from_bin'] != from ||
        result['to_bin'] != to) {
      throw const SmartBinAdminException(
        'The assignment could not be confirmed. Reload device details before trying again.',
      );
    }
  }
}
