import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';

abstract class CollectorAccountStore {
  Future<List<Map<String, dynamic>>> invitations();
  Future<String> invite(Map<String, dynamic> details, {bool resend = false});
  Future<void> activate(String email, String code, String password);
}

class SupabaseCollectorAccountStore implements CollectorAccountStore {
  const SupabaseCollectorAccountStore(this.client);
  final SupabaseClient client;
  @override
  Future<List<Map<String, dynamic>>> invitations() async => await client
      .from('collector_invitation')
      .select(
        'email,display_name,user_id,activated_at,delivery_status,last_error,last_sent_at',
      )
      .order('created_at', ascending: false)
      .limit(500);
  Future<Map<String, dynamic>> call(
    SupabaseClient c,
    Map<String, dynamic> body,
  ) async {
    try {
      final r = await c.functions.invoke('collector-account', body: body);
      final data = Map<String, dynamic>.from(r.data as Map);
      if (data['error'] != null) throw StateError('${data['error']}');
      return data;
    } on FunctionException catch (e) {
      throw StateError(
        e.details is Map
            ? '${(e.details as Map)['error'] ?? 'Account operation failed.'}'
            : 'Account service is unavailable. Deploy collector-account first.',
      );
    }
  }

  @override
  Future<String> invite(
    Map<String, dynamic> details, {
    bool resend = false,
  }) async {
    final result = await call(client, {
      ...details,
      'action': resend ? 'resend' : 'create',
    });
    return '${result['message'] ?? 'Invitation requested.'}';
  }

  @override
  Future<void> activate(String email, String code, String password) async {
    final isolated = SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.publishableKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    try {
      await call(isolated, {
        'action': 'activate',
        'email': email,
        'code': code,
        'password': password,
      });
    } finally {
      await isolated.dispose();
    }
  }
}
