import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/app_models.dart';
import 'auth_service.dart';

class EcoRepository {
  EcoRepository._();

  static final instance = EcoRepository._();

  SupabaseClient get _client => Supabase.instance.client;

  User? get currentUser => _client.auth.currentUser;

  Future<UserProfile?> signIn({
    required String email,
    required String password,
  }) async {
    return SupabaseAuthService.instance.signIn(email, password);
  }

  Future<UserProfile?> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    return SupabaseAuthService.instance.register(
      name: displayName,
      email: email,
      password: password,
    );
  }

  Future<void> resetPassword(String email) {
    return _client.auth.resetPasswordForEmail(email);
  }

  Future<void> signOut() {
    return SupabaseAuthService.instance.signOut();
  }

  Future<UserProfile?> currentProfile() async {
    return SupabaseAuthService.instance.currentProfile();
  }

  Stream<List<SmartBinRecord>> smartBinsStream() {
    return _client
        .from('smart_bins')
        .stream(primaryKey: ['id'])
        .order('name')
        .map((rows) => rows.map(SmartBinRecord.fromMap).toList());
  }
}
