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
        .from('smart_bin')
        .stream(primaryKey: ['bin_id'])
        .order('bin_code')
        .asyncMap((bins) async {
          final locations = await _client
              .from('bin_location')
              .select(
                'location_id, location_name, address, latitude, longitude',
              );

          final locationsById = {
            for (final location in locations)
              location['location_id'] as String: location,
          };

          return bins.map((bin) {
            final location = locationsById[bin['location_id'] as String];

            if (location == null) {
              throw StateError('Location not found for bin ${bin['bin_code']}');
            }

            return SmartBinRecord.fromMap({
              'id': bin['bin_id'],
              'bin_code': bin['bin_code'],
              'name': bin['bin_code'],
              'location_name': location['location_name'],
              'address': location['address'],
              'latitude': location['latitude'],
              'longitude': location['longitude'],
              'fill_level': bin['fill_level'],
              'status': bin['status'],
            });
          }).toList();
        });
  }
}
