import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/smart_bin_demo_data.dart';

abstract class SmartBinDemoStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<SmartBinDemoData> load({String? customerId});
  Future<SmartBinDemoData> access(String email, bool enabled);
  Future<SmartBinDemoData> step(String action, Map<String, dynamic> parameters);
}

class SupabaseSmartBinDemoStore implements SmartBinDemoStore {
  SupabaseSmartBinDemoStore(this.client);
  final SupabaseClient client;
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((_) => userId).distinct();
  Future<SmartBinDemoData> _rpc(
    String name,
    Map<String, dynamic> parameters,
  ) async {
    final owner = userId;
    if (owner == null) {
      throw const SmartBinDemoException(
        'Please sign in to use Smart Bin demos.',
      );
    }
    final result = await client
        .rpc(name, params: parameters)
        .timeout(const Duration(seconds: 20));
    if (owner != userId) {
      throw const SmartBinDemoException('Your account changed. Please reload.');
    }
    return SmartBinDemoData.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<SmartBinDemoData> load({String? customerId}) =>
      _rpc('get_smart_bin_demo', {'p_customer_id': customerId});
  @override
  Future<SmartBinDemoData> access(String email, bool enabled) => _rpc(
    'admin_set_smart_bin_demo_access',
    {'p_email': email.trim(), 'p_enabled': enabled},
  );
  @override
  Future<SmartBinDemoData> step(
    String action,
    Map<String, dynamic> parameters,
  ) => _rpc('smart_bin_demo_step', {...parameters, 'p_action': action});
}

class SmartBinDemoException implements Exception {
  const SmartBinDemoException(this.message);
  final String message;
}

String smartBinDemoError(Object error) {
  if (error is SmartBinDemoException) return error.message;
  if (error is PostgrestException) {
    if (const {'PGRST202', '42883', '42P01'}.contains(error.code)) {
      return 'Smart Bin demo is not installed yet. Ask the administrator to install the approved demo update.';
    }
    if (const {'42501', '22023', '40001'}.contains(error.code)) {
      return error.message;
    }
  }
  if (error is TimeoutException) {
    return 'The demo action could not be confirmed. Reload before retrying.';
  }
  return 'Could not update the demo. Check your connection and reload.';
}
